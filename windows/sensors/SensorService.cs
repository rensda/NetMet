using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
using System.ServiceProcess;
using System.Threading;
using LibreHardwareMonitor.Hardware;
using Microsoft.Win32;

/// Measures every two seconds and leaves the result in the registry. Everyone may read there, but only administrators may
/// write, so the service takes no orders and has nothing to protect. The key is volatile: it stays in memory, not on the drive.
sealed class SensorService : ServiceBase {
    const string Parent = @"SOFTWARE\NetMet";
    const string Values = Parent + @"\Sensors";

    readonly ManualResetEvent stop = new(false);
    Thread? thread;

    public SensorService() => ServiceName = Setup.ServiceName;

    protected override void OnStart(string[] arguments) {
        var uptime = Stopwatch.StartNew();
        var endurance = new Endurance(() => new Source(), stop.WaitOne, () => uptime.Elapsed, Log);
        thread = new Thread(endurance.Run) { IsBackground = true };
        thread.Start();
    }

    protected override void OnStop() {
        stop.Set();
        thread?.Join(TimeSpan.FromSeconds(20));
    }

    static void Log(Exception error) =>
        EventLog.WriteEntry(Setup.ServiceName, $"Die Messung ist fehlgeschlagen und wird wiederholt. Fehler stehen hier höchstens einmal pro Stunde.\n\n{error}", EventLogEntryType.Error);

    sealed class Source : ISource {
        readonly Computer computer = new();
        readonly RegistryKey key;

        public Source() {
            try {
                // Opened while still empty, because Close does nothing if Open fails.
                computer.Open();
                computer.IsMotherboardEnabled = true;
                computer.IsCpuEnabled = true;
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

    static void Update(IHardware hardware) {
        hardware.Update();
        foreach (var part in hardware.SubHardware) Update(part);
    }

    static List<Reading> Temperatures(Computer computer, HardwareType type) =>
        computer.Hardware.Where(hardware => hardware.HardwareType == type)
            .SelectMany(hardware => hardware.Sensors.Concat(hardware.SubHardware.SelectMany(part => part.Sensors)))
            .Where(sensor => sensor.SensorType == SensorType.Temperature && sensor.Value.HasValue)
            .Select(sensor => new Reading(sensor.Name, sensor.Value!.Value)).ToList();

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

    [DllImport("kernel32.dll")]
    static extern ulong GetTickCount64();
}
