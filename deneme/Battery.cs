using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

/// <summary>Masaüstü denemesinin sanal pili (Microsoft simbatt örneği): prizde/pilde durumu ayarlar, Windows'un gördüğünü okur.</summary>
public static class Battery
{
    [StructLayout(LayoutKind.Sequential)] private struct Status { public uint Power, Capacity, Voltage; public int Rate; }
    [StructLayout(LayoutKind.Sequential)] private struct PowerStatus { public byte Ac, Flag, Percent, Saver; public int Left, Full; }

    private static Guid s_interface = new("DAD1F940-CDD0-461F-B23F-C2C663D6E9EB");
    [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)] private static extern int CM_Get_Device_Interface_List_SizeW(out int n, ref Guid id, string device, int flags);
    [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)] private static extern int CM_Get_Device_Interface_ListW(ref Guid id, string device, char[] list, int n, int flags);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] private static extern IntPtr CreateFileW(string path, uint access, int share, IntPtr sec, int mode, int flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool DeviceIoControl(IntPtr h, uint code, ref Status input, int size, IntPtr output, int outSize, out int done, IntPtr overlapped);
    [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] private static extern bool GetSystemPowerStatus(out PowerStatus s);

    /// <param name="plugged">Prizde mi.</param>
    /// <param name="percent">Doluluk (sürücünün tam kapasitesi 100).</param>
    public static void Set(bool plugged, int percent)
    {
        if (CM_Get_Device_Interface_List_SizeW(out var n, ref s_interface, null, 0) != 0 || n < 2) throw new InvalidOperationException("Sanal pil bulunamadı.");
        var list = new char[n];
        CM_Get_Device_Interface_ListW(ref s_interface, null, list, n, 0);
        var h = CreateFileW(new string(list, 0, Array.IndexOf(list, '\0')), 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
        if (h == (IntPtr)(-1)) throw new Win32Exception();
        try
        {
            var s = new Status { Power = plugged ? 1u : 2u, Capacity = (uint)percent, Voltage = 12000, Rate = plugged ? 0 : -10 };
            // CTL_CODE(FILE_DEVICE_BATTERY = 0x29, 0x800, METHOD_BUFFERED, FILE_WRITE_DATA = 2)
            if (!DeviceIoControl(h, 0x29u << 16 | 2u << 14 | 0x800u << 2, ref s, Marshal.SizeOf<Status>(), IntPtr.Zero, 0, out _, IntPtr.Zero)) throw new Win32Exception();
        }
        finally { CloseHandle(h); }
    }

    public static bool Present() => GetSystemPowerStatus(out var s) && s.Flag != 128 && s.Flag != 255;
    public static string State() => GetSystemPowerStatus(out var s) ? $"{(s.Ac == 1 ? "prizde" : s.Ac == 0 ? "pilde" : "bilinmiyor")}, %{s.Percent}, bayrak {s.Flag}" : "okunamadı";
}
