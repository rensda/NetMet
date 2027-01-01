using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.ServiceProcess;
using System.Threading;
using LibreHardwareMonitor.Hardware;
using Microsoft.Win32;
using Microsoft.Win32.SafeHandles;

/// Measures every two seconds and leaves the result in the registry. Everyone may read there, but only administrators may
/// write, so the service has nothing to protect. The key is volatile: it stays in memory, not on the drive. The only order that the
/// service takes is to count frames, which anyone gives by creating an event without content.
sealed class SensorService : ServiceBase {
    const string Parent = @"SOFTWARE\NetMet";
    const string Values = Parent + @"\Sensors";

    readonly ManualResetEvent stop = new(false);
    Thread[] threads = [];

    public SensorService() {
        ServiceName = Setup.ServiceName;
        // Starting and stopping need no entry in the event log and must not wait for it.
        AutoLog = false;
    }

    protected override void OnStart(string[] arguments) {
        var uptime = Stopwatch.StartNew();
        // Apart from each other, because some sensors take their time and frames are counted every second.
        Endurance[] endurances = [
            new(() => new Source(), stop.WaitOne, () => uptime.Elapsed, Log),
            new(() => new Frames(), stop.WaitOne, () => uptime.Elapsed, Log, TimeSpan.FromSeconds(1)),
        ];
        threads = Array.ConvertAll(endurances, endurance => new Thread(endurance.Run) { IsBackground = true });
        foreach (var thread in threads) thread.Start();
    }

    protected override void OnStop() {
        stop.Set();
        foreach (var thread in threads) thread.Join(TimeSpan.FromSeconds(20));
        // One of them may have written after the other had cleaned up.
        RemoveValues();
    }

    static void Log(Exception error) =>
        EventLog.WriteEntry(Setup.ServiceName, $"Die Messung ist fehlgeschlagen und wird wiederholt. Fehler stehen hier höchstens einmal pro Stunde.\n\n{error}", EventLogEntryType.Error);

    sealed class Source : ISource {
        readonly Computer computer = new();
        readonly RegistryKey key;
        /// The fans that have turned since then.
        readonly HashSet<string> turned = [];
        /// Asked before the library does. Without the driver, it reads nothing but zeros from then on.
        readonly bool hadDriver = HasDriver;

        /// Another program can set up the driver at any time.
        public bool IsOutdated => !hadDriver && HasDriver;

        public Source() {
            try {
                // Opened while still empty, because Close does nothing if Open fails.
                computer.Open();
                computer.IsMotherboardEnabled = true;
                computer.IsCpuEnabled = true;
                computer.IsMemoryEnabled = true;
                key = Registry.LocalMachine.CreateSubKey(Values, RegistryKeyPermissionCheck.ReadWriteSubTree, RegistryOptions.Volatile);
            } catch {
                computer.Close();
                throw;
            }
        }

        public void Measure() {
            foreach (var hardware in computer.Hardware) Update(hardware);
            var cpu = Temperatures(computer, HardwareType.Cpu);
            var board = Temperatures(computer, HardwareType.Motherboard);
            Write(key, "Cpu", Choice.Cpu(cpu, board)?.Celsius);
            var choice = Choice.Board(board);
            Write(key, "Mainboard", choice?.Celsius);
            if (choice is { IsCertain: false }) key.SetValue("MainboardSensor", choice.Name);
            else key.DeleteValue("MainboardSensor", throwOnMissingValue: false);
            var modules = Choice.Memory(computer.Hardware.Where(IsMemoryModule).Select(Temperatures));
            // A module without a value is there all the same, so the value says how many there are.
            if (modules.Length > 0) key.SetValue("Memory", modules, RegistryValueKind.MultiString);
            else key.DeleteValue("Memory", throwOnMissingValue: false);
            var fans = Choice.Fans(computer.Hardware.Where(hardware => hardware.HardwareType == HardwareType.Motherboard).SelectMany(Fans), turned);
            if (fans.Length > 0) key.SetValue("Fans", fans, RegistryValueKind.MultiString);
            else key.DeleteValue("Fans", throwOnMissingValue: false);
            // Last, so that an error leaves the old time. NetMet then soon ignores the values.
            key.SetValue("Updated", (long)GetTickCount64(), RegistryValueKind.QWord);
        }

