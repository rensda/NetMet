using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

/// A temperature sensor.
sealed record Reading(string Name, double Celsius);

/// A fan or a pump. `Id` stays the same after a restart. Without a speed it reports nothing.
sealed record FanReading(string Id, string Name, double? Speed);

/// Picks the right sensor. The names are those of LibreHardwareMonitor, which knows many mainboards but not all.
static class Choice {
    // From the best to the worst. Intel, AMD Ryzen, older AMD.
    static readonly string[] PackageNames =
        ["CPU Package", "Core (Tctl/Tdie)", "Core (Tdie)", "Core (Tctl)", "CCDs Max (Tdie)", "Core Max", "CPU Cores", "Core #1"];
    // The mainboard measures the CPU too, less exactly.
    static readonly string[] CpuNamesOnBoard = ["CPU Package", "CPU (PECI)", "CPU Core", "CPU"];
    // The average of the cores. AMD measures each group of cores, and with a single group there is no average.
    static readonly string[] CoreNames = ["Core Average", "CCDs Average (Tdie)", "CCD1 (Tdie)"];

    /// The whole processor, which is as hot as its hottest spot. Without such a sensor, the best there is.
    public static Reading? Package(IReadOnlyList<Reading> cpu, IReadOnlyList<Reading> board) =>
        First(cpu, PackageNames) ?? First(board, CpuNamesOnBoard);

    /// Only the cores. Null if the processor has a single temperature.
    public static Reading? Cores(IReadOnlyList<Reading> cpu) => First(cpu, CoreNames);

    /// One text per memory module, in tenths of a degree. "-" stands for a module without a sensor, which DDR4 often lacks.
    public static string[] Memory(IEnumerable<IReadOnlyList<Reading>> modules) => modules.Select(readings => {
        // The others are limits and the resolution.
        var reading = readings.FirstOrDefault(reading => reading.Name.StartsWith("DIMM #", StringComparison.Ordinal) && IsPlausible(reading));
        return reading == null ? "-" : Math.Round(reading.Celsius * 10).ToString(CultureInfo.InvariantCulture);
    }).ToArray();

    /// One text per fan: identifier, name and revolutions per minute, separated by tabs, with a dash instead of a missing speed.
    /// A connector without a fan reports 0, like a fan that stands still. So only those count that have turned before.
    public static string[] Fans(IEnumerable<FanReading> fans, ISet<string> turned) => fans.Select(fan => {
        var speed = fan.Speed is >= 0 and < 30_000 ? fan.Speed : null;
        if (speed > 0) turned.Add(fan.Id);
        var text = speed is double value ? Math.Round(value).ToString(CultureInfo.InvariantCulture) : "-";
        return (fan.Id, Text: $"{fan.Id}\t{fan.Name}\t{text}");
    }).Where(fan => turned.Contains(fan.Id)).Select(fan => fan.Text).ToArray();

    static Reading? First(IReadOnlyList<Reading> readings, string[] names) =>
        names.Select(name => readings.FirstOrDefault(reading => reading.Name == name && IsPlausible(reading))).FirstOrDefault(reading => reading != null);

    /// Inputs without a sensor report values such as -55, 0 or 127.
    static bool IsPlausible(Reading reading) => reading.Celsius is > 5 and < 120;
}

#if !TESTS
namespace System.Runtime.CompilerServices {
    /// Records need it, and the .NET Framework lacks it.
    static class IsExternalInit { }
}
#endif
