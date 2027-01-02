using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;

static class Tests {
    static readonly Reading[] None = [];

    static void Main() {
        // Intel: the package, not a core or the distance to the limit.
        Expect(new("CPU Package", 61), Choice.Package([new("Core Max", 60), new("CPU Core #1 Distance to TjMax", 40), new("CPU Package", 61)], None));
        // AMD Ryzen.
        Expect(new("Core (Tctl/Tdie)", 48.8), Choice.Package([new("CCD1 (Tdie)", 44), new("Core (Tctl/Tdie)", 48.8)], [new("CPU", 40)]));
        // Without the processor's own sensor, the mainboard has to do.
        Expect(new("CPU", 40), Choice.Package(None, [new("System", 33), new("CPU", 40)]));
        Expect(new("CPU", 40), Choice.Package([new("CPU Package", 0)], [new("CPU", 40)]));
        Expect(null, Choice.Package(None, None));

        // The cores by themselves: Intel, and AMD Ryzen with two groups of cores or one.
        Expect(new("Core Average", 52), Choice.Cores([new("Core Max", 60), new("Core Average", 52), new("CPU Package", 61)]));
        Expect(new("CCDs Average (Tdie)", 43), Choice.Cores([new("Core (Tctl/Tdie)", 48.8), new("CCD1 (Tdie)", 44), new("CCDs Average (Tdie)", 43)]));
        Expect(new("CCD1 (Tdie)", 44), Choice.Cores([new("Core (Tctl/Tdie)", 48.8), new("CCD1 (Tdie)", 44)]));
        // A single temperature does not count twice.
        Expect(null, Choice.Cores([new("Core (Tctl/Tdie)", 48.8)]));
        Expect(null, Choice.Cores([new("Core Average", 0), new("CPU Package", 61)]));
        // One text per memory module: a limit is not its temperature, and one without a sensor still counts.
        Reading limit = new("Thermal Sensor High Limit", 55);
        ExpectMemory("", []);
        ExpectMemory("413", [new("DIMM #1", 41.3125), limit]);
        ExpectMemory("380 - - 425", [new("DIMM #0", 38), limit], None, [limit, new("DIMM #2", 0)], [new("DIMM #3", 42.5)]);
        // A fan counts once it has turned. Then it may stand still or report nothing, and keeps its place.
        HashSet<string> turned = [];
        FanReading Fan(string id, double? speed) => new(id, "CPU Fan", speed);
        ExpectFans("/fan/1 1180", turned, Fan("/fan/0", 0), Fan("/fan/1", 1180.4), Fan("/fan/2", null));
        ExpectFans("/fan/0 640, /fan/1 0", turned, Fan("/fan/0", 640), Fan("/fan/1", 0), Fan("/fan/2", 0));
        ExpectFans("/fan/0 -, /fan/1 -", turned, Fan("/fan/0", null), Fan("/fan/1", 65535));
        Frames();
        Errors();
        Console.WriteLine("All checks passed.");
    }

    static void Frames() {
        var counter = new FrameCounter();
        // `count` frames in one second, the last one at `end`.
        void Draw(int process, FrameSource source, ulong window, int count, long end = 0) {
            for (var index = count; index >= 0; index--) counter.Add(process, source, window, end - index * FrameCounter.Second / count);
        }
        void Expect(string expected, long now = 0) {
            var actual = string.Join(", ", counter.Rates(now)).Replace('\t', ' ');
            if (expected != actual) throw new Exception($"Expected {expected}, got {actual}");
        }
        Expect("");
        Draw(1, FrameSource.Direct3D, 7, 144);
        // The kernel reports the same frames again, and perhaps more.
        Draw(1, FrameSource.Kernel, 0, 200);
        // A second window does not add up.
        Draw(1, FrameSource.Direct3D, 8, 30);
        // Vulkan: only the kernel knows.
        Draw(2, FrameSource.Kernel, 0, 60);
        // Two frames right after each other are not a rate.
        counter.Add(3, FrameSource.Direct3D, 7, -FrameCounter.Second / 100);
        counter.Add(3, FrameSource.Direct3D, 7, 0);
        Expect("1 1440, 2 600");
        // The rate is that of the last second, and one that no longer draws goes away.
        Draw(2, FrameSource.Kernel, 0, 90, 2 * FrameCounter.Second);
        Expect("1 1440, 2 900", 2 * FrameCounter.Second);
        Expect("2 900", 3 * FrameCounter.Second);
        Expect("", 5 * FrameCounter.Second);
        // No program can fill the memory with windows or frames.
        for (var window = 0; window < 100_000; window++) Draw(4, FrameSource.Direct3D, (ulong)window, 1);
        for (var index = 0; index < 1_000_000; index++) counter.Add(4, FrameSource.Direct3D, 0, 0);
        Expect("4 10");
    }

