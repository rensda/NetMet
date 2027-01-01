using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

/// A temperature sensor. If `IsCertain` is false, its name does not say what it measures.
sealed record Reading(string Name, double Celsius, bool IsCertain = true);

/// A fan or a pump. `Id` stays the same after a restart. Without a speed it reports nothing.
sealed record FanReading(string Id, string Name, double? Speed);

/// Picks the right sensor. The names are those of LibreHardwareMonitor, which knows many mainboards but not all.
static class Choice {
    // From the best to the worst. Intel, AMD Ryzen, older AMD.
    static readonly string[] CpuNames =
        ["CPU Package", "Core (Tctl/Tdie)", "Core (Tdie)", "Core (Tctl)", "CCDs Max (Tdie)", "Core Max", "CPU Cores", "Core #1"];
    // The mainboard measures the CPU too, less exactly.
    static readonly string[] CpuNamesOnBoard = ["CPU Package", "CPU (PECI)", "CPU Core", "CPU"];
    static readonly string[] BoardNames = ["Motherboard", "Mainboard", "System", "System #1"];

    public static Reading? Cpu(IReadOnlyList<Reading> cpu, IReadOnlyList<Reading> board) =>
        First(cpu, CpuNames) ?? First(board, CpuNamesOnBoard);

    public static Reading? Board(IReadOnlyList<Reading> board) {
        if (First(board, BoardNames) is Reading reading) return reading;
        // On an unknown mainboard the sensors only have numbers. The first one that makes sense is a guess, so NetMet shows its name.
        var numbered = board.FirstOrDefault(reading => reading.Name.StartsWith("Temperature #", StringComparison.Ordinal) && IsPlausible(reading));
        return numbered == null ? null : numbered with { IsCertain = false };
    }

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