        public void Dispose() {
            try {
                RemoveValues();
            } finally {
                key.Dispose();
                computer.Close();
            }
        }
    }

    /// Counts frames, but only while a NetMet shows them.
    sealed class Frames : ISource {
        const string Wish = @"Global\NetMetFrameRate";
        readonly FrameCounter counter = new();
        FrameTrace? trace;

        public bool IsOutdated => trace is { IsRunning: false };

        public void Measure() {
            if (!IsWanted) {
                Dispose();
                return;
            }
            trace ??= new FrameTrace(counter);
            // Opened each time, because the other source removes the key when it starts again.
            using var key = Registry.LocalMachine.CreateSubKey(Values, RegistryKeyPermissionCheck.ReadWriteSubTree, RegistryOptions.Volatile);
            key.SetValue("FrameRates", counter.Rates(DateTime.UtcNow.ToFileTimeUtc()), RegistryValueKind.MultiString);
            key.SetValue("FrameRatesUpdated", (long)GetTickCount64(), RegistryValueKind.QWord);
        }

        public void Dispose() {
            if (trace == null) return;
            trace.Dispose();
            trace = null;
            using var key = Registry.LocalMachine.OpenSubKey(Values, writable: true);
            key?.DeleteValue("FrameRates", throwOnMissingValue: false);
            key?.DeleteValue("FrameRatesUpdated", throwOnMissingValue: false);
        }

        static bool IsWanted {
            get {
                if (!EventWaitHandle.TryOpenExisting(Wish, EventWaitHandleRights.Synchronize, out var wish)) return false;
                wish.Dispose();
                return true;
            }
        }
    }

    static void Update(IHardware hardware) {
        hardware.Update();
        foreach (var part in hardware.SubHardware) Update(part);
    }

    static List<Reading> Temperatures(Computer computer, HardwareType type) =>
        computer.Hardware.Where(hardware => hardware.HardwareType == type).SelectMany(Temperatures).ToList();

    static List<Reading> Temperatures(IHardware hardware) =>
        hardware.Sensors.Concat(hardware.SubHardware.SelectMany(part => part.Sensors))
            .Where(sensor => sensor.SensorType == SensorType.Temperature && sensor.Value.HasValue)
            .Select(sensor => new Reading(sensor.Name, sensor.Value!.Value)).ToList();

    static IEnumerable<FanReading> Fans(IHardware board) =>
        board.SubHardware.SelectMany(part => part.Sensors).Where(sensor => sensor.SensorType == SensorType.Fan)
            .Select(sensor => new FanReading(sensor.Identifier.ToString(), sensor.Name, sensor.Value));

    /// The library also lists the memory as a whole, as physical and as virtual memory.
    static bool IsMemoryModule(IHardware hardware) =>
        hardware.HardwareType == HardwareType.Memory && hardware.Identifier.ToString().StartsWith("/memory/dimm/", StringComparison.Ordinal);

    /// In tenths of a degree.
    static void Write(RegistryKey key, string name, double? celsius) {
        if (celsius is double value) key.SetValue(name, (int)Math.Round(value * 10), RegistryValueKind.DWord);
        else key.DeleteValue(name, throwOnMissingValue: false);
    }

    public static void RemoveValues() => Registry.LocalMachine.DeleteSubKeyTree(Parent, throwOnMissingSubKey: false);

    public static bool HasMeasured => Has("Updated");
    public static bool HasFoundSensors => Has("Cpu") || Has("Mainboard");

    static bool Has(string value) {
        using var key = Registry.LocalMachine.OpenSubKey(Values);
        return key?.GetValue(value) != null;
    }

    static bool HasDriver {
        get {
            const uint readAndWrite = 0xC0000000, share = 3, openExisting = 3;
            using var device = CreateFile(@"\\?\GLOBALROOT\Device\PawnIO", readAndWrite, share, IntPtr.Zero, openExisting, 0, IntPtr.Zero);
            return !device.IsInvalid;
        }
    }

    [DllImport("kernel32.dll")]
    static extern ulong GetTickCount64();

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint creation, uint flags, IntPtr template);
}