    static void Expect(Reading? expected, Reading? actual) {
        if (expected != actual) throw new Exception($"Expected {expected}, got {actual}");
    }

    static void ExpectMemory(string expected, params Reading[][] modules) {
        var actual = string.Join(" ", Choice.Memory(modules));
        if (expected != actual) throw new Exception($"Expected {expected}, got {actual}");
    }

    static void ExpectFans(string expected, HashSet<string> turned, params FanReading[] fans) {
        var actual = string.Join(", ", Choice.Fans(fans, turned).Select(text => text.Split('\t')).Select(parts => $"{parts[0]} {parts[2]}"));
        if (expected != actual) throw new Exception($"Expected {expected}, got {actual}");
    }

    /// "f" fails, "." measures, "o" cannot even be opened, "n" measures, but needs the hardware to be opened again. After the last one, the service stops.
    static (int Opened, int Closed, int Measured, int Logged, int Pauses, int Threads) Play(string script, bool logFails = false, bool closeFails = false) {
        int step = 0, opened = 0, closed = 0, measured = 0, logged = 0, pauses = 0;
        var threads = new HashSet<Thread>();
        var now = TimeSpan.Zero;
        ISource Open() {
            threads.Add(Thread.CurrentThread);
            if (script[step] == 'o') throw new Exception("open");
            opened++;
            return new Fake(() => {
                if (script[step] is not ('.' or 'n')) throw new Exception("measure");
                measured++;
            }, () => step > 0 && script[step - 1] == 'n', () => {
                closed++;
                if (closeFails) throw new Exception("close");
            });
        }
        bool IsStopped(TimeSpan time) {
            // The pause does not take a step of its own.
            if (time == Endurance.Pause) pauses++;
            else step++;
            now += time;
            return step >= script.Length;
        }
        new Endurance(Open, IsStopped, () => now, _ => {
            logged++;
            if (logFails) throw new Exception("log");
        }).Run();
        return (opened, closed, measured, logged, pauses, threads.Count);
    }

    static void Errors() {
        // Every run asks once more after closing whether to stop, which counts as a pause here.
        Expect((1, 1, 3, 0, 1, 1), Play("..."));
        // Fewer failures than the limit keep the hardware open.
        Expect((1, 1, 3, 1, 1, 1), Play(".ff.ff."));
        // The third in a row closes it, and a new thread opens it again.
        var (openings, closings, _, entries, breaks, workers) = Play("ffffffffffff");
        if (openings < 3 || closings != openings || workers != openings || breaks < openings || entries != 1) throw new Exception($"Got {(openings, closings, entries, breaks, workers)}");
        // A driver that turns up later opens it again right away, which is not an error.
        Expect((2, 2, 4, 0, 1, 1), Play(".n.."));
        Expect((2, 2, 2, 1, 1, 1), Play("n..", closeFails: true));
        // Hardware that cannot be opened is tried again too, without anything to close.
        Expect((1, 1, 1, 1, 1, 1), Play("oo."));
        // One entry per hour, however long it goes on: each round takes 2 × 2 s and 1 min.
        var hours = Play(new string('f', 2 * 170));
        if (hours.Logged is not (3 or 4)) throw new Exception($"{hours.Logged} entries in about three hours");
        // Neither a full event log nor an error while closing ends it.
        if (Play("ffffffff.", logFails: true).Measured != 1) throw new Exception("A full event log stopped the measurement");
        Expect((1, 1, 1, 1, 1, 1), Play(".", closeFails: true));
    }

    sealed class Fake(Action measure, Func<bool> isOutdated, Action close) : ISource {
        public void Measure() => measure();
        public bool IsOutdated => isOutdated();
        public void Dispose() => close();
    }

    static void Expect<T>(T expected, T actual) where T : struct {
        if (!expected.Equals(actual)) throw new Exception($"Expected {expected}, got {actual}");
    }
}
