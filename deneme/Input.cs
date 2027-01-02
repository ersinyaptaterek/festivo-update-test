using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Threading;

/// <summary>Masaüstü denemesinin (desktop-test.ps1) gerçek fare ve klavye olayları, pencere durumu ve görüntü karşılaştırması. Yalnız silinen deneme makinesinde.</summary>
public static class Native2
{
    [StructLayout(LayoutKind.Sequential)] private struct MouseInput { public int X, Y; public uint Data, Flags, Time; public IntPtr Extra; }
    [StructLayout(LayoutKind.Sequential)] private struct KeyInput { public ushort Vk, Scan; public uint Flags, Time; public IntPtr Extra; }
    [StructLayout(LayoutKind.Explicit)] private struct Union { [FieldOffset(0)] public MouseInput Mouse; [FieldOffset(0)] public KeyInput Key; }
    [StructLayout(LayoutKind.Sequential)] private struct Input { public uint Type; public Union U; }
    [StructLayout(LayoutKind.Sequential)] public struct Box { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] private struct AppBar { public int Size; public IntPtr Hwnd; public uint Message, Edge; public Box Rect; public IntPtr Param; }

    [DllImport("user32.dll", SetLastError = true)] private static extern uint SendInput(uint n, Input[] i, int size);
    [DllImport("user32.dll")] private static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool PostMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr SendMessageTimeoutW(IntPtr h, uint m, IntPtr w, string l, uint f, uint t, out IntPtr r);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool SystemParametersInfoW(uint a, uint p, IntPtr v, uint f);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int c, uint f);
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr h, int c);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr h, out Box r);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr GetWindowLongPtrW(IntPtr h, int i);
    [DllImport("shell32.dll")] private static extern IntPtr SHAppBarMessage(uint m, ref AppBar d);

    private static void Send(params Input[] i) { if (SendInput((uint)i.Length, i, Marshal.SizeOf<Input>()) != i.Length) throw new InvalidOperationException("SendInput: " + Marshal.GetLastWin32Error()); }
    private static Input Mouse(uint flags) => new() { Type = 0, U = new() { Mouse = new() { Flags = flags } } };
    private static Input Key(int vk, bool up) => new() { Type = 1, U = new() { Key = new() { Vk = (ushort)vk, Flags = up ? 2u : 0 } } };

    /// <summary>İmleci taşır; ardından gerçek bir hareket olayı da gönderilir.</summary>
    public static void Move(int x, int y) { SetCursorPos(x, y); Send(Mouse(1)); }
    /// <summary>Gerçek fare gibi göreli hareket: SetCursorPos ekran kenarına dayanmayı her zaman bildirmez.</summary>
    public static void Nudge(int dx, int dy) => Send(new Input { Type = 0, U = new() { Mouse = new() { X = dx, Y = dy, Flags = 1 } } });
    public static void Button(bool right) { Send(Mouse(right ? 0x8u : 0x2u)); Thread.Sleep(80); Send(Mouse(right ? 0x10u : 0x4u)); }

    public static void Drag(int x0, int y0, int x1, int y1)
    {
        Move(x0, y0); Thread.Sleep(250);
        Send(Mouse(2)); Thread.Sleep(120);
        for (var i = 1; i <= 12; i++) { Move(x0 + (x1 - x0) * i / 12, y0 + (y1 - y0) * i / 12); Thread.Sleep(25); }
        Thread.Sleep(120); Send(Mouse(4));
    }

    public static void Chord(int[] modifiers, int key)
    {
        foreach (var m in modifiers) Send(Key(m, false));
        Send(Key(key, false)); Thread.Sleep(60); Send(Key(key, true));
        for (var i = modifiers.Length - 1; i >= 0; i--) Send(Key(modifiers[i], true));
    }

    public static void Post(IntPtr h, uint m) => PostMessageW(h, m, IntPtr.Zero, IntPtr.Zero);
    /// <summary>Pencereyi boyunu değiştirmeden taşır.</summary>
    public static void Place(IntPtr h, int x, int y) => SetWindowPos(h, IntPtr.Zero, x, y, 0, 0, 0x15);
    public static void Place(IntPtr h, int x, int y, int w, int height) => SetWindowPos(h, IntPtr.Zero, x, y, w, height, 0x14);
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    public static IntPtr Foreground() => GetForegroundWindow();
    [DllImport("shell32.dll")] private static extern int SHQueryUserNotificationState(out int state);
    /// <summary>Windows'un bildirim durumu: 3 oyun (D3D tam ekran), 4 sunum modu, 5 sıradan.</summary>
    public static int NotificationState() => SHQueryUserNotificationState(out var s) == 0 ? s : 0;
    public static void Restore(IntPtr h) => ShowWindow(h, 9);
    public static Box Placement(IntPtr h) { GetWindowRect(h, out var r); return r; }
    /// <summary>Katman tıklamaları arkaya geçiriyor mu (WS_EX_TRANSPARENT).</summary>
    public static bool ClickThrough(IntPtr h) => ((long)GetWindowLongPtrW(h, -20) & 0x20) != 0;
    public static void BroadcastTheme() => SendMessageTimeoutW((IntPtr)0xFFFF, 0x1A, IntPtr.Zero, "ImmersiveColorSet", 2, 2000, out _);
    /// <summary>Windows'un "Animasyon efektleri" ayarı.</summary>
    public static void SetAnimations(bool on) { if (!SystemParametersInfoW(0x1043, 0, on ? (IntPtr)1 : IntPtr.Zero, 3)) throw new InvalidOperationException("SPI"); }
    public static void AutoHide(bool on) { var d = new AppBar { Size = Marshal.SizeOf<AppBar>(), Param = on ? 1 : 2 }; SHAppBarMessage(10, ref d); }

    private static double Sum(Bitmap b, Func<int, int, int, double> f)
    {
        var d = b.LockBits(new Rectangle(0, 0, b.Width, b.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        try
        {
            var p = new byte[d.Stride * b.Height]; Marshal.Copy(d.Scan0, p, 0, p.Length);
            double s = 0;
            for (var i = 0; i < p.Length; i += 4) s += f(p[i + 2], p[i + 1], p[i]);
            return s / (b.Width * b.Height);
        }
        finally { b.UnlockBits(d); }
    }
    public static double Brightness(Bitmap b) => Sum(b, (r, g, bl) => (r + g + bl) / 765.0);
    /// <summary>Ortalama kırmızı, yeşil, mavi (0–255).</summary>
    public static double[] Mean(Bitmap b) => new[] { Sum(b, (r, _, _) => r), Sum(b, (_, g, _) => g), Sum(b, (_, _, bl) => bl) };
    /// <summary>Ateş renginde (kırmızı-turuncu, parlak) piksel oranı.</summary>
    public static double Warmth(Bitmap b) => Sum(b, (r, g, bl) => r > 190 && r > bl + 90 && g > 60 ? 1 : 0);
    /// <summary>Sol üst köşenin renginden ayrılan piksel oranı: düz (boş) alanda 0'a yakındır.</summary>
    public static double Detail(Bitmap b) { var c = b.GetPixel(0, 0); return Sum(b, (r, g, bl) => Math.Abs(r - c.R) + Math.Abs(g - c.G) + Math.Abs(bl - c.B) > 60 ? 1 : 0); }
    /// <summary>Belirgin değişen piksellerin sayısı ve yatay ortalaması.</summary>
    public static double[] Changed(Bitmap a, Bitmap b)
    {
        var x = a.LockBits(new Rectangle(0, 0, a.Width, a.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        var y = b.LockBits(new Rectangle(0, 0, b.Width, b.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        try
        {
            var p = new byte[x.Stride * a.Height]; var q = new byte[p.Length];
            Marshal.Copy(x.Scan0, p, 0, p.Length); Marshal.Copy(y.Scan0, q, 0, q.Length);
            double n = 0, sum = 0;
            for (var i = 0; i < p.Length; i += 4)
                if (Math.Abs(p[i] - q[i]) + Math.Abs(p[i + 1] - q[i + 1]) + Math.Abs(p[i + 2] - q[i + 2]) > 60) { n++; sum += i % x.Stride / 4; }
            return new[] { n, n > 0 ? sum / n : 0 };
        }
        finally { a.UnlockBits(x); b.UnlockBits(y); }
    }
    /// <summary>Belirgin değişen piksel oranı.</summary>
    public static double Different(Bitmap a, Bitmap b)
    {
        var x = a.LockBits(new Rectangle(0, 0, a.Width, a.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        var y = b.LockBits(new Rectangle(0, 0, b.Width, b.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        try
        {
            var p = new byte[x.Stride * a.Height]; var q = new byte[p.Length];
            Marshal.Copy(x.Scan0, p, 0, p.Length); Marshal.Copy(y.Scan0, q, 0, q.Length);
            var n = 0;
            for (var i = 0; i < p.Length; i += 4) if (Math.Abs(p[i] - q[i]) + Math.Abs(p[i + 1] - q[i + 1]) + Math.Abs(p[i + 2] - q[i + 2]) > 60) n++;
            return n / (double)(a.Width * a.Height);
        }
        finally { a.UnlockBits(x); b.UnlockBits(y); }
    }
}
