using System;
using System.Threading;

interface ISource : IDisposable {
    void Measure();
    /// The hardware has to be opened again to be read completely.
    bool IsOutdated { get; }
}

/// Keeps measuring in spite of errors, because a sensor may fail for a moment, for example when the PC wakes up.
sealed class Endurance(Func<ISource> open, Func<TimeSpan, bool> isStopped, Func<TimeSpan> clock, Action<Exception> log, TimeSpan? interval = null) {
    public const int Attempts = 3;
    public static readonly TimeSpan Interval = TimeSpan.FromSeconds(2);
    /// Opening the hardware is hard work, so not every two seconds.
    public static readonly TimeSpan Pause = TimeSpan.FromMinutes(1);
    /// An error that stays must not flood the event log.
    public static readonly TimeSpan Silence = TimeSpan.FromHours(1);

    TimeSpan? logged;

    /// Returns when the service stops.
    public void Run() {
        do {
            // Each time on a new thread: the library may leave a mutex locked after an error, and Windows only releases it
            // with the thread. Other programs use it too.
            var thread = new Thread(MeasureUntilItKeepsFailing) { IsBackground = true };
            thread.Start();
            thread.Join();
        } while (!isStopped(Pause));
    }

    void MeasureUntilItKeepsFailing() {
        ISource? source = null;
        var failures = 0;
        try {
            do {
                try {
                    if (source is { IsOutdated: true } outdated) {
                        source = null;
                        outdated.Dispose();
                    }
                    source ??= open();
                    source.Measure();
                    failures = 0;
                } catch (Exception error) {
                    Log(error);
                    if (++failures == Attempts) return;
                }
            } while (!isStopped(interval ?? Interval));
        } finally {
            try {
                source?.Dispose();
            } catch (Exception error) {
                Log(error);
            }
        }
    }

    void Log(Exception error) {
        var now = clock();
        if (now - logged < Silence) return;
        try {
            log(error);
            logged = now;
        } catch (Exception) {
            // A full event log is no reason to stop measuring. The next error tries again.
        }
    }
}
