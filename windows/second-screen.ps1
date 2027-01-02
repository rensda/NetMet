# Adds a second, virtual screen with a scale of 150 %, so that test.ps1 finds a taskbar on another screen. Meant for CI.
# The driver is the open source Virtual Display Driver (MIT), https://github.com/VirtualDrivers/Virtual-Display-Driver.
# Usage: pwsh windows/second-screen.ps1 <empty folder for the driver>
param([Parameter(Mandatory)][string]$Folder)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$version = '26.12.3'
$name, $hash = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') {
    'VirtualDisplayDriver-ARM64.Driver.Only.zip', '7cab01391c58219fd37d04d01114a1f9b55241c321b3b0b074ffbaa3868c2274'
} else {
    'VirtualDisplayDriver-x64.Driver.Only.zip', '9238068c6288e05445381e7bfb111d71e1a554d44f5f9293d5156d181c83c066'
}
$Folder = (New-Item -ItemType Directory -Force $Folder).FullName
& curl.exe -sSfL --retry 3 -o "$Folder\driver.zip" "https://github.com/VirtualDrivers/Virtual-Display-Driver/releases/download/$version/$name"
if ($LASTEXITCODE) { throw 'The driver could not be downloaded.' }
if ((Get-FileHash "$Folder\driver.zip" -Algorithm SHA256).Hash -ne $hash) { throw 'The driver is not the expected file.' }
Expand-Archive "$Folder\driver.zip" "$Folder\driver"
Get-ChildItem "$Folder\driver" -Recurse -File | ForEach-Object { Write-Host "$($_.FullName.Substring($Folder.Length)) $($_.Length)" }
$inf = (Get-ChildItem "$Folder\driver" -Recurse -Filter *.inf).FullName

# Without this, Windows asks whether to trust the publisher.
$signature = Get-AuthenticodeSignature (Get-ChildItem "$Folder\driver" -Recurse -Filter *.cat).FullName
Write-Host "Signature: $($signature.Status), $($signature.SignerCertificate.Subject)"
if ($signature.Status -ne 'Valid') { throw 'The driver has no valid signature.' }
$store = [Security.Cryptography.X509Certificates.X509Store]::new('TrustedPublisher', 'LocalMachine')
$store.Open('ReadWrite')
$store.Add($signature.SignerCertificate)
$store.Close()

