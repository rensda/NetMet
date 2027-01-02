# Installs NetMet on Windows 11, checks that it shows up in the taskbar, also on a second screen, survives a restart of the
# taskbar, updates itself and leaves nothing behind. Meant for CI: it restarts Explorer, adds a virtual screen for a while
# and removes NetMet and its settings.
# Usage: pwsh windows/test.ps1 <NetMet.msi> <folder from scripts/windows-test-update.sh> <folder for screenshots and logs>
param(
    [Parameter(Mandatory)][string]$Msi,
    [Parameter(Mandatory)][string]$UpdateFiles,
    [Parameter(Mandatory)][string]$Output
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Add-Type -AssemblyName System.Drawing, System.Windows.Forms, UIAutomationClient, UIAutomationTypes
Add-Type -Namespace Test -Name Native -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowW(string name, IntPtr title);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowExW(IntPtr parent, IntPtr after, string name, IntPtr title);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out Rect rect);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr window, uint message, IntPtr w, IntPtr l);
[DllImport("user32.dll")] public static extern IntPtr SendMessageTimeoutW(IntPtr window, uint message, IntPtr w, IntPtr l, uint flags, uint timeout, out IntPtr result);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr window, System.Text.StringBuilder name, int length);
delegate bool Callback(IntPtr window, IntPtr l);
[DllImport("user32.dll")] static extern bool EnumWindows(Callback callback, IntPtr l);
[DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, Callback callback, IntPtr l);
[DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr window, uint relation);
[DllImport("user32.dll")] static extern IntPtr GetDesktopWindow();
/// FindWindow and EnumWindows can miss the taskbar, for example while the start menu is open. Going from window to window does not.
public static IntPtr Taskbar() {
    var name = new System.Text.StringBuilder(256);
    for (var window = GetWindow(GetDesktopWindow(), 5); window != IntPtr.Zero; window = GetWindow(window, 2)) {
        GetClassNameW(window, name, 256);
        if (name.ToString() == "Shell_TrayWnd") return window;
    }
    return IntPtr.Zero;
}
public static string Describe(IntPtr window) {
    var name = new System.Text.StringBuilder(256);
    GetClassNameW(window, name, 256);
    Rect r; uint process;
    GetWindowRect(window, out r);
    GetWindowThreadProcessId(window, out process);
    return string.Format("{0:X} {1} process {2} visible {3} ({4},{5})-({6},{7})", (long)window, name, process, IsWindowVisible(window), r.Left, r.Top, r.Right, r.Bottom);
}
[StructLayout(LayoutKind.Sequential)] public struct Point { public int X, Y; }
[DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point point);
[DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr window, uint kind);
/// The window at a place on the screen and everything it is in.
public static string[] At(int x, int y) {
    var lines = new System.Collections.Generic.List<string>();
    for (var window = WindowFromPoint(new Point { X = x, Y = y }); window != IntPtr.Zero; window = GetAncestor(window, 1)) lines.Add(Describe(window));
    return lines.ToArray();
}
/// The visible windows, the taskbars and NetMet's windows, with everything inside.
public static string[] Windows() {
    var lines = new System.Collections.Generic.List<string>();
    EnumWindows((window, l) => {
        var text = Describe(window);
        if (text.Contains("visible True") || text.Contains("Tray") || text.Contains("NetMet")) {
            lines.Add(text);
            EnumChildWindows(window, (child, l2) => { lines.Add("  " + Describe(child)); return true; }, IntPtr.Zero);
        }
        return true;
    }, IntPtr.Zero);
    return lines.ToArray();
}
[DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
[DllImport("user32.dll")] static extern void mouse_event(uint flags, uint x, uint y, uint data, UIntPtr extra);
public static void Click(Rect place) {
    SetCursorPos((place.Left + place.Right) / 2, (place.Top + place.Bottom) / 2);
    Note("click on " + string.Join(" in ", At((place.Left + place.Right) / 2, (place.Top + place.Bottom) / 2)));
    mouse_event(2, 0, 0, 0, UIntPtr.Zero); // MOUSEEVENTF_LEFTDOWN
    mouse_event(4, 0, 0, 0, UIntPtr.Zero); // MOUSEEVENTF_LEFTUP
}
public static void RightClick(int x, int y) {
    SetCursorPos(x, y);
    Note("right click on " + string.Join(" in ", At(x, y)));
    mouse_event(8, 0, 0, 0, UIntPtr.Zero); // MOUSEEVENTF_RIGHTDOWN
    mouse_event(16, 0, 0, 0, UIntPtr.Zero); // MOUSEEVENTF_RIGHTUP
}
/// Presses the mouse button and moves in several steps, as a hand would.
public static void Pull(int x, int y, int dx, int dy) {
    SetCursorPos(x, y);
    mouse_event(2, 0, 0, 0, UIntPtr.Zero); // MOUSEEVENTF_LEFTDOWN
    for (var i = 1; i <= 10; i++) {
        System.Threading.Thread.Sleep(50);
        SetCursorPos(x + dx * i / 10, y + dy * i / 10);
    }
    System.Threading.Thread.Sleep(200);
}
public static void Release() {
    mouse_event(4, 0, 0, 0, UIntPtr.Zero); // MOUSEEVENTF_LEFTUP
}
[DllImport("user32.dll")] static extern void keybd_event(byte key, byte code, uint flags, UIntPtr extra);
/// Presses the keys together and releases them again.
public static void Press(params byte[] keys) {
    Note("keys");
    foreach (var key in keys) keybd_event(key, 0, 0, UIntPtr.Zero);
    System.Threading.Thread.Sleep(100);
    Array.Reverse(keys);
    foreach (var key in keys) keybd_event(key, 0, 2, UIntPtr.Zero); // KEYEVENTF_KEYUP
}
public static void Drag(int x, int y, int dx, int dy) {
    Pull(x, y, dx, dy);
    Release();
}
[DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr context);
delegate void EventCallback(IntPtr hook, uint kind, IntPtr window, int id, int child, uint thread, uint time);
[DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint first, uint last, IntPtr module, EventCallback callback, uint process, uint thread, uint flags);
[StructLayout(LayoutKind.Sequential)] struct Message { public IntPtr Window; public uint Kind; public IntPtr W, L; public uint Time; public int X, Y; public uint Private; }
[DllImport("user32.dll")] static extern int GetMessageW(out Message message, IntPtr window, uint first, uint last);
static readonly System.Collections.Generic.List<string> events = new System.Collections.Generic.List<string>();
static EventCallback callback;
static void Note(string text) { lock (events) { events.Add(DateTime.UtcNow.ToString("HH:mm:ss.fff") + " " + text); } }
/// The last times that a window came to the front or the panel appeared and disappeared. That is too short for a look now and then.
public static string[] Events() { lock (events) { return events.GetRange(Math.Max(0, events.Count - 60), Math.Min(60, events.Count)).ToArray(); } }
public static void Watch() {
    callback = (hook, kind, window, id, child, thread, time) => {
        if (kind != 3 && id != 0) return;
        var name = new System.Text.StringBuilder(256);
        GetClassNameW(window, name, name.Capacity);
        var what = kind == 3 ? "in front" : kind == 8 ? "takes the mouse" : kind == 9 ? "leaves the mouse" : kind == 0x8000 ? "created" : kind == 0x8001 ? "destroyed" : kind == 0x8002 ? "shown" : "hidden";
        if (kind < 0x8000 || name.ToString() == "NetMetPanel") Note(name + " " + window.ToString("X") + " " + what);
    };
    var watcher = new System.Threading.Thread(() => {
        SetWinEventHook(3, 3, IntPtr.Zero, callback, 0, 0, 0); // EVENT_SYSTEM_FOREGROUND
        SetWinEventHook(8, 9, IntPtr.Zero, callback, 0, 0, 0); // EVENT_SYSTEM_CAPTURESTART and END
        SetWinEventHook(0x8000, 0x8003, IntPtr.Zero, callback, 0, 0, 0); // EVENT_OBJECT_CREATE to EVENT_OBJECT_HIDE
        Message message;
        while (GetMessageW(out message, IntPtr.Zero, 0, 0) > 0) { }
    });
    watcher.IsBackground = true;
    watcher.Start();
}
'@
[void][Test.Native]::SetProcessDpiAwarenessContext([IntPtr]-4)
[Test.Native]::Watch()

$Msi = (Resolve-Path $Msi).Path
$UpdateFiles = (Resolve-Path $UpdateFiles).Path
$Output = (New-Item -ItemType Directory -Force $Output).FullName
$folder = "$env:LOCALAPPDATA\Programs\NetMet"
$exe = "$folder\NetMet.exe"
$shortcut = "$([Environment]::GetFolderPath('Programs'))\NetMet.lnk"
$settings = 'HKCU:\Software\NetMet'
$history = "$env:LOCALAPPDATA\NetMet\History"
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$sensorEntry = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\NetMetSensors'
$driverEntry = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\PawnIO'
$approved = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'

function Step($text) { Write-Host "== $text" }
function Assert($condition, $text) {
    if (-not $condition) { throw "Failed: $text" }
    Write-Host "ok: $text"
}
function WaitFor($text, $seconds, [scriptblock]$condition) {
    $end = (Get-Date).AddSeconds($seconds)
    while (-not (& $condition)) {
        if ((Get-Date) -gt $end) { throw "Failed after $seconds seconds: $text" }
        Start-Sleep -Milliseconds 500
    }
    Write-Host "ok: $text"
}
function Value($path, $name) {
    if (Test-Path $path) { (Get-Item $path).GetValue($name) }
}
function Bounds($window) {
    $rect = New-Object Test.Native+Rect
    [void][Test.Native]::GetWindowRect($window, [ref]$rect)
    [Drawing.Rectangle]::FromLTRB($rect.Left, $rect.Top, $rect.Right, $rect.Bottom)
}
function Taskbar { [Test.Native]::Taskbar() }
# The one on the second screen.
function SecondTaskbar { [Test.Native]::FindWindowW('Shell_SecondaryTrayWnd', [IntPtr]::Zero) }
function Display($taskbar = (Taskbar)) {
    if ($taskbar -eq [IntPtr]::Zero) { return [IntPtr]::Zero } # Otherwise it would search all top-level windows.
    [Test.Native]::FindWindowExW($taskbar, [IntPtr]::Zero, 'NetMetTaskbar', [IntPtr]::Zero)
}
function DisplayIsVisible($taskbar = (Taskbar)) {
    $window = Display $taskbar
    $window -ne [IntPtr]::Zero -and [Test.Native]::IsWindowVisible($window) -and (Bounds $window).Width -gt 0
}
# The buttons of the taskbar as screen readers see them.
function Buttons($taskbar = (Taskbar)) {
    $button = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::Button)
    $found = [Windows.Automation.AutomationElement]::FromHandle($taskbar).FindAll('Descendants', $button)
    foreach ($element in $found) {
        $rect = $element.Current.BoundingRectangle
        if (-not $rect.IsEmpty) {
            [pscustomobject]@{ Left = [int]$rect.Left; Right = [int]$rect.Right; Class = $element.Current.ClassName; Name = $element.Current.Name }
        }
    }
}
# The Windows 11 runner still shows the privacy questions of a new user, and no taskbar until they are answered.
function SkipFirstRun {
    $questions = Get-Process WWAHost, UserOOBEBroker, CloudExperienceHost*, WebExperienceHost* -ErrorAction Ignore
    if (-not $questions) { return }
    Write-Host "Skipping the first run questions: $($questions.ProcessName -join ', ')"
    $policy = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OOBE'
    New-Item $policy -Force | Out-Null
    Set-ItemProperty $policy DisablePrivacyExperience 1 -Type DWord
    $oobe = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\OOBE'
    Set-ItemProperty $oobe PrivacyConsentStatus 1 -Type DWord
    $questions | Stop-Process -Force -ErrorAction Ignore
    Start-Sleep 3
    Get-Process explorer -ErrorAction Ignore | Stop-Process -Force
    Start-Sleep 5
    if ((Taskbar) -eq [IntPtr]::Zero) { Start-Process explorer.exe }
}
function Capture($rectangle) {
    $image = New-Object Drawing.Bitmap $rectangle.Width, $rectangle.Height
    $graphics = [Drawing.Graphics]::FromImage($image)
    $graphics.CopyFromScreen($rectangle.Location, [Drawing.Point]::Empty, $rectangle.Size)
    $graphics.Dispose()
    $image
}
# Artifacts cannot be downloaded everywhere, but the log can be read.
function Show($path) {
    Write-Host "-----BEGIN $(Split-Path -Leaf $path)-----"
    Write-Host ([Convert]::ToBase64String([IO.File]::ReadAllBytes($path), 'InsertLineBreaks'))
    Write-Host "-----END $(Split-Path -Leaf $path)-----"
}
function Screenshot($name) {
    $path = "$Output\$name.jpg"
    $image = Capture ([Windows.Forms.Screen]::PrimaryScreen.Bounds)
    $image.Save($path, [Drawing.Imaging.ImageFormat]::Jpeg)
    $image.Dispose()
    Show $path
}
function TaskbarScreenshot($name, $taskbar = (Taskbar)) {
    $bar = Bounds $taskbar
    $width = [Math]::Min(600, $bar.Width)
    # NetMet moves to the left if there is no room next to the clock.
    $left = [Math]::Max($bar.Left, [Math]::Min($bar.Right - $width, (Bounds (Display $taskbar)).Left - 20))
    $part = Capture ([Drawing.Rectangle]::new($left, $bar.Top, $width, $bar.Height))
    $large = New-Object Drawing.Bitmap (2 * $part.Width), (2 * $part.Height)
    $graphics = [Drawing.Graphics]::FromImage($large)
    $graphics.InterpolationMode = 'NearestNeighbor'
    $graphics.PixelOffsetMode = 'Half'
    $graphics.DrawImage($part, 0, 0, $large.Width, $large.Height)
    $graphics.Dispose()
    $large.Save("$Output\$name.png", [Drawing.Imaging.ImageFormat]::Png)
    Show "$Output\$name.png"
}
# The panel and what is on it, as screen readers see it. The numbers of the elements are their names in the program.
function Panel { [Test.Native]::FindWindowW('NetMetPanel', [IntPtr]::Zero) }
function PanelIsOpen { (Panel) -ne [IntPtr]::Zero -and [Test.Native]::IsWindowVisible((Panel)) }
function Items {
    if (PanelIsOpen) {
        [Windows.Automation.AutomationElement]::FromHandle((Panel)).FindAll('Children', [Windows.Automation.Condition]::TrueCondition)
    }
}
function Item($key) {
    if (PanelIsOpen) {
        $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::AutomationIdProperty, $key)
        [Windows.Automation.AutomationElement]::FromHandle((Panel)).FindFirst('Children', $condition)
    }
}
function IsOn($item) {
    $pattern = $null
    if ($item.TryGetCurrentPattern([Windows.Automation.TogglePattern]::Pattern, [ref]$pattern)) { return $pattern.Current.ToggleState -eq 'On' }
    $item.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Current.IsSelected
}
function Place($item) {
    $rect = $item.Current.BoundingRectangle
    [Test.Native+Rect]@{ Left = $rect.Left; Top = $rect.Top; Right = $rect.Right; Bottom = $rect.Bottom }
}
function ClickItem($key) {
    WaitFor "The panel has '$key'" 5 { Item $key }
    [Test.Native]::Click((Place (Item $key)))
    Start-Sleep -Milliseconds 300
}
function ClosePanel {
    [Windows.Forms.SendKeys]::SendWait('{ESC}')
    WaitFor 'Escape closes the panel' 5 { -not (PanelIsOpen) }
}
# With real clicks, because Windows brings a window to the front only after those.
function OpenPanel($page, $taskbar) {
    # The way from window to window to the taskbar can end early while another window closes.
    WaitFor 'There is a display to click on' 5 {
        $script:displayPlace = Bounds (Display ($taskbar ?? (Taskbar)))
        $script:displayPlace.Width -gt 0
    }
    $place = $script:displayPlace
    [Test.Native]::Click([Test.Native+Rect]@{ Left = $place.Left + 15; Right = $place.Left + 25; Top = $place.Top + 5; Bottom = $place.Top + 15 })
    WaitFor 'A click opens the panel' 10 { PanelIsOpen }
    WaitFor 'The panel has contents' 10 { Item quit }
    if ($page) { ClickItem $page }
}
function PanelScreenshot($name) {
    # Without the mouse pointer's effects, and with a small border to see the corners.
    [Windows.Forms.Cursor]::Position = [Drawing.Point]::new(2, 2)
    Start-Sleep -Milliseconds 700
    $place = Bounds (Panel)
    $place.Inflate(12, 12)
    $place.Intersect([Windows.Forms.SystemInformation]::VirtualScreen)
    $image = Capture $place
    $image.Save("$Output\$name.png", [Drawing.Imaging.ImageFormat]::Png)
    $image.Dispose()
    Show "$Output\$name.png"
}
function UseTheme($light) {
    Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' AppsUseLightTheme $light -Type DWord
}
function Msiexec($name, [string[]]$arguments, $look = '/passive') {
    $process = Start-Process msiexec.exe -PassThru -ArgumentList ($arguments + @($look, '/norestart', '/l*v', "`"$Output\$name.log`""))
    [void]$process.Handle # Keeps the exit code available.
    if (-not $process.WaitForExit(180000)) { throw "Failed: msiexec ($name) does not finish" }
    Assert ($process.ExitCode -eq 0) "msiexec ($name) reports success (exit code $($process.ExitCode))"
}
function Products {
    # The runner's user is an administrator without UAC. For those, Windows Installer writes a per-user package to HKLM.
    @(Get-ItemProperty ('HKCU:', 'HKLM:' | ForEach-Object { "$_\Software\Microsoft\Windows\CurrentVersion\Uninstall\*" }) -ErrorAction Ignore |
        Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -eq 'NetMet' })
}
# During an installation, the entry can exist before its version does.
function InstalledVersion { (Products | ForEach-Object { $_.PSObject.Properties['DisplayVersion']?.Value }) -join ', ' }
function Running { @(Get-Process NetMet -ErrorAction Ignore).Count -gt 0 }
function SensorsAreGone {
    Assert (-not (Get-Service NetMetSensors -ErrorAction Ignore)) 'The sensor service is gone'
    Assert (-not (Test-Path $sensorEntry)) 'The sensor service is no longer listed among the installed apps'
    Assert (-not (Test-Path 'HKLM:\SOFTWARE\NetMet')) 'The measured values are gone'
    Assert (-not (Test-Path "$env:ProgramFiles\NetMet Sensoren")) "The folder of the sensor service is gone $(Get-ChildItem "$env:ProgramFiles\NetMet Sensoren" -ErrorAction Ignore)"
    Assert (-not (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\EventLog\Application\NetMetSensors')) 'The event log no longer knows the sensor service'
}
function Sensors($program, [string[]]$arguments, $expected = 0) {
    $log = "$Output\sensors.log"
    $process = Start-Process $program -ArgumentList $arguments -PassThru -RedirectStandardError $log -RedirectStandardOutput "$Output\sensors.txt"
    [void]$process.Handle
    if (-not $process.WaitForExit(120000)) { throw "Failed: NetMetSensors $arguments does not finish" }
    Get-Content $log, "$Output\sensors.txt" | Write-Host
    Assert ($process.ExitCode -eq $expected) "NetMetSensors $arguments ends with exit code $expected (got $($process.ExitCode))"
}
function Uninstall($name) {
    $products = @(Products)
    Assert ($products.Count -eq 1) 'NetMet is listed once among the installed apps'
    # As if the user had switched autostart off in the Task Manager.
    New-Item $approved -Force | Out-Null
    Set-ItemProperty $approved NetMet ([byte[]](3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)) -Type Binary
    Msiexec $name @('/x', $products[0].PSChildName) '/quiet' # Otherwise the sensor service asks before it goes.
    Assert (-not (Running)) 'NetMet was closed'
    Assert (-not (Test-Path $folder)) 'The program folder is gone'
    Assert (-not (Test-Path $shortcut)) 'The start menu entry is gone'
    Assert (-not (Test-Path $settings)) 'The settings are gone'
    Assert (-not (Test-Path $history)) 'The history is gone'
    Assert ($null -eq (Value $run NetMet)) 'The autostart entry is gone'
    Assert ($null -eq (Value $approved NetMet)) 'The autostart switch is gone'
    SensorsAreGone
    Assert (@(Products).Count -eq 0) 'NetMet is no longer listed among the installed apps'
}

$server = $driver = $cover = $null
try {
    Step 'Taskbar'
    # The runner's screen is small. Without the search box there is room for NetMet.
    Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' SearchboxTaskbarMode 0 -Type DWord
    Write-Host (Get-CimInstance Win32_OperatingSystem | ForEach-Object { "$($_.Caption) $($_.Version).$((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').UBR) $($_.OSArchitecture)" })
    Write-Host "Processes: $((Get-Process | Where-Object SessionId -eq (Get-Process -Id $PID).SessionId | ForEach-Object ProcessName | Sort-Object -Unique) -join ', ')"
    SkipFirstRun
    if ((Taskbar) -eq [IntPtr]::Zero) {
        Write-Host 'Explorer is not running, starting it.'
        Start-Process explorer.exe
    }
    WaitFor 'The taskbar exists' 60 { (Taskbar) -ne [IntPtr]::Zero }
    Start-Sleep 5
    $bar = Bounds (Taskbar)
    Write-Host "Taskbar: $bar"
    $before = Capture $bar

    Step 'Install'
    # Windows is in English here. The names below are those of the German interface.
    New-Item $settings -Force | Out-Null
    Set-ItemProperty $settings language german
    Msiexec install @('/i', "`"$Msi`"")
    WaitFor 'NetMet was started' 30 { Running }
    WaitFor 'NetMet is visible in the taskbar' 60 { DisplayIsVisible }
    $id = (Get-Process NetMet).Id
    Assert ((Get-Process NetMet).Path -eq $exe) 'NetMet runs from the program folder'
    Assert (Test-Path $shortcut) 'There is a start menu entry'
    Assert ((Value $settings Installed) -eq 1) 'NetMet is marked as installed'
    WaitFor 'NetMet starts at login' 15 { "$(Value $run NetMet)".Contains($exe) }

    Step 'Display'
    foreach ($i in 1..4) {
        & curl.exe -sSLo NUL --max-time 60 https://codeload.github.com/swiftlang/swift-syntax/tar.gz/refs/tags/600.0.0
        Start-Sleep 2
    }
    # Other programs can still open windows at this point, which moves the buttons. NetMet looks where they are every two
    # seconds, so buttons and display only fit together once both have settled.
    WaitFor 'The display covers no buttons' 20 {
        # A button can disappear while it is being read.
        try { $script:buttons = @(Buttons) } catch { Write-Host $_; return $false }
        $script:display = Bounds (Display)
        $script:covered = @($buttons | Where-Object { $_.Left -lt $display.Right -and $_.Right -gt $display.Left })
        if ($covered) { Write-Host "Covered at $(${display}): $($covered.Name -join ', ')" }
        $buttons.Count -gt 3 -and -not $covered
    }
    $bar = Bounds (Taskbar)
    $tray = Bounds ([Test.Native]::FindWindowExW((Taskbar), [IntPtr]::Zero, 'TrayNotifyWnd', [IntPtr]::Zero))
    Write-Host "FindWindow finds the taskbar: $([Test.Native]::FindWindowW('Shell_TrayWnd', [IntPtr]::Zero) -ne [IntPtr]::Zero)"
    Write-Host "Display: $display, taskbar: $bar, notification area: $tray"
    $buttons | Format-Table | Out-String | Write-Host
    TaskbarScreenshot taskbar
    Screenshot screen
    Assert $bar.Contains($display) 'The display lies inside the taskbar'
    Assert ($tray.Width -gt 0 -and $display.Right -le $tray.Left + 2) 'The display is left of the notification area'
    # A window can exist and still be hidden behind the taskbar's own content.
    $after = Capture $bar
    $changed = 0
    for ($x = $display.Left; $x -lt $display.Right; $x++) {
        for ($y = $display.Top; $y -lt $display.Bottom; $y++) {
            if ($before.GetPixel($x - $bar.Left, $y - $bar.Top) -ne $after.GetPixel($x - $bar.Left, $y - $bar.Top)) { $changed++ }
        }
    }
    Assert ($changed -gt 100) "The display can be seen on the screen ($changed pixels changed)"
    Assert ((Get-Process NetMet).Id -eq $id) 'NetMet kept running'

    Step 'Panel'
    UseTheme 0
    OpenPanel
    Screenshot panel
    $window = Bounds (Panel)
    $screen = [Windows.Forms.Screen]::PrimaryScreen
    Write-Host "Panel: $window, free space: $($screen.WorkingArea)"
    Assert ($screen.WorkingArea.Contains($window)) 'The panel is on the screen and leaves the taskbar free'
    Assert ([Windows.Automation.AutomationElement]::FromHandle((Panel)).Current.Name -eq 'NetMet') 'The panel has a name for screen readers'
    Items | ForEach-Object { [pscustomobject]@{ Key = $_.Current.AutomationId; Name = $_.Current.Name; Type = $_.Current.ControlType.ProgrammaticName } } | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
    foreach ($key in 'tab:network', 'tab:cpu', 'tab:memory') {
        Assert ((Item $key).Current.Name -match '\d') "The panel shows a value for $key ('$((Item $key).Current.Name)')"
    }
    $image = Capture $window
    WaitFor 'The panel stays live' 10 {
        $now = Capture $window
        $changed = 0
        for ($x = 60; $x -lt $window.Width - 30; $x += 2) { for ($y = 170; $y -lt 420; $y += 2) { if ($image.GetPixel($x, $y) -ne $now.GetPixel($x, $y)) { $changed++ } } }
        $now.Dispose()
        $changed -gt 20
    }
    $place = Bounds (Display)
    $spot = [Test.Native+Rect]@{ Left = $place.Left + 15; Right = $place.Left + 25; Top = $place.Top + 5; Bottom = $place.Top + 15 }
    [Test.Native]::Click($spot)
    WaitFor 'A second click closes the panel' 5 { -not (PanelIsOpen) }
    Start-Sleep 2
    Assert (-not (PanelIsOpen)) 'It does not open again by itself'
    OpenPanel
    [Test.Native]::Click([Test.Native+Rect]@{ Left = $screen.Bounds.Left + 4; Right = $screen.Bounds.Left + 6; Top = $screen.Bounds.Top + 4; Bottom = $screen.Bounds.Top + 6 })
    WaitFor 'A click elsewhere closes the panel' 5 { -not (PanelIsOpen) }
    # Right away. It is not the click that closed the panel.
    $place = Bounds (Display) # It moves when Windows rearranges the taskbar.
    [Test.Native]::RightClick($place.Left + 20, $place.Top + 10)
    WaitFor 'A right click opens the panel as well' 10 { PanelIsOpen }
    ClosePanel
    # Without a pause. Only the click that takes the focus from the panel must not open it again.
    foreach ($i in 1..15) {
        OpenPanel
        ClosePanel
    }
    Start-Process $exe
    WaitFor 'Opening NetMet again opens the panel' 10 { PanelIsOpen }
    # It asks for the panel first and quits after that.
    WaitFor 'The second NetMet has quit' 5 { @(Get-Process NetMet).Count -eq 1 }
    Assert ((Get-Process NetMet).Id -eq $id) 'The first NetMet kept running'

    Step 'Keyboard'
    WaitFor 'The panel is in front' 5 { [Test.Native]::GetForegroundWindow() -eq (Panel) }
    [Windows.Forms.SendKeys]::SendWait('{TAB}')
    WaitFor 'The first tab has the focus' 5 { (Item tab:network).Current.HasKeyboardFocus }
    [Windows.Forms.SendKeys]::SendWait('{RIGHT}{RIGHT} ')
    WaitFor 'The keyboard opens another tab' 5 { -not (IsOn (Item tab:network)) }
    PanelScreenshot panel-focus
    (Item tab:memory).GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
    WaitFor 'A screen reader can open a tab' 5 { IsOn (Item tab:memory) }
    ClosePanel

    Step 'Pages'
    foreach ($theme in 'dark', 'light') {
        UseTheme ([int]($theme -eq 'light'))
        OpenPanel
        foreach ($key in Items | ForEach-Object { $_.Current.AutomationId } | Where-Object { $_ -like 'tab:*' -or $_ -like 'page:*' }) {
            ClickItem $key
            PanelScreenshot "panel-$(($key -split ':')[1])-$theme"
        }
        ClosePanel
    }
    UseTheme 0

    Step 'Language'
    OpenPanel page:system
    Assert ((Item tab:network).Current.Name -like 'Netzwerk*') "The panel is in German ($((Item tab:network).Current.Name))"
    ClickItem language:english
    WaitFor 'NetMet remembers the language' 5 { (Value $settings language) -eq 'english' }
    WaitFor 'The panel is in English' 5 { (Item tab:network).Current.Name -like 'Network*' -and (Item quit).Current.Name -eq 'Quit NetMet' }
    PanelScreenshot panel-system-english
    ClickItem page:looks
    PanelScreenshot panel-looks-english
    ClickItem tab:cpu
    PanelScreenshot panel-cpu-english
    ClickItem page:system
    ClickItem language:automatic
    WaitFor 'NetMet remembers that Windows decides' 5 { (Value $settings language) -eq 'automatic' }
    WaitFor 'The panel is in the language of Windows' 5 { (Item tab:network).Current.Name -like 'Network*' }
    ClickItem language:german
    WaitFor 'The panel is in German again' 5 { (Item tab:network).Current.Name -like 'Netzwerk*' }
    ClosePanel

    Step 'Choice of disks'
    function SystemDisk { Items | Where-Object { $_.Current.AutomationId -like 'disk:*' -and $_.Current.Name -like '*(*C:*)' } | Select-Object -First 1 }
    function ToggleSystemDisk($counts, $picture) {
        OpenPanel tab:disk
        WaitFor 'The panel lists the system disk' 10 { SystemDisk }
        PanelScreenshot $picture
        Items | Where-Object { $_.Current.AutomationId -like 'disk:*' } | ForEach-Object { Write-Host "$($_.Current.Name): $(IsOn $_)" }
        Assert ((IsOn (SystemDisk)) -eq $counts) "The panel shows whether the disk counts ($counts)"
        [Test.Native]::Click((Place (SystemDisk)))
        WaitFor 'The switch follows the click' 5 { (IsOn (SystemDisk)) -ne $counts }
        ClosePanel
    }
    ToggleSystemDisk $true panel-disks
    WaitFor 'NetMet remembers that the disk does not count' 5 { @(Value $settings hiddenDisks) -like '\\?\*' }
    ToggleSystemDisk $false panel-disks-hidden
    WaitFor 'The disk counts again' 5 { $null -eq (Value $settings hiddenDisks) }

    Step 'Designs'
    OpenPanel page:looks
    foreach ($name in 'Verlaufskurven', 'Ein Icon pro Gerät', 'Unterlinie', 'Segmentanzeige', 'Icon im Ring', 'Icon oben', 'Glasleiste', 'Farbige Felder', 'Ringe mit Zahl', 'Nur Text') {
        $item = Items | Where-Object { $_.Current.AutomationId -like 'design:*' -and $_.Current.Name -eq $name }
        $rect = $item.Current.BoundingRectangle
        # The miniature is above the name. All that is not background belongs to the design.
        $image = Capture ([Drawing.Rectangle]::new([int]$rect.Left + 4, [int]$rect.Top + 4, [int]$rect.Width - 8, [int]($rect.Height * 0.55)))
        $drawn = 0
        for ($x = 0; $x -lt $image.Width; $x++) { for ($y = 0; $y -lt $image.Height; $y++) { if ($image.GetPixel($x, $y) -ne $image.GetPixel(0, 0)) { $drawn++ } } }
        $image.Dispose()
        Assert ($rect.Height -ge 60 -and $drawn -gt 100) "The panel has a preview of the design '$name' ($drawn pixels)"
    }
    ClickItem design:underline
    WaitFor 'NetMet remembers the design' 5 { (Value $settings design) -eq 'underline' }
    ClickItem design:tiles
    WaitFor 'The design is the standard one again' 5 { (Value $settings design) -eq 'tiles' }
    ClosePanel

    Step 'Bandwidth unit'
    function OpenUnits {
        OpenPanel tab:network
        ClickItem unit
        WaitFor 'The list has the units' 5 { Item unit:megabytes }
    }
    OpenUnits
    Assert (IsOn (Item unit:automatic)) 'At first the unit is automatic'
    ClickItem unit:megabytes
    WaitFor 'The list closes' 5 { -not (Item unit:megabytes) }
    WaitFor 'NetMet remembers the unit' 5 { (Value $settings bandwidthUnit) -eq 'megabytes' }
    ClosePanel
    Start-Sleep 1
    TaskbarScreenshot taskbar-megabytes
    OpenUnits
    PanelScreenshot panel-list
    Assert (IsOn (Item unit:megabytes)) 'The list shows the chosen unit'
    Assert (-not (IsOn (Item unit:automatic))) 'Only one unit is chosen'
    ClickItem unit:automatic
    WaitFor 'The unit is automatic again' 5 { (Value $settings bandwidthUnit) -eq 'automatic' }
    ClickItem page:units
    Assert (IsOn (Item unit:automatic)) 'The page with the units says the same'
    ClosePanel

    Step 'Time range of the charts'
    OpenPanel tab:cpu
    ClickItem range
    WaitFor 'The list has the time ranges' 5 { Item range:60 }
    Assert (IsOn (Item range:1)) 'At first the charts show one minute'
    ClickItem range:15
    WaitFor 'NetMet remembers the time range' 5 { (Value $settings timeRange) -eq '15' }
    WaitFor 'The panel names the time range' 5 { (Item range).Current.Name -eq 'Zeitraum: 15 Minuten' }
    WaitFor 'The lowest and highest values stand above the chart' 5 { (Item extremes).Current.Name -match '^Auslastung: Minimum \d+ %, Maximum \d+ %' }
    ClickItem range
    WaitFor 'The list shows the chosen time range' 5 { (Item range:15) -and (IsOn (Item range:15)) -and -not (IsOn (Item range:1)) }
    PanelScreenshot panel-range
    ClickItem range:1
    WaitFor 'The charts show one minute again' 5 { (Value $settings timeRange) -eq '1' }
    ClosePanel

    Step 'Cores of the CPU'
    OpenPanel tab:cpu
    Assert (IsOn (Item view:total)) 'At first the chart shows the whole CPU'
    ClickItem view:cores
    WaitFor 'NetMet remembers the view' 5 { (Value $settings cpuView) -eq 'cores' }
    WaitFor 'Every core has its load' 5 { (Item core:1) -and (Item core:1).Current.Name -match '^(Kern|Thread) 1: \d+ %$' }
    Assert (Item "core:$([Environment]::ProcessorCount)") 'The last core has a chart as well'
    PanelScreenshot panel-cores
    ClickItem view:total
    WaitFor 'The chart shows the whole CPU again' 5 { (Value $settings cpuView) -eq 'total' -and -not (Item core:1) }
    ClosePanel

    Step 'Quality of the network'
    OpenPanel tab:network
    Assert (IsOn (Item view:bandwidth)) 'At first the chart shows the bandwidth'
    ClickItem view:quality
    WaitFor 'NetMet remembers the view of the network' 5 { (Value $settings networkView) -eq 'quality' }
    $script:links = @()
    WaitFor 'Every adapter has its values' 5 {
        $all = [Windows.Automation.AutomationElement]::FromHandle((Panel)).FindAll('Children', [Windows.Automation.Condition]::TrueCondition)
        $script:links = @($all | Where-Object { $_.Current.AutomationId -match '^(link:|no-link)' } | ForEach-Object { $_.Current.Name })
        $script:links -match '^Paketverlust: [\d<]' -or $script:links -eq 'Kein Netzwerkadapter verbunden'
    }
    $script:links
    PanelScreenshot panel-quality
    ClickItem view:bandwidth
    WaitFor 'The chart shows the bandwidth again' 5 { (Value $settings networkView) -eq 'bandwidth' -and (Item extremes) }
    ClosePanel

    Step 'Condition of the drives'
    OpenPanel tab:disk
    # The drives of a virtual machine may report nothing. Then there is no such choice.
    if (Item disk-view:health) {
        Assert (IsOn (Item disk-view:traffic)) 'At first the chart shows the traffic'
        ClickItem disk-view:health
        WaitFor 'NetMet remembers the view' 5 { (Value $settings diskView) -eq 'health' }
        WaitFor 'Every drive has a line' 5 { @(Items | Where-Object { $_.Current.AutomationId -like 'drive:*' -and $_.Current.Name -match ': (–|-?\d+ °C), Verschleiß (–|\d+ %), geschrieben ' }).Count -ge 1 }
        PanelScreenshot panel-drives
        ClickItem disk-view:traffic
        WaitFor 'The chart shows the traffic again' 5 { (Value $settings diskView) -eq 'traffic' -and (Item extremes) }
    } else {
        Write-Host 'No drive reports its condition'
        PanelScreenshot panel-drives
    }
    ClosePanel

    Step 'Size of the panel'
    OpenPanel tab:cpu
    $standard = Bounds (Panel)
    $free = $screen.WorkingArea
    # The upper corner on the side with more room, where the grip is.
    $toLeft = $standard.Left - $free.Left -gt $free.Right - $standard.Right
    $corner = $toLeft ? $standard.Left + 3 : $standard.Right - 4
    [Test.Native]::Drag($corner, $standard.Top + 3, ($toLeft ? -150 : 150), 120)
    WaitFor 'Dragging the corner changes width and height' 5 { $now = Bounds (Panel); $now.Width -eq $standard.Width + 150 -and $now.Height -eq $standard.Height - 120 }
    $dragged = Bounds (Panel)
    Assert ($dragged.Bottom -eq $standard.Bottom -and ($toLeft ? $dragged.Right -eq $standard.Right : $dragged.Left -eq $standard.Left)) 'The opposite corner stays'
    WaitFor 'NetMet remembers the size' 5 { (Value $settings panelWidth) -gt 640 -and (Value $settings panelHeight) -lt 647 }
    WaitFor 'The contents fill the new width' 5 { [Math]::Abs((Place (Item tab:network)).Left - $dragged.Left) -le 2 -and $dragged.Right - (Place (Item quit)).Right -lt 20 }
    PanelScreenshot panel-dragged
    ClickItem maximize
    WaitFor 'The panel fills the screen without the taskbar' 5 { (Bounds (Panel)) -eq $free }
    WaitFor 'The button leads back' 5 { (Item maximize).Current.Name -eq 'Wiederherstellen' }
    PanelScreenshot panel-maximized
    ClosePanel
    OpenPanel
    Assert ((Bounds (Panel)) -eq $free) 'It opens maximized again'
    ClickItem maximize
    WaitFor 'The size from before is back' 5 { (Bounds (Panel)).Size -eq $dragged.Size }
    ClosePanel
    OpenPanel
    Assert ((Bounds (Panel)).Size -eq $dragged.Size) 'It opens with the size from before'
    $now = Bounds (Panel)
    [Test.Native]::Drag($now.Left + 2, $now.Top + 200, 600, 0)
    WaitFor 'It does not get narrower than the standard' 5 { (Bounds (Panel)).Width -eq $standard.Width }
    Assert ((Bounds (Panel)).Right -eq $now.Right) 'The right edge stays'
    ClosePanel
    foreach ($name in 'panelWidth', 'panelHeight', 'panelMaximized') { Remove-ItemProperty $settings $name }
    OpenPanel
    Assert ((Bounds (Panel)) -eq $standard) 'The standard size is back'
    ClosePanel

    Step 'Pinned panel'
    # On the side without the panel.
    $beside = $toLeft ? $free.Left + 20 : $free.Right - 20
    $height = $free.Top + [int]($free.Height / 2)
    function ClickElsewhere {
        [Test.Native]::Click([Test.Native+Rect]@{ Left = $beside - 2; Right = $beside + 2; Top = $height - 2; Bottom = $height + 2 })
        WaitFor 'Another window has the keyboard' 5 { [Test.Native]::GetForegroundWindow() -ne (Panel) }
    }
    OpenPanel tab:cpu
    Assert (-not (IsOn (Item pin))) 'At first the panel is not pinned'
    ClickElsewhere
    WaitFor 'A click elsewhere closes it' 5 { -not (PanelIsOpen) }
    OpenPanel
    ClickItem pin
    WaitFor 'NetMet remembers the pin' 5 { (Value $settings panelPinned) -eq 1 -and (IsOn (Item pin)) }
    ClickElsewhere
    Start-Sleep 2
    Assert (PanelIsOpen) 'A click elsewhere leaves the pinned panel open'
    Assert ((Bounds (Panel)) -eq $standard) 'It stays where it is'
    PanelScreenshot panel-pinned
    $aside = $toLeft ? -100 : 100
    [Test.Native]::Drag($standard.Left + 320, $standard.Top + 250, $aside, -20)
    $wanted = $standard
    $wanted.Offset($aside, -20)
    WaitFor 'The mouse moves it by an empty spot' 5 { (Bounds (Panel)) -eq $wanted }
    ClosePanel
    OpenPanel
    Assert ((Bounds (Panel)) -eq $standard) 'It opens next to the display again'
    Assert (IsOn (Item pin)) 'It is still pinned'
    $place = Bounds (Display)
    [Test.Native]::Click([Test.Native+Rect]@{ Left = $place.Left + 15; Right = $place.Left + 25; Top = $place.Top + 5; Bottom = $place.Top + 15 })
    WaitFor 'A click on the display closes it' 5 { -not (PanelIsOpen) }
    Start-Sleep 1
    Assert (-not (PanelIsOpen)) 'It stays closed'
    OpenPanel
    ClickItem pin
    WaitFor 'NetMet remembers that it is no longer pinned' 5 { (Value $settings panelPinned) -eq 0 }
    ClickElsewhere
    WaitFor 'A click elsewhere closes it again' 5 { -not (PanelIsOpen) }
    Remove-ItemProperty $settings panelPinned

    Step 'Order of the segments'
    Assert ($null -eq (Value $settings segmentOrder)) 'The order is the standard one'
    $place = Bounds (Display)
    [Test.Native]::Pull($place.Left + 30, $place.Top + [int]($place.Height / 2), $place.Width - 40, 0)
    TaskbarScreenshot taskbar-dragging
    [Test.Native]::Release()
    WaitFor 'Dragging the bandwidth to the right end puts the CPU first' 5 { @(Value $settings segmentOrder)[0] -eq 'cpu' }
    Write-Host "Order: $(@(Value $settings segmentOrder) -join ', ')"
    Start-Sleep 1
    Assert (-not (PanelIsOpen)) 'Dragging does not open the panel'
    $after = Bounds (Display)
    Assert ($after.Width -eq $place.Width) "The display is as wide as before ($($after.Width) pixels)"
    TaskbarScreenshot taskbar-reordered
    [Test.Native]::Click([Test.Native+Rect]@{ Left = $after.Left; Right = $after.Right; Top = $after.Top; Bottom = $after.Bottom })
    WaitFor 'A click still opens the panel' 10 { PanelIsOpen }
    ClickItem page:system
    $tabs = Items | Where-Object { $_.Current.AutomationId -like 'tab:*' } | Sort-Object { $_.Current.BoundingRectangle.Left } | ForEach-Object { $_.Current.AutomationId }
    Assert ($tabs.IndexOf('tab:cpu') -lt $tabs.IndexOf('tab:network')) "The tabs have the same order ($tabs)"
    PanelScreenshot panel-order
    ClickItem reset-order
    WaitFor 'The standard order is back' 5 { $null -eq (Value $settings segmentOrder) }
    WaitFor 'There is nothing left to reset' 5 { -not (Item reset-order).Current.IsEnabled }
    ClickItem page:system # Back to the chart.
    $from = Place (Item tab:memory)
    $to = Place (Item tab:network)
    [Test.Native]::Pull($from.Left + 40, $from.Top + 40, $to.Left - $from.Left, 0)
    $window = Bounds (Panel)
    $image = Capture $window
    $image.Save("$Output\panel-dragging.png", [Drawing.Imaging.ImageFormat]::Png)
    $image.Dispose()
    Show "$Output\panel-dragging.png"
    Assert ($null -eq (Value $settings segmentOrder)) 'The order is not stored before the mouse button is released'
    [Test.Native]::Release()
    WaitFor 'Dragging a tab changes the order of the segments' 5 { @(Value $settings segmentOrder)[0] -eq 'memory' }
    TaskbarScreenshot taskbar-reordered-by-tab
    ClickItem page:system
    ClickItem reset-order
    WaitFor 'The standard order is back again' 5 { $null -eq (Value $settings segmentOrder) }
    ClosePanel

    Step 'History'
    function CloseNetMet {
        [void][Test.Native]::PostMessageW([Test.Native]::FindWindowW('NetMetMain', [IntPtr]::Zero), 0x10, [IntPtr]::Zero, [IntPtr]::Zero) # WM_CLOSE
        foreach ($i in 1..20) { if (Running) { Start-Sleep -Milliseconds 500 } }
        Get-Process NetMet -ErrorAction Ignore | Stop-Process -Force
    }
    OpenPanel page:system
    WaitFor 'The page says where the history is' 5 { (Item 'setting:Verlauf').Current.Name -like 'Verlauf: Die letzten 7 Tage*' }
    PanelScreenshot panel-system
    ClickItem export
    WaitFor 'Windows asks where the table should go' 15 {
        $front = [Test.Native]::GetForegroundWindow()
        $front -ne [IntPtr]::Zero -and [Windows.Automation.AutomationElement]::FromHandle($front).Current.Name -eq 'Verlauf speichern'
    }
    $table = "$Output\history.csv"
    Start-Sleep 1
    [Windows.Forms.SendKeys]::SendWait("$table{ENTER}")
    WaitFor 'The table is there' 15 { (Test-Path $table) -and (Get-Item $table).Length -gt 0 }
    $lines = @(Get-Content $table)
    Write-Host ($lines | Select-Object -First 3 | Out-String)
    Assert ($lines[0] -match '^Zeit[;,]Download \(Mbit/s\)[;,]Download Min' -and $lines.Count -gt 2) "The table has names and $($lines.Count - 1) minutes"
    Assert ($lines[-1] -match '^\d{4}-\d\d-\d\d \d\d:\d\d[;,]') 'A line begins with its time'
    CloseNetMet
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $files = @(Get-ChildItem $history -Filter history-*.tsv)
    Assert ($files.Count -ge 1) 'The history is stored'
    $last = [long](@(Get-Content $files[-1].FullName)[-1] -split "`t")[0]
    Assert ($now - $last -lt 60) "The last minute was stored when NetMet quit ($($now - $last) seconds ago)"
    # A minute that this PC cannot have measured: almost no memory in use.
    Set-Content $files[0].FullName "#1`ttime`tmemory`n$($now - 1800)`t0.5/0.01/0.6"
    $files | Select-Object -Skip 1 | Remove-Item
    Set-ItemProperty $settings timeRange 1440
    Start-Process $exe
    WaitFor 'NetMet is back in the taskbar' 60 { DisplayIsVisible }
    OpenPanel tab:memory
    WaitFor 'The chart knows what was measured before the restart' 10 { (Item extremes).Current.Name -match '^Belegt: Minimum 1 %, ' }
    WaitFor 'The panel names the long time range' 5 { (Item range).Current.Name -eq 'Zeitraum: 24 Stunden' }
    PanelScreenshot panel-day
    ClickItem range
    ClickItem range:1
    WaitFor 'The charts show one minute' 5 { (Value $settings timeRange) -eq '1' }
    ClosePanel

    Step 'All values'
    Assert ($null -eq (Get-Service NetMetSensors -ErrorAction Ignore)) 'Nobody gets the sensor service without asking for it'
    # The driver has to match the processor, and the app offers it only there.
    if ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture -eq 'X64') {
        $installed = "$env:ProgramFiles\NetMet Sensoren\NetMetSensors.exe"
        $uninstaller = "$env:ProgramFiles\NetMet Sensoren\uninstall.exe"
        Sensors "$folder\NetMetSensors.exe" install, silent
        Assert (Test-Path $driverEntry) 'The driver is there'
        $driver = & sc.exe query PawnIO | Out-String
        Write-Host $driver
        Assert ($driver -match 'RUNNING') 'The driver is running'
        Assert ((Value $sensorEntry UninstallString) -eq "`"$uninstaller`" uninstall") 'Windows starts the small program to remove the service'
        # The .NET runtime loads a library that these variables name. If it is missing, the event log says so.
        function ForeignLibraries { @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = '.NET Runtime'; StartTime = $start } -ErrorAction Ignore | Where-Object Message -match 'profiler').Count }
        $start = Get-Date
        $env:COR_ENABLE_PROFILING = 1
        $env:COR_PROFILER = '{5B8E3E7F-0D5C-4D0B-9C64-2C7D9A3B1E11}'
        $env:COR_PROFILER_PATH = "$Output\missing.dll"
        Sensors $installed nothing 2
        WaitFor 'The user can name a library for a .NET program' 10 { (ForeignLibraries) -gt 0 }
        $before = ForeignLibraries
        # The runtime also takes them from the registry of the user.
        $runtime = 'HKCU:\Software\Microsoft\.NETFramework'
        if (-not (Test-Path $runtime)) { [void](New-Item $runtime -Force) }
        $names = 'COR_ENABLE_PROFILING', 'COR_PROFILER', 'COR_PROFILER_PATH'
        Set-ItemProperty $runtime COR_ENABLE_PROFILING 1 -Type DWord
        Set-ItemProperty $runtime COR_PROFILER $env:COR_PROFILER
        Set-ItemProperty $runtime COR_PROFILER_PATH $env:COR_PROFILER_PATH
        $saved = $names | ForEach-Object { [Environment]::GetEnvironmentVariable($_) }
        $names | ForEach-Object { Remove-Item "Env:$_" }
        Sensors $installed nothing 2
        WaitFor 'The registry of the user can name one as well' 10 { (ForeignLibraries) -gt $before }
        foreach ($i in 0..2) { Set-Item "Env:$($names[$i])" $saved[$i] }
        $before = ForeignLibraries
        Sensors $uninstaller uninstall, silent, driver
        Start-Sleep 2
        Assert ((ForeignLibraries) -eq $before) 'but not for the removal of the service'
        $names | ForEach-Object { Remove-Item "Env:$_"; Remove-ItemProperty $runtime $_ }
        SensorsAreGone
        Assert (-not (Test-Path $driverEntry)) 'The driver is gone'
        # A first setup that fails, like on a full drive, leaves nothing that could not be removed.
        [void](New-Item "$installed.new" -ItemType Directory -Force)
        Sensors "$folder\NetMetSensors.exe" install, silent 1
        SensorsAreGone
        Sensors "$folder\NetMetSensors.exe" install, silent
        # NetMet remembers its driver when only the service goes.
        Sensors $uninstaller uninstall, silent
        SensorsAreGone
        Assert (Test-Path $driverEntry) 'The driver stays without the service'
        Sensors "$folder\NetMetSensors.exe" install, silent
        Sensors $uninstaller uninstall, silent, driver
        SensorsAreGone
        Assert (-not (Test-Path $driverEntry)) 'The driver of an earlier service is gone as well'
        Sensors "$folder\NetMetSensors.exe" install, silent
        # Services before 1.0.2 had no program of their own for the removal. It cannot be written, like on a full drive.
        Remove-Item $uninstaller
        Set-ItemProperty $sensorEntry DisplayIcon $installed
        [void](New-Item "$uninstaller.new" -ItemType Directory)
        Sensors "$folder\NetMetSensors.exe" install, silent 1
        Assert ((Value $sensorEntry DisplayIcon) -eq $installed) 'The old sensor service can still be removed after a failed update'
        Assert ((Get-Service NetMetSensors).Status -eq 'Running') 'The old sensor service did not have to stop'
        Remove-Item "$uninstaller.new"
        Sensors "$folder\NetMetSensors.exe" install, silent
        Assert ((Value $sensorEntry DisplayIcon) -eq $uninstaller) 'The next update brings the program for the removal'
        # A folder in its place keeps the new program from being written, like a full drive.
        [void](New-Item "$installed.new" -ItemType Directory)
        $hash = (Get-FileHash $installed).Hash
        Sensors "$folder\NetMetSensors.exe" install, silent 1
        Assert ((Get-FileHash $installed).Hash -eq $hash) 'The old sensor service is still there after a failed update'
        WaitFor 'The old sensor service runs again' 10 { (Get-Service NetMetSensors).Status -eq 'Running' }
        Remove-Item "$installed.new"
        # As if an older version was there that someone had switched off. It gets replaced while it runs.
        Set-ItemProperty $sensorEntry DisplayVersion 0.9.0
        Set-Service NetMetSensors -StartupType Disabled
        Sensors "$folder\NetMetSensors.exe" install, silent
        Assert ((Value $sensorEntry DisplayVersion) -eq (Get-Content "$PSScriptRoot\sensors\version.txt")) 'The sensor service was updated'
        Assert ((Get-Service NetMetSensors).StartType -eq 'Automatic') 'The sensor service starts with Windows again'
        $values = 'HKLM:\SOFTWARE\NetMet\Sensors'
        $first = Value $values Updated
        WaitFor 'The sensor service keeps measuring' 20 { (Value $values Updated) -gt $first }
        Get-ItemProperty $values | Out-String | Write-Host # A virtual machine has no sensors.
        & sc.exe qc NetMetSensors | Write-Host
        & sc.exe qprivs NetMetSensors | Write-Host
        $user = (Get-Acl $values).Access | Where-Object { $_.IdentityReference -match 'Users|Everyone|Authenticated' }
        Assert (@($user | Where-Object { $_.RegistryRights -match 'SetValue|FullControl|WriteKey' }).Count -eq 0) 'Users cannot change the values'
        OpenPanel tab:cpu
        WaitFor 'The panel shows that the service is set up' 5 { (Item sensors) -and (IsOn (Item sensors)) }
        ClosePanel
        # A virtual machine has no thermometers and no fans, so this takes the place of the service.
        Stop-Service NetMetSensors
        [void](New-Item $values -Force)
        Set-ItemProperty $values Memory ([string[]]('413', '-', '380', '425')) -Type MultiString
        function Measured { Set-ItemProperty $values Updated ([Environment]::TickCount64) -Type QWord }
        Measured
        OpenPanel tab:memory
        WaitFor 'The panel shows every memory module' 10 { Measured; (Item 'value:Riegel 4') -and (Item 'value:Riegel 4').Current.Name -match '4[23] °C' }
        Assert ((Item 'value:Riegel 1').Current.Name -match '41 °C') 'The first memory module has its temperature'
        Assert ((Item 'value:Riegel 2').Current.Name -match 'kein Messwert') 'A memory module without a sensor has none'
        Measured
        PanelScreenshot panel-memory-modules
        Set-ItemProperty $values Cpu 612 -Type DWord
        Measured
        ClickItem tab:cpu
        WaitFor 'A single temperature needs no choice' 10 { Measured; (Item value:Temperatur) -and (Item value:Temperatur).Current.Name -match '61 °C' -and -not (Item heat:package) }
        Set-ItemProperty $values CpuCores 523 -Type DWord
        WaitFor 'The panel shows both temperatures of the CPU' 10 { Measured; (Item 'value:CPU Package') -and (Item 'value:CPU Package').Current.Name -match '61 °C' -and (Item value:CPU).Current.Name -match '52 °C' }
        Assert (IsOn (Item heat:cpu)) 'At first the chart shows the temperature of the cores'
        Measured
        ClickItem heat:package
        WaitFor 'NetMet remembers the temperature' 5 { Measured; (Value $settings cpuHeat) -eq 'package' }
        WaitFor 'The chart shows the temperature of the package' 5 { Measured; (Item extremes).Current.Name -match 'Package: Minimum 61 °C, Maximum 61 °C' }
        Measured
        PanelScreenshot panel-cpu-package
        ClickItem heat:cpu
        WaitFor 'The chart shows the temperature of the cores again' 5 { Measured; (Value $settings cpuHeat) -eq 'cpu' }
        $fans = "/lpc/test/fan/0`tAIO Pump`t2850", "/lpc/test/fan/1`tCPU Fan`t1180", "/lpc/test/fan/2`tSystem Fan #1`t-"
        Set-ItemProperty $values Fans ([string[]]$fans) -Type MultiString
        Measured
        WaitFor 'The fans get a tab' 10 { Measured; Item tab:cooling }
        ClickItem tab:cooling
        WaitFor 'The panel shows the speed of every fan' 10 { Measured; (Item 'chart:/lpc/test/fan/0') -and (Item 'chart:/lpc/test/fan/0').Current.Name -match '2[.,]?850 U/min' }
        Assert ((Item 'chart:/lpc/test/fan/2').Current.Name -match '–$') 'A fan without a value has a dash'
        Assert ((Item 'chart:RAM 1').Current.Name -match '41 °C' -and (Item 'chart:RAM 4').Current.Name -match '4[23] °C') 'The fans page shows the temperature of every memory module'
        Assert ((Item 'chart:RAM 2').Current.Name -match '–$') 'A memory module without a sensor has a dash there'
        ClickItem 'fan:/lpc/test/fan/1'
        WaitFor 'A fan can be shown in the taskbar' 5 { Measured; @(Value $settings shownFans) -contains '/lpc/test/fan/1' }
        Measured
        ClickItem 'rename:/lpc/test/fan/1'
        WaitFor 'The name of a fan can be changed' 5 { Item new-name }
        [Windows.Forms.SendKeys]::SendWait('Vorn{ENTER}')
        WaitFor 'The fan has its new name' 5 { Measured; (Item 'chart:/lpc/test/fan/1').Current.Name -match '^Vorn: ' }
        Assert ((Value $settings fanNames) -eq "/lpc/test/fan/1`tVorn") 'The new name is stored'
        Measured
        ClickItem 'hide:/lpc/test/fan/2'
        WaitFor 'A fan can be hidden' 5 { Measured; -not (Item 'chart:/lpc/test/fan/2') }
        Assert ((Value $settings hiddenFans) -eq '/lpc/test/fan/2') 'The hidden fan is stored'
        ClickItem hidden-fans
        WaitFor 'The hidden fans can be listed' 5 { Measured; Item 'chart:/lpc/test/fan/2' }
        PanelScreenshot panel-hidden-fans
        ClickItem 'hide:/lpc/test/fan/2'
        WaitFor 'A hidden fan comes back' 5 { Measured; (Item 'chart:/lpc/test/fan/2') -and -not (Item hidden-fans) }
        Measured
        PanelScreenshot panel-fans
        ClosePanel
        TaskbarScreenshot taskbar-fans
        $wide = (Bounds (Display)).Width
        Remove-Item $values -Recurse
        Start-Service NetMetSensors
        # The service knows no fan. Without the wait, the display can move away from under the next click.
        WaitFor 'The display gets narrower without the fan' 20 { $width = (Bounds (Display)).Width; $width -gt 0 -and $width -lt $wide }
        # A program in front that draws 50 frames per second.
        . "$PSScriptRoot\frames.ps1"
        Assert ($null -eq (Value $values FrameRatesUpdated)) 'The sensor service counts no frames without being asked'
        OpenPanel page:overlay
        ClickItem overlay
        WaitFor 'The overlay offers the frame rate' 10 { Item overlay-section:frameRate }
        ClickItem overlay-section:frameRate
        WaitFor 'The overlay has the frame rate' 5 { @(Value $settings overlaySections) -contains 'frameRate' -and (IsOn (Item overlay-section:frameRate)) }
        PanelScreenshot panel-overlay-frame-rate
        ClosePanel
        $window = [Test.Drawing]::Start()
        Assert ($window -ne [IntPtr]::Zero -and -not [Test.Drawing]::Error) "A program draws $([Test.Drawing]::Error)"
        function FrameRate { foreach ($line in Value $values FrameRates) { if ($line -match "^$PID`t(\d+)$") { $Matches[1] / 10 } } }
        WaitFor 'The sensor service counts the frames of that program' 15 { [Math]::Abs((FrameRate) - 50) -lt 5 }
        WaitFor 'That program is in front' 5 { [Test.Native]::GetForegroundWindow() -eq $window }
        Start-Sleep 2
        Write-Host "Frame rates: $(@(Value $values FrameRates) -join ', ')"
        Screenshot overlay-frame-rate
        [Test.Drawing]::Stop()
        OpenPanel page:overlay
        ClickItem follow-taskbar
        WaitFor 'The sensor service stops counting' 10 { $null -eq (Value $values FrameRatesUpdated) }
        Assert (-not (& logman.exe query -ets | Select-String NetMetFrameRate)) 'Windows no longer reports frames'
        ClickItem overlay
        WaitFor 'The overlay is off again' 5 { (Value $settings overlay) -eq 0 }
        ClosePanel
        $version = Value $sensorEntry DisplayVersion
        Set-ItemProperty $sensorEntry DisplayVersion 0.9.0
        OpenPanel
        WaitFor 'The panel opens with the update of an old service' 5 { Item sensors-update }
        PanelScreenshot panel-outdated-service
        Set-ItemProperty $sensorEntry DisplayVersion $version
        ClosePanel
    }
    CloseNetMet
    Set-ItemProperty $settings shownSections ([string[]]('disk', 'gpu', 'videoMemory', 'cpuTemperature', 'gpuTemperature', 'packageTemperature')) -Type MultiString
    Set-ItemProperty $settings temperatureUnit fahrenheit
    Start-Process $exe
    WaitFor 'NetMet is visible with all values' 30 { DisplayIsVisible }
    $id = (Get-Process NetMet).Id
    Start-Sleep 3
    Assert ((Bounds (Display)).Width -gt $display.Width) "The display is wider now ($((Bounds (Display)).Width) instead of $($display.Width) pixels)"
    TaskbarScreenshot taskbar-all-values
    OpenPanel
    foreach ($key in Items | ForEach-Object { $_.Current.AutomationId } | Where-Object { $_ -like 'tab:*' -or $_ -eq 'page:system' }) {
        ClickItem $key
        PanelScreenshot "panel-all-values-$(($key -split ':')[1])"
    }
    foreach ($name in 'disk', 'cpu', 'memory', 'network') { Assert (IsOn (Item section:$name)) "The panel shows that '$name' is on" }
    ClosePanel

    Step 'Overlay'
    function Overlay { [Test.Native]::FindWindowW('NetMetOverlay', [IntPtr]::Zero) }
    function OpenOverlayPage {
        # A program that is in front of everything as well can cover the overlay until the next refresh, for example
        # when it gets the focus back from the panel. A click would hit that program.
        WaitFor 'The overlay is in front' 5 { (OverlayColor).R -lt 200 }
        $place = Bounds (Overlay)
        [Test.Native]::RightClick($place.Left + 20, $place.Top + 10)
        WaitFor 'A click on the overlay opens the panel' 10 { PanelIsOpen }
        ClickItem page:overlay
        WaitFor 'The panel offers the transparency' 10 { Item transparency }
    }
    # The background of the overlay near its left edge, mixed with what is behind it.
    function OverlayColor {
        $place = Bounds (Overlay)
        $image = Capture ([Drawing.Rectangle]::new($place.Left + 2, $place.Top + [int]($place.Height / 2), 1, 1))
        $color = $image.GetPixel(0, 0)
        $image.Dispose()
        $color
    }
    Assert ((Overlay) -eq [IntPtr]::Zero) 'Nobody gets the overlay without asking for it'
    CloseNetMet
    Set-ItemProperty $settings overlay 1 -Type DWord
    Set-ItemProperty $settings overlayShortcut 0x60078 -Type DWord # Ctrl+Shift+F9
    Start-Process $exe
    WaitFor 'The overlay is visible' 30 { (Overlay) -ne [IntPtr]::Zero -and [Test.Native]::IsWindowVisible((Overlay)) }
    WaitFor 'NetMet is visible in the taskbar as well' 30 { DisplayIsVisible }
    $id = (Get-Process NetMet).Id
    # Another program that fills the whole screen and also wants to be in front of everything.
    $script = "$Output\cover.ps1"
    Set-Content $script @'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$form = [Windows.Forms.Form]@{ FormBorderStyle = 'None'; StartPosition = 'Manual'; Bounds = [Windows.Forms.Screen]::PrimaryScreen.Bounds; BackColor = 'Fuchsia'; TopMost = $true; ShowInTaskbar = $false }
[Windows.Forms.Application]::Run($form)
'@
    $cover = Start-Process pwsh -PassThru -NoNewWindow -ArgumentList '-NoProfile', '-File', "`"$script`""
    $screen = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    WaitFor 'The other program fills the screen' 60 {
        $image = Capture ([Drawing.Rectangle]::new($screen.Left + 5, $screen.Top + [int]($screen.Height / 2), 1, 1))
        $image.GetPixel(0, 0).ToArgb() -eq [Drawing.Color]::Fuchsia.ToArgb()
    }
    # The background is 0x18 in all channels, and 30 % of the color behind it shine through.
    WaitFor 'The overlay is in front of it and lets it shine through' 10 {
        $color = OverlayColor
        $color.G -lt 40 -and [Math]::Abs($color.R - 94) -lt 8
    }
    $place = Bounds (Overlay)
    Write-Host "Overlay: $place, background: $(OverlayColor)"
    Assert ($screen.Contains($place) -and $place.Top -lt 50) 'The overlay is at the top of the screen'
    Screenshot overlay

    [Test.Native]::Drag($place.Left + 30, $place.Top + 10, 0, 100)
    WaitFor 'The overlay can be dragged' 5 { (Bounds (Overlay)).Top -eq $place.Top + 100 }
    # Saved when the mouse button is released, which can be shortly after the last movement.
    WaitFor 'NetMet remembers where the overlay is' 5 { (Value $settings overlayY) -eq $place.Top + 100 }

    OpenOverlayPage
    Screenshot overlay-panel
    # The thumb covers 20 of the 240 units, so its middle moves within the other 220.
    $track = (Item transparency).Current.BoundingRectangle
    $x = [int]($track.Left + $track.Width * (10 + 220 * 40 / 90) / 240)
    [Test.Native]::Click([Test.Native+Rect]@{ Left = $x; Right = $x; Top = $track.Top; Bottom = $track.Bottom })
    WaitFor 'A click moves the slider' 5 { (Value $settings overlayTransparency) -eq 40 }
    [Windows.Forms.SendKeys]::SendWait('{RIGHT}{RIGHT}{PGUP}{PGUP}')
    WaitFor 'The keys change the transparency' 5 { (Value $settings overlayTransparency) -eq 62 }
    $range = (Item transparency).GetCurrentPattern([Windows.Automation.RangeValuePattern]::Pattern).Current
    Assert ($range.Value -eq 62 -and $range.Maximum -eq 90) 'Screen readers get the transparency'
    PanelScreenshot panel-overlay-slider
    ClosePanel
    WaitFor 'The overlay is more transparent now' 5 { [Math]::Abs((OverlayColor).R - 168) -lt 8 }
    Screenshot overlay-transparent

    # The other program has the keyboard, not NetMet.
    [Test.Native]::Click((New-Object Test.Native+Rect -Property @{ Left = $screen.Left; Top = $screen.Bottom - 200; Right = $screen.Left + 20; Bottom = $screen.Bottom - 180 }))
    [Test.Native]::Press((0x11, 0x10, 0x78)) # Ctrl+Shift+F9
    WaitFor 'The keys hide the overlay' 5 { (Overlay) -eq [IntPtr]::Zero }
    Assert ((Value $settings overlay) -eq 0) 'NetMet remembers that the keys hid the overlay'
    [Test.Native]::Press((0x11, 0x10, 0x78))
    WaitFor 'The keys show the overlay again' 5 { (Overlay) -ne [IntPtr]::Zero -and [Test.Native]::IsWindowVisible((Overlay)) }
    WaitFor 'It is in front of the other program' 5 { [Math]::Abs((OverlayColor).R - 168) -lt 8 }
    [void][Test.Native]::PostMessageW((Overlay), 0x10, [IntPtr]::Zero, [IntPtr]::Zero) # WM_CLOSE
    Start-Sleep 1
    Assert ((Overlay) -ne [IntPtr]::Zero) 'Another program cannot close the overlay'

    function Keys { (Item shortcut).Current.Name }
    function ShortcutHint { (Item 'setting:Tastenkombination').Current.Name }
    OpenOverlayPage
    Assert ((Keys) -eq 'Strg+Umschalt+F9') "The panel shows the keys ('$(Keys)')"
    ClickItem shortcut
    WaitFor 'The panel waits for new keys' 5 { (ShortcutHint) -like '*Tasten dr*Esc bricht ab*' }
    PanelScreenshot panel-shortcut-recording
    [Test.Native]::Press((, 0x4F)) # O
    WaitFor 'The panel says why a letter alone is not enough' 5 { (ShortcutHint) -like '*Strg oder Alt*' }
    Assert ((Value $settings overlayShortcut) -eq 0x60078) 'A letter alone is refused'
    PanelScreenshot panel-shortcut-refused
    [Test.Native]::Press((0x11, 0x10, 0x78))
    WaitFor 'The panel takes the old keys as well' 5 { (ShortcutHint) -like '*Gespeichert*' }
    Start-Sleep 1
    Assert ((Overlay) -ne [IntPtr]::Zero) 'The old keys do not switch the overlay while the panel waits for new ones'
    ClickItem shortcut
    WaitFor 'The panel waits for new keys again' 5 { (ShortcutHint) -like '*Esc bricht ab*' }
    $corner = New-Object Test.Native+Rect -Property @{ Left = $screen.Right - 40; Top = $screen.Top + 300; Right = $screen.Right - 20; Bottom = $screen.Top + 320 }
    [Test.Native]::Click($corner)
    WaitFor 'The panel closes when it loses the focus' 5 { -not (PanelIsOpen) }
    [Test.Native]::Press((0x11, 0x10, 0x78))
    WaitFor 'Then the old keys work again' 5 { (Overlay) -eq [IntPtr]::Zero }
    [Test.Native]::Press((0x11, 0x10, 0x78))
    WaitFor 'The overlay is back' 5 { (Overlay) -ne [IntPtr]::Zero }

    OpenOverlayPage
    ClickItem shortcut
    [Test.Native]::Press((0x12, 0x10, 0x4F)) # Alt+Shift+O
    WaitFor 'NetMet remembers the new keys' 5 { (Value $settings overlayShortcut) -eq 0x5004F }
    Assert ((Overlay) -ne [IntPtr]::Zero) 'Choosing the keys does not switch the overlay'
    WaitFor 'The panel shows the new keys' 5 { (Keys) -eq 'Alt+Umschalt+O' -and (ShortcutHint) -like '*Gespeichert*' }
    PanelScreenshot panel-shortcut-chosen
    ClickItem shortcut
    WaitFor 'The panel waits for other keys' 5 { (ShortcutHint) -like '*Esc bricht ab*' }
    [Test.Native]::Press((, 0x1B)) # Escape
    WaitFor 'Escape ends the choice of keys' 5 { (ShortcutHint) -notlike '*Esc bricht ab*' }
    Assert (PanelIsOpen) 'But the panel stays open'
    Assert ((Value $settings overlayShortcut) -eq 0x5004F) 'Escape keeps the keys'
    ClosePanel
    [Test.Native]::Press((0x11, 0x10, 0x78))
    Start-Sleep 1
    Assert ((Overlay) -ne [IntPtr]::Zero) 'The old keys do nothing any more'
    [Test.Native]::Press((0x12, 0x10, 0x4F))
    WaitFor 'The new keys hide the overlay' 5 { (Overlay) -eq [IntPtr]::Zero }
    [Test.Native]::Press((0x12, 0x10, 0x4F))
    WaitFor 'The new keys show the overlay' 5 { (Overlay) -ne [IntPtr]::Zero }

    OpenOverlayPage
    ClickItem shortcut
    [Test.Native]::Press((, 0x2E)) # Delete
    WaitFor 'Delete removes the keys' 5 { $null -eq (Value $settings overlayShortcut) }
    WaitFor 'The panel offers to choose keys' 5 { (Keys) -like 'Tastenkombination festlegen*' }
    ClosePanel

    OpenOverlayPage
    Assert (IsOn (Item overlay)) 'The panel shows that the overlay is on'
    Assert ((IsOn (Item overlay-section:disk)) -and -not (Item follow-taskbar)) 'The overlay shows the same as the taskbar at first'
    $width = (Bounds (Overlay)).Width
    ClickItem overlay-section:disk
    WaitFor 'The overlay has values of its own' 5 { ($own = Value $settings overlaySections) -contains 'network' -and $own -notcontains 'disk' }
    WaitFor 'The overlay gets narrower without the disk' 5 { (Bounds (Overlay)).Width -lt $width }
    Assert (-not (IsOn (Item overlay-section:disk))) 'The panel shows that the overlay has no disk'
    PanelScreenshot panel-overlay-own
    ClickItem page:system
    Assert (IsOn (Item section:disk)) 'The taskbar keeps the disk'
    ClickItem page:overlay
    ClickItem follow-taskbar
    WaitFor 'The overlay shows the same as the taskbar again' 5 { $null -eq (Value $settings overlaySections) -and (IsOn (Item overlay-section:disk)) }
    ClickItem overlay
    WaitFor 'The overlay is gone' 5 { (Overlay) -eq [IntPtr]::Zero }
    Assert ((Value $settings overlay) -eq 0) 'NetMet remembers that the overlay is off'
    Assert (-not (Item transparency).Current.IsEnabled) 'Without the overlay, its transparency has no effect'
    ClosePanel
    Assert ((Get-Process NetMet).Id -eq $id) 'NetMet kept running'
    Stop-Process -Id $cover.Id -Force

    Step 'Second screen'
    # The program in front of everything has just been closed, see OpenPanel.
    WaitFor 'The display on the main screen can be found' 10 {
        $script:mainPlace = Bounds (Display)
        $script:mainPlace.Height -gt 0
    }
    & pwsh -NoProfile -File "$PSScriptRoot\second-screen.ps1" "$env:TEMP\NetMet screen"
    Assert ($LASTEXITCODE -eq 0) 'There is a second screen'
    WaitFor 'The second screen has a taskbar' 30 { (SecondTaskbar) -ne [IntPtr]::Zero }
    WaitFor 'NetMet is visible in the taskbar of the second screen' 30 { DisplayIsVisible (SecondTaskbar) }
    WaitFor 'The display on the second screen covers no buttons and is left of the clock' 30 {
        try { $script:buttons = @(Buttons (SecondTaskbar)) } catch { Write-Host $_; return $false }
        $script:display = Bounds (Display (SecondTaskbar))
        $clock = @($buttons | Where-Object Class -like 'SystemTray.*')
        $buttons.Count -gt 2 -and $clock -and $display.Right -le ($clock.Left | Measure-Object -Minimum).Minimum -and
            -not ($buttons | Where-Object { $_.Left -lt $display.Right -and $_.Right -gt $display.Left })
    }
    $second = Bounds (SecondTaskbar)
    Write-Host "Display: $display, taskbar: $second"
    $buttons | Format-Table | Out-String | Write-Host
    Assert $second.Contains($display) 'The display lies inside the second taskbar'
    Assert ($display.Height -gt $mainPlace.Height) "It follows the larger scale of the second screen ($($display.Height) instead of $($mainPlace.Height) pixels)"
    Assert (DisplayIsVisible) 'NetMet is still visible on the main screen'
    Assert ([Math]::Abs((Bounds (Display)).Height - $mainPlace.Height) -le 1) 'The display on the main screen keeps its size'
    # A new screen stays black for a moment, with the whole taskbar on it.
    WaitFor 'The display can be seen on the second screen' 20 {
        $image = Capture (Bounds (Display (SecondTaskbar)))
        $colors = [Collections.Generic.HashSet[int]]::new()
        foreach ($x in 0..($image.Width - 1)) { foreach ($y in 0..($image.Height - 1)) { [void]$colors.Add($image.GetPixel($x, $y).ToArgb()) } }
        $image.Dispose()
        Write-Host "$($colors.Count) colors"
        $colors.Count -gt 20
    }
    TaskbarScreenshot taskbar-second-screen (SecondTaskbar)
    OpenPanel $null (SecondTaskbar)
    $window = Bounds (Panel)
    Write-Host "Panel: $window"
    Assert ($window.Left -ge $second.Left -and $window.Right -le $second.Right -and $window.Bottom -le $second.Top) 'The panel opens above the display on the second screen'
    PanelScreenshot panel-second-screen
    ClosePanel
    $place = Bounds (Display (SecondTaskbar))
    [Test.Native]::Drag($place.Left + 30, $place.Top + [int]($place.Height / 2), $place.Width - 40, 0)
    WaitFor 'Dragging works on the second screen' 5 { (Value $settings segmentOrder) -and @(Value $settings segmentOrder)[0] -ne 'network' }
    TaskbarScreenshot taskbar-second-screen-reordered (SecondTaskbar)
    TaskbarScreenshot taskbar-main-reordered
    Assert (-not (PanelIsOpen)) 'Dragging does not open the panel'
    OpenPanel page:system
    ClickItem reset-order
    WaitFor 'The standard order is back' 5 { $null -eq (Value $settings segmentOrder) }
    ClosePanel
    Assert ((Get-Process NetMet).Id -eq $id) 'NetMet kept running'

    Step 'Restart of the taskbar'
    $old = Taskbar
    Get-Process explorer | Stop-Process -Force
    foreach ($i in 1..20) {
        Start-Sleep 1
        if ((Taskbar) -ne [IntPtr]::Zero -and (Taskbar) -ne $old) { break }
        if ($i -eq 15) { Start-Process explorer.exe }
    }
    WaitFor 'There is a new taskbar' 60 { (Taskbar) -ne [IntPtr]::Zero -and (Taskbar) -ne $old }
    WaitFor 'NetMet is back in the new taskbar' 60 { DisplayIsVisible }
    WaitFor 'NetMet is back on the second screen' 60 { (SecondTaskbar) -ne [IntPtr]::Zero -and (DisplayIsVisible (SecondTaskbar)) }
    Assert ((Get-Process NetMet).Id -eq $id) 'NetMet kept running'
    Start-Sleep 5
    TaskbarScreenshot taskbar-after-restart
    & pnputil.exe /remove-device (Get-PnpDevice -Class Display | Where-Object InstanceId -like 'ROOT\DISPLAY\*').InstanceId | Write-Host
    WaitFor 'The second screen is gone' 30 { -not [Test.Native]::IsWindowVisible((SecondTaskbar)) }
    Start-Sleep 3
    Assert (DisplayIsVisible) 'NetMet stays visible on the main screen'
    Assert ((Get-Process NetMet).Id -eq $id) 'NetMet kept running without the second screen'

    Step 'Uninstall'
    Uninstall uninstall
    if ($driver) { Assert (Test-Path $driverEntry) 'The driver stays, as other programs may need it' }

    Step 'Update with a wrong signature'
    Copy-Item "$UpdateFiles\wrong.xml" "$UpdateFiles\site\appcast-windows.xml"
    $log = "$Output\server.log"
    # Sends a name for the installer that leads out of the folder for downloads.
    Set-Content "$Output\server.py" @'
import http.server, os, sys
class Handler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        if self.path.endswith('.xml') and os.path.exists(sys.argv[2]):
            return self.send_error(503)
        super().do_GET()
    def end_headers(self):
        if self.path == '/NetMet.msi':
            self.send_header('Content-Disposition', 'attachment; filename=..\\planted.msi')
        super().end_headers()
http.server.ThreadingHTTPServer(('127.0.0.1', 8123), lambda *a: Handler(*a, directory=sys.argv[1])).serve_forever()
'@
    $server = Start-Process python -PassThru -WindowStyle Hidden -RedirectStandardError $log -RedirectStandardOutput "$Output\server.txt" -ArgumentList '-u', "`"$Output\server.py`"", "`"$((Resolve-Path "$UpdateFiles\site").Path)`"", "`"$Output\broken`""
    WaitFor 'The update server answers' 30 {
        try { (Invoke-WebRequest http://127.0.0.1:8123/appcast-windows.xml -UseBasicParsing).StatusCode -eq 200 } catch { $false }
    }
    Msiexec install-1.0.0 @('/i', "`"$UpdateFiles\NetMet-1.0.0.msi`"")
    Assert ((InstalledVersion) -eq '1.0.0') 'Version 1.0.0 is installed'
    WaitFor 'NetMet downloaded the update' 90 { (Get-Content $log -Raw) -match 'GET /NetMet\.msi' }
    Start-Sleep 20
    Screenshot wrong-signature
    Assert ((InstalledVersion) -eq '1.0.0') 'NetMet refused the update with the wrong signature'
    Assert (Running) 'NetMet still runs'
    function NothingPlanted { Assert (-not (Get-ChildItem $env:TEMP, ([IO.Path]::GetTempPath()) -Filter planted.msi)) 'The server cannot choose where the download goes' }
    NothingPlanted

    Step 'Update'
    CloseNetMet
    Set-ItemProperty $settings TestSetting 'kept'
    Copy-Item "$UpdateFiles\right.xml" "$UpdateFiles\site\appcast-windows.xml"
    function InstallerWindows { Get-Process msiexec -ErrorAction Ignore | Where-Object { $_.MainWindowHandle -ne 0 } }
    $other = Start-Process msiexec.exe -PassThru -ArgumentList '/i', "`"$UpdateFiles\busy.msi`"", '/quiet', '/norestart'
    WaitFor 'Windows installs something else' 60 { Get-Process ping -ErrorAction Ignore }
    Start-Process $exe
    WaitFor 'The update has to wait for it' 90 { @(Get-Process msiexec | Where-Object { $_.Id -ne $other.Id -and $_.MainWindowHandle -ne 0 }).Count -gt 0 }
    Start-Sleep 10
    Screenshot update-refused
    Assert ((InstalledVersion) -eq '1.0.0') 'The update was not installed'
    Assert (Running) 'NetMet still runs after an update that Windows refused'
    InstallerWindows | Stop-Process -Force
    Get-Process ping | Stop-Process -Force
    Assert ($other.WaitForExit(60000)) 'The other installation is over'
    CloseNetMet
    Start-Process $exe
    WaitFor 'NetMet updated itself to 1.0.1' 180 { (InstalledVersion) -eq '1.0.1' }
    WaitFor 'The new version was started' 60 { (Running) -and (DisplayIsVisible) }
    Assert ((Value $settings TestSetting) -eq 'kept') 'The settings survived the update'
    Assert (Test-Path "$history\history-*.tsv") 'The history survived the update'
    Assert ((Value $settings Installed) -eq 1) 'NetMet is still marked as installed'
    WaitFor 'The installer is done' 60 { @(InstallerWindows).Count -eq 0 }

    NothingPlanted

    Step 'Update without a download'
    # WinSparkle opens the link of such an update, which nobody has signed. It could lead to a program.
    CloseNetMet
    Set-Content "$Output\linked.cmd" "echo opened > `"$Output\linked.txt`""
    Set-Content "$UpdateFiles\site\appcast-windows.xml" @"
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>
<sparkle:version>1.0.2</sparkle:version><link>file:///$("$Output\linked.cmd" -replace '\\', '/')</link>
</item></channel></rss>
"@
    function FeedRequests { @(Select-String -Path $log -Pattern 'GET /appcast-windows\.xml').Count }
    $before = FeedRequests
    Start-Process $exe
    WaitFor 'NetMet reads the feed' 90 { (FeedRequests) -gt $before }
    Start-Sleep 10
    Screenshot update-with-link
    Assert (-not (Test-Path "$Output\linked.txt")) 'NetMet does not open the link'
    Assert (Running) 'NetMet still runs after an update without a download'

    Step 'Updates after a failed check'
    CloseNetMet
    Set-Content "$Output\broken" 'The server answers with an error as long as this file exists.'
    Remove-ItemProperty "$settings\WinSparkle" LastCheckTime
    function FailedRequests { @(Select-String -Path $log -Pattern 'GET /appcast-windows\.xml HTTP/[\d.]+" 503').Count }
    $before = FailedRequests
    Start-Process $exe
    # One with a window and one in the background. The next one comes from the repetition.
    WaitFor 'NetMet repeats a check that failed' 90 { (FailedRequests) -ge $before + 3 }
    Remove-Item "$Output\broken"
    WaitFor 'A check worked' 60 { Value "$settings\WinSparkle" LastCheckTime }
    Assert (Running) 'NetMet still runs after failed checks'

    Step 'Uninstall the updated version'
    Uninstall uninstall-1.0.1
    Write-Host 'All checks passed.'
} catch {
    Write-Host "::error::$_"
    Write-Host $_.ScriptStackTrace
    Write-Host "Installed: $(InstalledVersion)"
    Get-Process NetMet, msiexec, explorer -ErrorAction Ignore | Format-Table Id, ProcessName, StartTime, MainWindowTitle | Out-String | Write-Host
    [Test.Native]::Windows() | Write-Host
    [Test.Native]::Events() | Write-Host
    Write-Host "Taskbar: $(Taskbar), with FindWindow: $([Test.Native]::FindWindowW('Shell_TrayWnd', [IntPtr]::Zero))"
    $screen = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    Write-Host "At the place of the clock: $([Test.Native]::At($screen.Right - 100, $screen.Bottom - 20) -join ' in ')"
    $main = [Test.Native]::FindWindowW('NetMetMain', [IntPtr]::Zero)
    $answer = [IntPtr]::Zero
    if ($main -ne [IntPtr]::Zero) { Write-Host "NetMet answers: $([Test.Native]::SendMessageTimeoutW($main, 0, 0, 0, 2, 3000, [ref]$answer) -ne 0)" }
    try { Buttons | Format-Table | Out-String | Write-Host } catch { Write-Host "No buttons: $_" }
    if (Test-Path $settings) { Get-ItemProperty $settings | Out-String | Write-Host }
    Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = (Get-Date).AddMinutes(-15) } -ErrorAction Ignore |
        Where-Object { $_.ProviderName -in 'Application Error', '.NET Runtime', 'MsiInstaller', 'Windows Error Reporting' } |
        Select-Object -First 15 | ForEach-Object { Write-Host "$($_.TimeCreated) $($_.ProviderName): $($_.Message)" }
    if (Test-Path "$Output\server.log") { Get-Content "$Output\server.log" | Write-Host }
    foreach ($file in Get-ChildItem $Output -Filter *install*.log) {
        Write-Host "== $($file.Name)"
        Select-String -Path $file.FullName -Pattern 'return value 3|NetMet|Error \d+|1603' | Select-Object -Last 60 | ForEach-Object { Write-Host $_.Line }
    }
    try { Screenshot failure } catch { Write-Host "No screenshot: $_" }
    exit 1
} finally {
    foreach ($process in $server, $cover) { if ($process) { Stop-Process -Id $process.Id -Force -ErrorAction Ignore } }
}
