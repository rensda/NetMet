using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Threading;

/// Listens to what Windows itself reports about new frames (Event Tracing for Windows). Nothing gets into the programs that draw.
sealed class FrameTrace : IDisposable {
    const string Name = "NetMetFrameRate";

    static readonly Guid Dxgi = new("CA11C036-0102-4A2D-A6AD-F03CFED5D3C9");
    static readonly Guid Direct3D9 = new("783ACA0A-790E-4D7F-8451-AA850511C6B9");
    static readonly Guid Kernel = new("802EC45A-1E99-4B83-9920-87C98277BA9D");
    const ushort DxgiPresent = 42, DxgiPresentOverlay = 55, Direct3D9Present = 1, KernelPresent = 184;
    /// The program only asks whether it could draw.
    const int PresentTest = 1;

    readonly FrameCounter counter;
    /// Windows calls it as long as the trace runs, so it must not be collected.
    readonly EventCallback callback;
    readonly ulong session;
    readonly ulong consumer;
    readonly Thread thread;

    /// Another program can end the session at any time.
    public bool IsRunning => thread.IsAlive;

    public FrameTrace(FrameCounter counter) {
        this.counter = counter;
        callback = Receive;
        var error = Start(out session);
        if (error == ErrorAlreadyExists) {
            // Left behind by a service that crashed.
            Stop();
            error = Start(out session);
        }
        Check(error);
        try {
            Enable(Dxgi, 2, DxgiPresent, DxgiPresentOverlay);
            Enable(Direct3D9, 2, Direct3D9Present);
            Enable(Kernel, 0x8000000, KernelPresent);
            var log = new LogFile { LoggerName = Name, Mode = RealTime | EventRecords, Callback = Marshal.GetFunctionPointerForDelegate(callback) };
            consumer = OpenTrace(ref log);
            if (consumer == InvalidTrace) throw new Win32Exception();
        } catch {
            Stop();
            throw;
        }
        thread = new Thread(() => ProcessTrace([consumer], 1, IntPtr.Zero, IntPtr.Zero)) { IsBackground = true };
        thread.Start();
    }

    public void Dispose() {
        // Without its session, ProcessTrace returns.
        Stop();
        CloseTrace(consumer);
        thread.Join(TimeSpan.FromSeconds(5));
    }

    /// An error in here would end the service, so it only reads what is certainly there.
    void Receive(IntPtr record) {
        var provider = Marshal.PtrToStructure<Guid>(record + 24);
        var process = Marshal.ReadInt32(record, 12);
        var time = Marshal.ReadInt64(record, 16);
        if (provider == Kernel) {
            counter.Add(process, FrameSource.Kernel, 0, time);
            return;
        }
        // First the address of what belongs to the window, as long as addresses are in that process, then the flags.
        var address = (Marshal.ReadInt16(record, 4) & Header32Bit) != 0 ? 4 : 8;
        var data = Marshal.ReadIntPtr(record, 96);
        if ((ushort)Marshal.ReadInt16(record, 86) < address + 4) return;
        var window = address == 4 ? (uint)Marshal.ReadInt32(data) : (ulong)Marshal.ReadInt64(data);
        if (provider == Dxgi && (Marshal.ReadInt32(data, address) & PresentTest) != 0) return;
        counter.Add(process, FrameSource.Direct3D, window, time);
    }

    static int Start(out ulong session) {
        using var properties = new Properties();
        return StartTrace(out session, Name, properties.Pointer);
    }

    static void Stop() {
        using var properties = new Properties();
        ControlTrace(0, Name, properties.Pointer, ControlStop);
    }

