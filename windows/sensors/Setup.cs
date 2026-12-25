using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.ServiceProcess;
using Microsoft.Win32;

/// Sets up and removes the service and its driver.
static class Setup {
    public const string ServiceName = "NetMetSensors";
    const string Uninstalls = @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\";
    const string Entry = Uninstalls + ServiceName;
    const string DriverEntry = Uninstalls + "PawnIO";
    const string DriverMark = "InstalledPawnIO";
    const int RestartRequired = 3010;

    // Only administrators can write here, so nobody else can swap the program that runs with all rights.
    static readonly string Folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "NetMet Sensoren");
    static readonly string Exe = Path.Combine(Folder, "NetMetSensors.exe");
    static readonly string System32 = Environment.SystemDirectory;

    /// Whether the driver came with NetMet and not with another program.
    public static bool InstalledDriver {
        get {
            using var entry = Registry.LocalMachine.OpenSubKey(Entry);
            return entry?.GetValue(DriverMark) is 1;
        }
    }

    static bool DriverExists {
        get {
            using var entry = Registry.LocalMachine.OpenSubKey(DriverEntry);
            return entry != null;
        }
    }

    /// Returns whether Windows has to be restarted before the driver works.
    public static bool Install() {
        Stop();
        Directory.CreateDirectory(Folder);
        var self = Assembly.GetExecutingAssembly().Location;
        if (!string.Equals(self, Exe, StringComparison.OrdinalIgnoreCase)) File.Copy(self, Exe, overwrite: true);

        // Written first, so that whatever comes next can be removed again.
        using var entry = Registry.LocalMachine.CreateSubKey(Entry);
        entry.SetValue("DisplayName", "NetMet Sensoren");
        entry.SetValue("Publisher", "Rene Leitner");
        entry.SetValue("DisplayIcon", Exe);
        entry.SetValue("InstallLocation", Folder);
        entry.SetValue("UninstallString", $"\"{Exe}\" uninstall");
        entry.SetValue("QuietUninstallString", $"\"{Exe}\" uninstall silent");
        entry.SetValue("NoModify", 1);
        entry.SetValue("NoRepair", 1);

        var restart = false;
        if (!DriverExists) {
            restart = InstallDriver();
            entry.SetValue(DriverMark, 1);
        }

        if (!ServiceExists) {
            // It starts with Windows. The driver only answers to the system and to administrators, so no smaller account will do.
            Run("sc.exe", $"create {ServiceName} binPath= \"\\\"{Exe}\\\" service\" start= auto DisplayName= \"NetMet Sensoren\"");
        }
        Run("sc.exe", $"description {ServiceName} \"Misst die Temperatur von CPU und Mainboard für NetMet.\"");
        Run("sc.exe", $"failure {ServiceName} reset= 86400 actions= restart/60000/restart/60000//");
        // Of all the rights of the system account, the service keeps only the one that every program has.
        Run("sc.exe", $"privs {ServiceName} SeChangeNotifyPrivilege");
        using (var service = new ServiceController(ServiceName)) {
            service.Start();
            service.WaitForStatus(ServiceControllerStatus.Running, TimeSpan.FromSeconds(30));
        }
        // Only now, so that NetMet offers the setup again after a failure.
        entry.SetValue("DisplayVersion", Assembly.GetExecutingAssembly().GetName().Version.ToString(3));
        return restart;
    }

    public static void Uninstall(bool withDriver) {
        Stop();
        if (ServiceExists) Run("sc.exe", $"delete {ServiceName}");
        if (withDriver && DriverExists) {
            using var driver = Registry.LocalMachine.OpenSubKey(DriverEntry);
            Run(Path.Combine((string)driver.GetValue("InstallLocation"), "uninstall.exe"), "-uninstall -silent", RestartRequired);
        }
        SensorService.RemoveValues();
        Registry.LocalMachine.DeleteSubKeyTree(Entry, throwOnMissingSubKey: false);
        if (Directory.Exists(Folder)) {
            // A running program cannot delete itself.
            var command = $"/d /c \"ping -n 3 127.0.0.1 >nul & rmdir /s /q \"{Folder}\"\"";
            Process.Start(new ProcessStartInfo(Path.Combine(System32, "cmd.exe"), command) { UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = System32 });
        }
    }

    static bool InstallDriver() {
        var setup = Path.Combine(Folder, "PawnIO_setup.exe");
        try {
            using (var source = Program.Resource("PawnIO_setup.exe")!)
            using (var target = File.Create(setup)) {
                source.CopyTo(target);
            }
            return Run(setup, "-install -silent", RestartRequired) == RestartRequired;
        } finally {
            File.Delete(setup);
        }
    }

    static bool ServiceExists => Array.Exists(ServiceController.GetServices(), service => service.ServiceName == ServiceName);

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
            throw new InvalidOperationException($"{Path.GetFileName(program)} {arguments.Split(' ')[0]}: Fehler {process.ExitCode}");
        }
        return process.ExitCode;
    }
}
