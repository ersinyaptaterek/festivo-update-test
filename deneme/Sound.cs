using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

/// <summary>Masaüstü denemesinin ses yardımcıları: hangi program hangi ses aygıtına, ne düzeyde ses veriyor. Yalnız okur; ses kaydetmez.</summary>
public static class Sound
{
    public sealed class Output
    {
        public string Id = "", Name = "";
        public bool Default, Playing;
        public double Peak;
        public override string ToString() => $"{Name}{(Default ? " [varsayılan]" : "")}{(Playing ? $" çalıyor {Peak:0.0000}" : "")}";
    }

    [StructLayout(LayoutKind.Sequential)] private struct Key { public Guid Format; public int Id; }
    [StructLayout(LayoutKind.Sequential)] private struct Value { public ushort Type; public ushort A, B, C; public IntPtr Text, More; }

    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] private class Enumerator { }
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IEnumerator { [PreserveSig] int EnumAudioEndpoints(int flow, int mask, out ICollection list); [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IDevice device); }
    [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface ICollection { [PreserveSig] int GetCount(out int n); [PreserveSig] int Item(int i, out IDevice device); }
    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDevice
    {
        [PreserveSig] int Activate(ref Guid id, int context, IntPtr options, [MarshalAs(UnmanagedType.IUnknown)] out object made);
        [PreserveSig] int OpenPropertyStore(int access, out IStore store);
        [PreserveSig] int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
    }
    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IStore { [PreserveSig] int GetCount(out int n); [PreserveSig] int GetAt(int i, out Key key); [PreserveSig] int GetValue(ref Key key, out Value value); }
    [ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IManager { [PreserveSig] int GetAudioSessionControl(IntPtr a, int b, out IntPtr c); [PreserveSig] int GetSimpleAudioVolume(IntPtr a, int b, out IntPtr c); [PreserveSig] int GetSessionEnumerator(out ISessions list); }
    [ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface ISessions { [PreserveSig] int GetCount(out int n); [PreserveSig] int GetSession(int i, [MarshalAs(UnmanagedType.IUnknown)] out object session); }
    [ComImport, Guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface ISession
    {
        [PreserveSig] int GetState(out int state);
        [PreserveSig] int N1(out IntPtr a); [PreserveSig] int N2(IntPtr a, IntPtr b); [PreserveSig] int N3(out IntPtr a); [PreserveSig] int N4(IntPtr a, IntPtr b);
        [PreserveSig] int N5(out Guid a); [PreserveSig] int N6(IntPtr a, IntPtr b); [PreserveSig] int N7(IntPtr a); [PreserveSig] int N8(IntPtr a);
        [PreserveSig] int N9(out IntPtr a); [PreserveSig] int N10(out IntPtr a);
        [PreserveSig] int GetProcessId(out uint pid);
    }
    [ComImport, Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMeter { [PreserveSig] int GetPeakValue(out float peak); }

    [ComImport, Guid("870AF99C-171D-4F9E-AF0D-E63DF40C2BC9")] private class Policy { }
    [ComImport, Guid("F8679F50-850A-41CF-9C72-430F290290C8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IPolicy
    {
        [PreserveSig] int N1(); [PreserveSig] int N2(); [PreserveSig] int N3(); [PreserveSig] int N4(); [PreserveSig] int N5(); [PreserveSig] int N6(); [PreserveSig] int N7(); [PreserveSig] int N8(); [PreserveSig] int N9(); [PreserveSig] int N10();
        [PreserveSig] int SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string id, int role);
        [PreserveSig] int SetEndpointVisibility([MarshalAs(UnmanagedType.LPWStr)] string id, [MarshalAs(UnmanagedType.Bool)] bool visible);
    }
    /// <summary>Windows ses ayarlarındaki "varsayılan yap" (üç rol).</summary>
    public static void Select(string id) { var p = (IPolicy)new Policy(); for (var role = 0; role < 3; role++) Marshal.ThrowExceptionForHR(p.SetDefaultEndpoint(id, role)); }
    /// <summary>Windows ses ayarlarındaki "devre dışı bırak / etkinleştir".</summary>
    public static void Enable(string id, bool on) => Marshal.ThrowExceptionForHR(((IPolicy)new Policy()).SetEndpointVisibility(id, on));

    /// <summary>Takılı (etkin) çıkış aygıtları ve verilen programın o aygıttaki durumu.</summary>
    public static Output[] Outputs(int pid)
    {
        var all = (IEnumerator)new Enumerator();
        var first = "";
        if (all.GetDefaultAudioEndpoint(0, 1, out var def) == 0) def.GetId(out first);
        Marshal.ThrowExceptionForHR(all.EnumAudioEndpoints(0, 1, out var list));
        list.GetCount(out var n);
        var found = new List<Output>();
        for (var i = 0; i < n; i++)
        {
            if (list.Item(i, out var device) != 0 || device.GetId(out var id) != 0) continue;
            var o = new Output { Id = id, Default = id == first, Name = NameOf(device) };
            Read(device, pid, o);
            found.Add(o);
        }
        return found.ToArray();
    }

    private static string NameOf(IDevice device)
    {
        var key = new Key { Format = new Guid("A45C254E-DF1C-4EFD-8020-67D146A850E0"), Id = 14 };   // PKEY_Device_FriendlyName
        return device.OpenPropertyStore(0, out var store) == 0 && store.GetValue(ref key, out var v) == 0 && v.Type == 31 ? Marshal.PtrToStringUni(v.Text) ?? "" : "";
    }

    private static void Read(IDevice device, int pid, Output o)
    {
        var id = typeof(IManager).GUID;
        if (device.Activate(ref id, 23, IntPtr.Zero, out var made) != 0 || ((IManager)made).GetSessionEnumerator(out var sessions) != 0) return;
        sessions.GetCount(out var n);
        for (var i = 0; i < n; i++)
        {
            if (sessions.GetSession(i, out var s) != 0 || s is not ISession session) continue;
            session.GetProcessId(out var owner);
            session.GetState(out var state);
            if (owner != pid || state != 1) continue;
            o.Playing = true;
            if (s is IMeter meter && meter.GetPeakValue(out var peak) == 0) o.Peak = Math.Max(o.Peak, peak);
        }
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool SystemParametersInfoW(uint a, uint p, string v, uint f);
    public static void Wallpaper(string path) { if (!SystemParametersInfoW(20, 0, path, 3)) throw new InvalidOperationException("Duvar kâğıdı ayarlanamadı."); }
}
