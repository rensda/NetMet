using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.ServiceProcess;
using System.Threading;
using Microsoft.Win32;

/// Sets up and removes the service and its driver.
static class Setup {
    public const string ServiceName = "NetMetSensors";
    const string Uninstalls = @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\";
    const string Entry = Uninstalls + ServiceName;
    const string DriverEntry = Uninstalls + "PawnIO";
    const string DriverSetup = "PawnIO_setup.exe";
    const string DriverMark = "InstalledPawnIO";
    const int RestartRequired = 3010;
    const int DelayUntilRestart = 4;

    // Only administrators can write here, so nobody else can swap the program that runs with all rights.
    static readonly string Folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "NetMet Sensoren");
    static readonly string Exe = Path.Combine(Folder, "NetMetSensors.exe");
    /// What the user starts to remove the service, see uninstall.c.
    static readonly string Uninstaller = Path.Combine(Folder, "uninstall.exe");
    /// Known to the event log from the start. Otherwise the service would have to register itself there, for which .NET
    /// waits without an end if another program holds its mutex.
    const string EventSource = @"SYSTEM\CurrentControlSet\Services\EventLog\Application\" + ServiceName;
    static readonly string System32 = Environment.SystemDirectory;

    /// Whether the driver came with NetMet, perhaps with a service that has been removed since. Another version means that
    /// someone else has replaced it.
    public static bool InstalledDriver {
        get {
            return VersionOf(DriverEntry) is Version present && (VersionOf(Entry, DriverMark) == present || VersionOf(DriverEntry, DriverMark) == present);
        }
    }

    /// Returns what the user should know, or null.
    public static string? Install() {
        // Taken from this very program, whose resources come from the image in memory. Its folder belongs to
        // the user, so another program could have put a different file under its name by now.
        using var program = Program.Resource("NetMetSensors.exe");
        using var uninstaller = Program.Resource("uninstall.exe");
        if (program == null || uninstaller == null) throw new InvalidOperationException(Texts.Pick("Einrichten lässt sich der Dienst nur mit der Datei, die bei NetMet liegt.",
            "The service can only be set up with the file that comes with NetMet."));
        var own = Assembly.GetExecutingAssembly().GetName().Version;
        // Every user of this PC has their own NetMet, perhaps an older one.
        if (VersionOf(Entry) is Version installed && installed > own) throw new InvalidOperationException(Texts.Pick("Eine neuere Version ist bereits eingerichtet.",
            "A newer version is already set up."));

        // Before the entry that names it. If the drive is full, an older service stays as it is.
        Directory.CreateDirectory(Folder);
        Replace(Uninstaller, uninstaller);
        // Written next, so that whatever comes then can be removed again.
        using var entry = Registry.LocalMachine.CreateSubKey(Entry);
        entry.SetValue("DisplayName", "NetMet Sensoren");
        entry.SetValue("Publisher", "Rene Leitner");
        entry.SetValue("DisplayIcon", Uninstaller);
        entry.SetValue("InstallLocation", Folder);
        entry.SetValue("UninstallString", $"\"{Uninstaller}\" uninstall");
        entry.SetValue("QuietUninstallString", $"\"{Uninstaller}\" uninstall silent");
        entry.SetValue("NoModify", 1);
        entry.SetValue("NoRepair", 1);
        // Set again at the end, so that NetMet offers the setup again after a failure.
        entry.DeleteValue("DisplayVersion", throwOnMissingValue: false);

        try {
            Stop();
            return SetUp(entry, own, program);
        } catch {
            if (File.Exists(Exe)) {
                // Better an older service than none.
                StartAgain();
            } else {
                TakeBack();
            }
            throw;
        }
    }

    static string? SetUp(RegistryKey entry, Version own, Stream program) {
        // A service that crashed leaves its last values behind.
        SensorService.RemoveValues();
        Replace(Exe, program);
        using (var source = Registry.LocalMachine.CreateSubKey(EventSource)) {
            source.SetValue("EventMessageFile", Path.Combine(RuntimeEnvironment.GetRuntimeDirectory(), "EventLogMessages.dll"), RegistryValueKind.ExpandString);
        }
        var restart = InstallDriver(entry, Path.Combine(Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location), DriverSetup));

        // It starts with Windows, even if someone had switched it off. The driver only answers to the system and to
        // administrators, so no smaller account will do.
        Run("sc.exe", $"{(ServiceExists ? "config" : "create")} {ServiceName} binPath= \"\\\"{Exe}\\\" service\" start= auto DisplayName= \"NetMet Sensoren\"");
        Run("sc.exe", $"description {ServiceName} \"{Texts.Pick("Misst die Temperatur von CPU und RAM und die Drehzahl der Lüfter für NetMet.", "Measures the temperature of CPU and RAM and the speed of the fans for NetMet.")}\"");
        // Windows repeats the last action after every further crash.
        Run("sc.exe", $"failure {ServiceName} reset= 86400 actions= restart/60000/restart/60000/restart/600000");
        // Of all the rights of the system account, the service keeps only the one that every program has.
        Run("sc.exe", $"privs {ServiceName} SeChangeNotifyPrivilege");
        using (var service = new ServiceController(ServiceName)) {
            service.Start();
            service.WaitForStatus(ServiceControllerStatus.Running, TimeSpan.FromSeconds(30));
            // Running only means that it has started to look for sensors.
            if (!Wait(30, () => SensorService.HasMeasured || !IsRunning(service)) || !IsRunning(service)) {
                throw new InvalidOperationException(Texts.Pick("Der Dienst wurde eingerichtet, misst aber nicht. Näheres steht in der Ereignisanzeige von Windows unter „Anwendung“.",
                    "The service was set up but does not measure. The Windows Event Viewer has details under “Application”."));
            }
        }
        entry.SetValue("DisplayVersion", own.ToString(3));
        if (restart) return Texts.Pick("Der Treiber PawnIO ist eingerichtet. Die Messung beginnt nach einem Neustart von Windows.",
            "The driver PawnIO is set up. Measuring starts after Windows has been restarted.");
        // Some sensors only answer the second time.
        if (Wait(5, () => SensorService.HasFoundSensors)) return null;
        return Texts.Pick("Der Dienst läuft, findet auf diesem PC aber keine Temperatur der CPU.",
            "The service is running but finds no temperature of the CPU on this PC.");
    }

    /// Returns what the user should know, or null.
    public static string? Uninstall(bool withDriver) {
        Stop();
        if (ServiceExists) Run("sc.exe", $"delete {ServiceName}");
        SensorService.RemoveValues();
        // The mark moves to the driver's own entry, which goes together with the driver.
        if (InstalledDriver) {
            using var driver = Registry.LocalMachine.OpenSubKey(DriverEntry, writable: true);
            driver.SetValue(DriverMark, VersionOf(DriverEntry)!.ToString());
        }
        Registry.LocalMachine.DeleteSubKeyTree(Entry, throwOnMissingSubKey: false);
        Registry.LocalMachine.DeleteSubKeyTree(EventSource, throwOnMissingSubKey: false);
        Discard(Exe);
        Discard(Uninstaller);
        Wait(10, () => !Directory.Exists(Folder) || Try(() => Directory.Delete(Folder, recursive: true)));
        // Last, because the driver has its own entry among the installed apps, where it can be removed too.
        if (!withDriver || VersionOf(DriverEntry) == null) return null;
        try {
            RemoveDriver();
            return null;
        } catch (Exception error) {
            return Texts.Pick($"Der Dienst ist entfernt, der Treiber PawnIO aber nicht: {error.Message}\n\nEr steht in den Windows-Einstellungen unter den installierten Apps.",
                $"The service is removed, but the driver PawnIO is not: {error.Message}\n\nIt is listed in the Windows settings among the installed apps.");
        }
    }

    /// The old program only goes once the new one is complete, because the drive may be full.
    static void Replace(string program, Stream content) {
        var written = program + ".new";
        try {
            using (var file = new FileStream(written, FileMode.Create)) content.CopyTo(file);
            Discard(program);
            File.Move(written, program);
        } catch {
            Try(() => File.Delete(written));
            throw;
        }
    }

    /// Windows lets nobody delete or overwrite a program that is still running, not even itself, but it can be moved.
    static void Discard(string program) {
        if (!File.Exists(program)) return;
        var target = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "Temp", $"NetMetSensors-{Guid.NewGuid():N}.tmp");
        // A virus scanner may hold it for a moment.
        Wait(10, () => Try(() => File.Move(program, target)));
        if (!Try(() => File.Delete(target))) MoveFileEx(target, null, DelayUntilRestart);
    }

    static bool Try(Action action) {
        try {
            action();
            return true;
        } catch (Exception error) when (error is IOException or UnauthorizedAccessException) {
            return false;
        }
    }

    /// Returns whether Windows has to be restarted before the driver works.
    static bool InstallDriver(RegistryKey entry, string source) {
        // Checked and run where only administrators can change it.
        var setup = Path.Combine(Folder, DriverSetup);
        File.Copy(source, setup, overwrite: true);
        try {
            if (Hash(setup) != ExpectedHash) throw new InvalidOperationException(Texts.Pick($"{DriverSetup} ist beschädigt. Bitte NetMet neu installieren.",
                $"{DriverSetup} is damaged. Please install NetMet again."));
            var own = Parse(FileVersionInfo.GetVersionInfo(setup).FileVersion) ?? throw new InvalidOperationException(Texts.Pick($"{DriverSetup} nennt keine Version.",
                $"{DriverSetup} names no version."));
            var restart = false;
            if (VersionOf(DriverEntry) is Version installed) {
                if (installed >= own) return false;
                // Another program's driver is none of our business unless it is too old for LibreHardwareMonitor.
                if (!InstalledDriver) {
                    if (installed.Major >= 2) return false;
                    throw new InvalidOperationException(Texts.Pick($"Der vorhandene Treiber PawnIO {installed} ist zu alt. Bitte erst in den Windows-Einstellungen entfernen und dann noch einmal versuchen.",
                        $"The existing driver PawnIO {installed} is too old. Please remove it in the Windows settings first and then try again."));
                }
                // Its setup does not replace every older version.
                restart = RemoveDriver();
            }
            // Written first, so that the driver is not forgotten if anything goes wrong.
            entry.SetValue(DriverMark, own.ToString());
            return Run(setup, "-install -silent", RestartRequired) == RestartRequired || restart;
        } finally {
            if (VersionOf(DriverEntry) == null) entry.DeleteValue(DriverMark, throwOnMissingValue: false);
            Discard(setup);
        }
    }

    static string ExpectedHash => Assembly.GetExecutingAssembly().GetCustomAttributes<AssemblyMetadataAttribute>().Single(data => data.Key == "DriverSetup").Value;

    static string Hash(string file) {
        using var algorithm = SHA256.Create();
        using var stream = File.OpenRead(file);
        return string.Concat(algorithm.ComputeHash(stream).Select(value => value.ToString("x2")));
    }

    static bool RemoveDriver() {
        using var driver = Registry.LocalMachine.OpenSubKey(DriverEntry);
        return Run(Path.Combine((string)driver.GetValue("InstallLocation"), "uninstall.exe"), "-uninstall -silent", RestartRequired) == RestartRequired;
    }

    static Version? VersionOf(string key, string value = "DisplayVersion") {
        using var entry = Registry.LocalMachine.OpenSubKey(key);
        return Parse(entry?.GetValue(value) as string);
    }

    /// Three numbers. Otherwise 2.2.0.0 would be newer than 2.2.0.
    static Version? Parse(string? text) =>
        Version.TryParse(text, out var version) ? new Version(version.Major, version.Minor, Math.Max(version.Build, 0)) : null;

    static bool Wait(int seconds, Func<bool> condition) {
        for (var end = DateTime.UtcNow.AddSeconds(seconds); DateTime.UtcNow < end; Thread.Sleep(250)) {
            if (condition()) return true;
        }
        return condition();
    }

    static bool IsRunning(ServiceController service) {
        service.Refresh();
        return service.Status == ServiceControllerStatus.Running;
    }

    static bool ServiceExists => Array.Exists(ServiceController.GetServices(), service => service.ServiceName == ServiceName);

    /// Without the program, nothing could remove the entry among the installed apps any more.
    static void TakeBack() {
        try {
            Uninstall(withDriver: false);
        } catch (Exception) {
            // The user already gets to see the first error.
        }
    }

    static void StartAgain() {
        if (!File.Exists(Exe) || !ServiceExists) return;
        using var service = new ServiceController(ServiceName);
        try {
            // It may still be about to stop.
            Wait(30, () => {
                service.Refresh();
                return service.Status != ServiceControllerStatus.StopPending;
            });
            if (service.Status == ServiceControllerStatus.Stopped) service.Start();
        } catch (InvalidOperationException) {
            // The user already gets to see the first error.
        }
    }

    static void Stop() {
        if (!ServiceExists) return;
        using var service = new ServiceController(ServiceName);
        if (service.Status == ServiceControllerStatus.Stopped) return;
        if (service.Status != ServiceControllerStatus.StopPending) service.Stop();
        service.WaitForStatus(ServiceControllerStatus.Stopped, TimeSpan.FromSeconds(30));
    }

    /// Runs a program and waits for it. A name without a folder means one that belongs to Windows.
    static int Run(string program, string arguments, int alsoFine = 0) {
        var path = Path.Combine(System32, program);
        using var process = Process.Start(new ProcessStartInfo(path, arguments) { UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = System32 });
        process.WaitForExit();
        if (process.ExitCode != 0 && process.ExitCode != alsoFine) {
            throw new InvalidOperationException($"{Path.GetFileName(program)} {arguments.Split(' ')[0]}: {Texts.Pick("Fehler", "error")} {process.ExitCode}");
        }
        return process.ExitCode;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern bool MoveFileEx(string source, string? target, int flags);
}
