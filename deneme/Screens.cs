using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

/// <summary>Çok ekranlı masaüstü denemesinin Win32 yardımcıları: sanal ekran aygıtı, yerleşim, dönüş, ölçek. Yalnız silinen deneme makinesinde.</summary>
public static class Screens
{
    public sealed class Mon { public string Device = ""; public bool Primary; public int X, Y, W, H, WorkBottom; public double Scale; public override string ToString() => $"{Device.Replace(@"\\.\", "")} {W}x{H} @{X},{Y} %{Scale * 100:0}{(Primary ? " ana" : "")}"; }

    [StructLayout(LayoutKind.Sequential)] private struct Rect { public int L, T, R, B; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct MonInfo { public int Size; public Rect Bounds, Work; public int Flags; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Device; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct DevMode
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        public short SpecVersion, DriverVersion, Size, DriverExtra;
        public int Fields, X, Y, Orientation, FixedOutput;
        public short Color, Duplex, YResolution, TTOption, Collate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string FormName;
        public short LogPixels;
        public int BitsPerPel, W, H, DisplayFlags, Frequency, I1, I2, I3, I4, I5, I6, I7, I8;
    }
    [StructLayout(LayoutKind.Sequential)] private struct DevInfo { public int Size; public Guid Class; public uint Inst; public IntPtr Reserved; }
    private delegate bool MonProc(IntPtr h, IntPtr dc, ref Rect r, IntPtr p);

    [DllImport("user32.dll")] private static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, MonProc p, IntPtr d);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool GetMonitorInfoW(IntPtr h, ref MonInfo i);
    [DllImport("shcore.dll")] private static extern int GetDpiForMonitor(IntPtr h, int type, out uint x, out uint y);
    [DllImport("user32.dll")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool EnumDisplaySettingsW(string d, int n, ref DevMode m);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int ChangeDisplaySettingsExW(string d, ref DevMode m, IntPtr h, int f, IntPtr p);
    [DllImport("user32.dll")] private static extern int SetDisplayConfig(int n, IntPtr p, int m, IntPtr i, uint f);
    [DllImport("user32.dll")] private static extern int GetDisplayConfigBufferSizes(uint f, out int n, out int m);
    [DllImport("user32.dll")] private static extern int QueryDisplayConfig(uint f, ref int n, byte[] p, ref int m, byte[] i, IntPtr t);
    [DllImport("user32.dll")] private static extern int DisplayConfigGetDeviceInfo(byte[] p);
    [DllImport("user32.dll")] private static extern int DisplayConfigSetDeviceInfo(byte[] p);
    [DllImport("setupapi.dll", SetLastError = true)] private static extern IntPtr SetupDiCreateDeviceInfoList(ref Guid c, IntPtr h);
    [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)] private static extern bool SetupDiCreateDeviceInfoW(IntPtr s, string name, ref Guid c, string desc, IntPtr h, int flags, ref DevInfo d);
    [DllImport("setupapi.dll", SetLastError = true)] private static extern bool SetupDiSetDeviceRegistryPropertyW(IntPtr s, ref DevInfo d, int prop, byte[] b, int n);
    [DllImport("setupapi.dll", SetLastError = true)] private static extern bool SetupDiCallClassInstaller(int f, IntPtr s, ref DevInfo d);
    [DllImport("newdev.dll", SetLastError = true, CharSet = CharSet.Unicode)] private static extern bool UpdateDriverForPlugAndPlayDevicesW(IntPtr h, string id, string inf, int flags, out bool reboot);

    /// <summary>Koordinatlar ekranların gerçek pikselleri olsun (farklı ölçekli ekranlarda Windows araya girmesin).</summary>
    public static void RealPixels() { if (SetThreadDpiAwarenessContext((IntPtr)(-4)) == IntPtr.Zero) throw new Win32Exception(); }