Add-Type -Namespace Screen -Name Native -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)] public struct Device { public int Size; public Guid Class; public uint Instance; public IntPtr Reserved; }
[DllImport("setupapi.dll", SetLastError = true)] static extern IntPtr SetupDiCreateDeviceInfoList(ref Guid kind, IntPtr window);
[DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool SetupDiCreateDeviceInfoW(IntPtr list, string name, ref Guid kind, string description, IntPtr window, uint flags, ref Device device);
[DllImport("setupapi.dll", SetLastError = true)] static extern bool SetupDiSetDeviceRegistryPropertyW(IntPtr list, ref Device device, uint property, byte[] data, int size);
[DllImport("setupapi.dll", SetLastError = true)] static extern bool SetupDiCallClassInstaller(uint function, IntPtr list, ref Device device);
[DllImport("newdev.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool UpdateDriverForPlugAndPlayDevicesW(IntPtr window, string id, string inf, uint flags, out bool restart);
[DllImport("user32.dll")] public static extern int SetDisplayConfig(uint paths, IntPtr path, uint modes, IntPtr mode, uint flags);
[DllImport("user32.dll")] static extern int GetDisplayConfigBufferSizes(uint flags, out int paths, out int modes);
[DllImport("user32.dll")] static extern int QueryDisplayConfig(uint flags, ref int paths, byte[] path, ref int modes, byte[] mode, IntPtr topology);
[DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(byte[] request);
[DllImport("user32.dll")] static extern int DisplayConfigSetDeviceInfo(byte[] request);
static byte[] Request(int kind, int size, byte[] paths, int path) {
    var request = new byte[size];
    BitConverter.GetBytes(kind).CopyTo(request, 0);
    BitConverter.GetBytes(size).CopyTo(request, 4);
    Array.Copy(paths, path * 72, request, 8, 12); // The adapter and the number of the source.
    return request;
}
static void Expect(int result) { if (result != 0) throw new System.ComponentModel.Win32Exception(result); }
/// Shows everything on this screen at 150 %. Windows has no documented call for that, its settings use this one.
public static void Enlarge(string screen) {
    int paths, modes;
    Expect(GetDisplayConfigBufferSizes(2, out paths, out modes)); // QDC_ONLY_ACTIVE_PATHS
    var path = new byte[paths * 72];
    Expect(QueryDisplayConfig(2, ref paths, path, ref modes, new byte[modes * 64], IntPtr.Zero));
    for (var i = 0; i < paths; i++) {
        var name = Request(1, 84, path, i); // DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME
        Expect(DisplayConfigGetDeviceInfo(name));
        if (System.Text.Encoding.Unicode.GetString(name, 20, 64).TrimEnd('\0') != screen) continue;
        var scale = Request(-3, 32, path, i);
        Expect(DisplayConfigGetDeviceInfo(scale));
        // Steps from the recommended scale: 100, 125, 150 %. The first number is the way down to 100 %.
        var wanted = Request(-4, 24, path, i);
        BitConverter.GetBytes(2 + BitConverter.ToInt32(scale, 20)).CopyTo(wanted, 20);
        Expect(DisplayConfigSetDeviceInfo(wanted));
        return;
    }
    throw new Exception("There is no screen " + screen);
}
static void Check(bool worked) { if (!worked) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error()); }
/// Adds a device that is not plugged in anywhere, and installs its driver.
public static void Add(string id, string inf) {
    var kind = new Guid("4d36e968-e325-11ce-bfc1-08002be10318"); // Display adapters
    var list = SetupDiCreateDeviceInfoList(ref kind, IntPtr.Zero);
    var device = new Device { Size = Marshal.SizeOf<Device>() };
    Check(SetupDiCreateDeviceInfoW(list, "Display", ref kind, null, IntPtr.Zero, 1, ref device)); // DICD_GENERATE_ID
    var ids = System.Text.Encoding.Unicode.GetBytes(id + "\0\0");
    Check(SetupDiSetDeviceRegistryPropertyW(list, ref device, 1, ids, ids.Length)); // SPDRP_HARDWAREID
    Check(SetupDiCallClassInstaller(0x19, list, ref device)); // DIF_REGISTERDEVICE
    bool restart;
    Check(UpdateDriverForPlugAndPlayDevicesW(IntPtr.Zero, id, inf, 1, out restart)); // INSTALLFLAG_FORCE
    Console.WriteLine("Restart needed: " + restart);
}
'@
$id = [regex]::Match((Get-Content $inf -Raw), '(?im)^.*,\s*(Root\\\w+)').Groups[1].Value
Write-Host "Device: $id"
# The driver looks for its settings in a fixed place.
$config = Get-ChildItem "$Folder\driver" -Recurse -Filter vdd_settings.xml | Select-Object -First 1
if ($config) {
    [void](New-Item -ItemType Directory -Force C:\VirtualDisplayDriver)
    Copy-Item $config.FullName C:\VirtualDisplayDriver
}
[Screen.Native]::Add($id, $inf)

Add-Type -AssemblyName System.Windows.Forms
foreach ($i in 1..20) {
    Start-Sleep 1
    # SDC_APPLY | SDC_TOPOLOGY_EXTEND: one desktop over both screens instead of the same picture twice.
    $result = [Screen.Native]::SetDisplayConfig(0, [IntPtr]::Zero, 0, [IntPtr]::Zero, 0x84)
    if ([Windows.Forms.SystemInformation]::MonitorCount -gt 1) { break }
}
Write-Host "Extended: $result, screens: $([Windows.Forms.SystemInformation]::MonitorCount)"
if ([Windows.Forms.SystemInformation]::MonitorCount -lt 2) {
    pnputil /enum-devices /class Display /problem | Write-Host
    throw 'There is no second screen.'
}
$screen = [Windows.Forms.Screen]::AllScreens | Where-Object { -not $_.Primary } | Select-Object -First 1
[Screen.Native]::Enlarge($screen.DeviceName)
Write-Host "$($screen.DeviceName) at 150 %"
