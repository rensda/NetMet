using System;

static class Tests {
    static readonly Reading[] None = [];

    static void Main() {
        // Intel: the package, not a core or the distance to the limit.
        Expect(new("CPU Package", 61), Choice.Cpu([new("Core Max", 60), new("CPU Core #1 Distance to TjMax", 40), new("CPU Package", 61)], None));
        // AMD Ryzen.
        Expect(new("Core (Tctl/Tdie)", 48.8), Choice.Cpu([new("CCD1 (Tdie)", 44), new("Core (Tctl/Tdie)", 48.8)], [new("CPU", 40)]));
        // Without the processor's own sensor, the mainboard has to do.
        Expect(new("CPU", 40), Choice.Cpu(None, [new("System", 33), new("CPU", 40)]));
        Expect(new("CPU", 40), Choice.Cpu([new("CPU Package", 0)], [new("CPU", 40)]));
        Expect(null, Choice.Cpu(None, None));

        Expect(new("Motherboard", 34), Choice.Board([new("System", 30), new("CPU", 40), new("Motherboard", 34)]));
        Expect(new("System", 30), Choice.Board([new("Motherboard", 127), new("System", 30)]));
        // Only numbers: a guess, marked as one. Inputs without a sensor do not count.
        Expect(new("Temperature #2", 35, IsCertain: false), Choice.Board([new("CPU Core", 50), new("Temperature #1", -55), new("Temperature #2", 35)]));
        Expect(null, Choice.Board([new("Chipset", 55)]));
        Console.WriteLine("All checks passed.");
    }

    static void Expect(Reading? expected, Reading? actual) {
        if (expected != actual) throw new Exception($"Expected {expected}, got {actual}");
    }
}