    public static Mon[] All()
    {
        var list = new List<Mon>();
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (IntPtr h, IntPtr dc, ref Rect r, IntPtr p) =>
        {
            var i = new MonInfo { Size = Marshal.SizeOf<MonInfo>() };
            if (!GetMonitorInfoW(h, ref i)) return true;
            GetDpiForMonitor(h, 0, out var dpi, out _);
            list.Add(new Mon { Device = i.Device, Primary = (i.Flags & 1) != 0, X = i.Bounds.L, Y = i.Bounds.T, W = i.Bounds.R - i.Bounds.L, H = i.Bounds.B - i.Bounds.T, WorkBottom = i.Work.B, Scale = dpi / 96.0 });
            return true;
        }, IntPtr.Zero);
        list.Sort((a, b) => b.Primary.CompareTo(a.Primary));
        return list.ToArray();
    }

    /// <summary>devcon install karşılığı: köke bağlı aygıt oluşturur ve sürücüsünü kurar.</summary>
    public static void InstallRootDevice(string inf, string hardwareId)
    {
        var display = new Guid("4d36e968-e325-11ce-bfc1-08002be10318");
        var set = SetupDiCreateDeviceInfoList(ref display, IntPtr.Zero);
        if (set == (IntPtr)(-1)) throw new Win32Exception();
        var d = new DevInfo { Size = Marshal.SizeOf<DevInfo>() };
        if (!SetupDiCreateDeviceInfoW(set, "Display", ref display, null, IntPtr.Zero, 1, ref d)) throw new Win32Exception();
        var id = Encoding.Unicode.GetBytes(hardwareId + "\0\0");
        if (!SetupDiSetDeviceRegistryPropertyW(set, ref d, 1, id, id.Length)) throw new Win32Exception();
        if (!SetupDiCallClassInstaller(0x19, set, ref d)) throw new Win32Exception();
        if (!UpdateDriverForPlugAndPlayDevicesW(IntPtr.Zero, hardwareId, inf, 1, out _)) throw new Win32Exception();
    }

    /// <summary>Win+P → Genişlet.</summary>
    public static int Extend() => SetDisplayConfig(0, IntPtr.Zero, 0, IntPtr.Zero, 0x80 | 0x4);

    /// <summary>Ekranı yerleştirir. <paramref name="turn"/> 1 = dikey (genişlik ve yükseklik dönmüş hâliyle verilir).</summary>
    public static int Place(string device, int x, int y, int w, int h, int turn)
    {
        var m = new DevMode { Size = (short)Marshal.SizeOf<DevMode>() };
        if (!EnumDisplaySettingsW(device, -1, ref m)) return -100;
        (m.X, m.Y, m.W, m.H, m.Orientation) = (x, y, w, h, turn);
        m.Fields = 0x20 | 0x80 | 0x80000 | 0x100000;
        return ChangeDisplaySettingsExW(device, ref m, IntPtr.Zero, 1, IntPtr.Zero);
    }

    private static readonly int[] Steps = { 100, 125, 150, 175, 200, 225, 250, 300, 350, 400, 450, 500 };

    /// <summary>Ayarlar → Ekran → Ölçek'in yaptığı iş; ekrana göre, oturum kapatmadan.</summary>
    public static string SetScale(string device, int percent)
    {
        if (GetDisplayConfigBufferSizes(2, out var n, out var k) != 0) return "tampon yok";
        var paths = new byte[n * 72]; var modes = new byte[k * 64];
        if (QueryDisplayConfig(2, ref n, paths, ref k, modes, IntPtr.Zero) != 0) return "ekran yolu okunamadı";
        for (var i = 0; i < n; i++)
        {
            byte[] Packet(int type, int size) { var b = new byte[size]; BitConverter.GetBytes(type).CopyTo(b, 0); BitConverter.GetBytes(size).CopyTo(b, 4); Array.Copy(paths, i * 72, b, 8, 12); return b; }
            var name = Packet(1, 84);
            if (DisplayConfigGetDeviceInfo(name) != 0 || Encoding.Unicode.GetString(name, 20, 64).TrimEnd('\0') != device) continue;
            var get = Packet(-3, 32);
            if (DisplayConfigGetDeviceInfo(get) is var e and not 0) return $"ölçek okunamadı ({e})";
            var set = Packet(-4, 24);
            BitConverter.GetBytes(Array.IndexOf(Steps, percent) + BitConverter.ToInt32(get, 20)).CopyTo(set, 20);
            return DisplayConfigSetDeviceInfo(set) is var s and not 0 ? $"ölçek değişmedi ({s})" : "tamam";
        }
        return "ekran bulunamadı";
    }
}