    /// Only these events, so that Windows does not even write the others.
    void Enable(Guid provider, ulong keyword, params ushort[] events) {
        var filter = Marshal.AllocHGlobal(4 + 2 * events.Length);
        var description = Marshal.AllocHGlobal(16);
        try {
            Marshal.WriteInt16(filter, 1); // FilterIn
            Marshal.WriteInt16(filter, 2, (short)events.Length);
            for (var index = 0; index < events.Length; index++) Marshal.WriteInt16(filter, 4 + 2 * index, (short)events[index]);
            Marshal.WriteInt64(description, filter.ToInt64());
            Marshal.WriteInt32(description, 8, 4 + 2 * events.Length);
            Marshal.WriteInt32(description, 12, FilterByEvent);
            var parameters = new EnableParameters { Version = 2, Filter = description, FilterCount = 1 };
            Check(EnableTraceEx2(session, provider, EnableProvider, LevelInformation, keyword, 0, 0, ref parameters));
        } finally {
            Marshal.FreeHGlobal(description);
            Marshal.FreeHGlobal(filter);
        }
    }

    static void Check(int error) {
        if (error != 0) throw new Win32Exception(error);
    }

    /// EVENT_TRACE_PROPERTIES, with room for the name that Windows writes behind it.
    sealed class Properties : IDisposable {
        const int Size = 120;
        static readonly int Total = Size + 2 * (Name.Length + 1);
        public readonly IntPtr Pointer = Marshal.AllocHGlobal(Total);

        public Properties() {
            Marshal.Copy(new byte[Total], 0, Pointer, Total);
            Marshal.WriteInt32(Pointer, 0, Total);
            Marshal.WriteInt32(Pointer, 40, 2); // The time comes from the system clock.
            Marshal.WriteInt32(Pointer, 44, 0x20000); // WNODE_FLAG_TRACED_GUID
            Marshal.WriteInt32(Pointer, 48, 16); // Each buffer, in KB.
            Marshal.WriteInt32(Pointer, 64, RealTime);
            Marshal.WriteInt32(Pointer, 68, 1); // Seconds until a buffer arrives that is not full.
            Marshal.WriteInt32(Pointer, 116, Size);
        }

        public void Dispose() => Marshal.FreeHGlobal(Pointer);
    }

    const int ErrorAlreadyExists = 183, ControlStop = 1, EnableProvider = 1, RealTime = 0x100, EventRecords = 0x10000000, Header32Bit = 0x20;
    const int FilterByEvent = unchecked((int)0x80000200);
    const byte LevelInformation = 4;
    const ulong InvalidTrace = ulong.MaxValue;

    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    delegate void EventCallback(IntPtr record);

    /// EVENT_TRACE_LOGFILEW of 64-bit Windows.
    [StructLayout(LayoutKind.Explicit, Size = 448, CharSet = CharSet.Unicode)]
    struct LogFile {
        [FieldOffset(8), MarshalAs(UnmanagedType.LPWStr)] public string LoggerName;
        [FieldOffset(28)] public int Mode;
        [FieldOffset(424)] public IntPtr Callback;
    }

    /// ENABLE_TRACE_PARAMETERS
    [StructLayout(LayoutKind.Sequential)]
    struct EnableParameters {
        public int Version;
        public int Property;
        public int Flags;
        public Guid Source;
        public IntPtr Filter;
        public int FilterCount;
    }

    [DllImport("advapi32.dll", EntryPoint = "StartTraceW", CharSet = CharSet.Unicode, ExactSpelling = true)]
    static extern int StartTrace(out ulong session, string name, IntPtr properties);

    [DllImport("advapi32.dll", EntryPoint = "ControlTraceW", CharSet = CharSet.Unicode, ExactSpelling = true)]
    static extern int ControlTrace(ulong session, string name, IntPtr properties, int control);

    [DllImport("advapi32.dll")]
    static extern int EnableTraceEx2(ulong session, in Guid provider, int control, byte level, ulong anyKeyword, ulong allKeywords, int timeout, ref EnableParameters parameters);

    [DllImport("advapi32.dll", EntryPoint = "OpenTraceW", ExactSpelling = true, SetLastError = true)]
    static extern ulong OpenTrace(ref LogFile log);

    [DllImport("advapi32.dll")]
    static extern int ProcessTrace(ulong[] consumers, int count, IntPtr start, IntPtr end);

    [DllImport("advapi32.dll")]
    static extern int CloseTrace(ulong consumer);
}
