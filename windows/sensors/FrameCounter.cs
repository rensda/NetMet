using System.Collections.Generic;
using System.Linq;

/// Where an event about a new frame comes from.
enum FrameSource {
    /// Direct3D itself, in the process that draws.
    Direct3D,
    /// The graphics kernel, which every process has to pass. For those that draw with Vulkan or OpenGL, nothing else speaks.
    Kernel,
}

/// Counts the frames of every process. Times are in units of 100 nanoseconds.
sealed class FrameCounter {
    public const long Second = 10_000_000;
    /// Events arrive in bundles, about one per second, so the newest one may be a little old.
    const long MaximumAge = 5 * Second / 2;
    /// A shorter time says nothing, for example about a window that only draws when something changes.
    const long MinimumSpan = Second / 2;
    // Any program can send such events. These limits keep it from filling the memory.
    const int MaximumStreams = 512;
    const int MaximumFrames = 10_000;

    /// Each window of a process has its own stream, or a second one would double the rate.
    readonly Dictionary<(int Process, FrameSource Source, ulong Window), Queue<long>> streams = [];

    public void Add(int process, FrameSource source, ulong window, long time) {
        lock (streams) {
            if (!streams.TryGetValue((process, source, window), out var frames)) {
                if (streams.Count >= MaximumStreams) return;
                streams[(process, source, window)] = frames = new();
            }
            frames.Enqueue(time);
            while (frames.Count > MaximumFrames || frames.Peek() < time - Second) frames.Dequeue();
        }
    }

    /// One text per process: its number and its frames per second in tenths.
    public string[] Rates(long now) {
        lock (streams) {
            foreach (var old in streams.Where(stream => stream.Value.Last() < now - MaximumAge).Select(stream => stream.Key).ToList()) streams.Remove(old);
            return streams.GroupBy(stream => stream.Key.Process).OrderBy(process => process.Key).Select(process => {
                // The kernel reports the frames of Direct3D as well.
                var source = process.Min(stream => stream.Key.Source);
                return (process.Key, Rate: process.Where(stream => stream.Key.Source == source).Max(stream => Rate(stream.Value)));
            }).Where(process => process.Rate > 0).Select(process => $"{process.Key}\t{process.Rate}").ToArray();
        }
    }

    static long Rate(Queue<long> frames) {
        var span = frames.Last() - frames.Peek();
        return span < MinimumSpan ? 0 : ((frames.Count - 1) * 10 * Second + span / 2) / span;
    }
}
