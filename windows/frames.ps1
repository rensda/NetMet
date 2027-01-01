# A window that draws about 50 frames per second with Direct3D 11, for the test of the frame rate. It needs no graphics card.
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Windows.Forms.Primitives, System.Drawing.Primitives, System.ComponentModel.Primitives, System.Threading, System.Threading.Thread, System.Runtime.InteropServices, System.Runtime.Extensions @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

namespace Test {
    public static class Drawing {
        static volatile bool stop;
        static Thread thread;
        static Form form;
        public static volatile int Frames;
        public static volatile string Error;

        public static IntPtr Start() {
            stop = false;
            var ready = new ManualResetEvent(false);
            thread = new Thread(() => {
                try {
                    form = new Form { Text = "Frames", Width = 400, Height = 300, TopMost = true, StartPosition = FormStartPosition.CenterScreen };
                    form.Show();
                    form.Activate();
                    Draw(form.Handle, ready);
                    form.Dispose();
                } catch (Exception error) { Error = error.ToString(); ready.Set(); }
            });
            thread.IsBackground = true;
            thread.SetApartmentState(ApartmentState.STA);
            thread.Start();
            ready.WaitOne(20000);
            return form.Handle;
        }

        public static void Stop() { stop = true; thread.Join(10000); }

        [StructLayout(LayoutKind.Sequential)]
        struct SwapChain {
            public int Width, Height, RateNumerator, RateDenominator, Format, Order, Scaling, SampleCount, SampleQuality, Usage, Buffers;
            public IntPtr Window;
            public int Windowed, Effect, Flags;
        }

        [DllImport("d3d11.dll")]
        static extern int D3D11CreateDeviceAndSwapChain(IntPtr adapter, int driver, IntPtr software, int flags, IntPtr levels, int levelCount, int sdk,
            ref SwapChain description, out IntPtr chain, out IntPtr device, out int level, out IntPtr context);

        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        delegate int Present(IntPtr chain, int interval, int flags);

        static void Draw(IntPtr window, ManualResetEvent ready) {
            const int warp = 5, bgra = 87, renderTarget = 0x20, flipDiscard = 4;
            var description = new SwapChain { Format = bgra, SampleCount = 1, Usage = renderTarget, Buffers = 2, Window = window, Windowed = 1, Effect = flipDiscard };
            Marshal.ThrowExceptionForHR(D3D11CreateDeviceAndSwapChain(IntPtr.Zero, warp, IntPtr.Zero, 0, IntPtr.Zero, 0, 7, ref description,
                out var chain, out var device, out _, out var context));
            // IDXGISwapChain::Present is the ninth method.
            var present = Marshal.GetDelegateForFunctionPointer<Present>(Marshal.ReadIntPtr(Marshal.ReadIntPtr(chain), 8 * IntPtr.Size));
            ready.Set();
            var clock = Stopwatch.StartNew();
            for (var frame = 1; !stop; frame++) {
                Marshal.ThrowExceptionForHR(present(chain, 0, 0));
                Frames = frame;
                Application.DoEvents();
                // By the clock, because a sleep takes longer than asked for.
                while (clock.ElapsedMilliseconds < frame * 20L) Thread.Sleep(1);
            }
            foreach (var thing in new[] { chain, context, device }) Marshal.Release(thing);
        }
    }
}
'@
