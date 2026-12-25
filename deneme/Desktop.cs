using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Security;
using System.Text;
using System.Text.Json.Nodes;
using Microsoft.Win32;

/// <summary>Yükseltme denemesinin (upgrade-test.ps1) Win32 yardımcıları: pencere bulma, düğmeye basma, süreç dondurma.</summary>
public static class Desktop
{
    public sealed class Win { public IntPtr Handle; public uint Pid; public string Class = "", Text = ""; public bool Enabled; }
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
    private delegate bool EnumProc(IntPtr h, IntPtr l);

    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc p, IntPtr l);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr h, EnumProc p, IntPtr l);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] private static extern bool IsWindowEnabled(IntPtr h);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassNameW(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr SendMessageTimeoutW(IntPtr h, uint m, IntPtr w, StringBuilder l, uint f, uint t, out IntPtr r);
    [DllImport("user32.dll")] private static extern bool PostMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Rect r);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int w, int c, uint f);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("ntdll.dll")] private static extern int NtSuspendProcess(IntPtr h);
    [DllImport("ntdll.dll")] private static extern int NtResumeProcess(IntPtr h);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct DevMode
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        public short SpecVersion, DriverVersion, Size, DriverExtra;
        public int Fields, PositionX, PositionY, Orientation, FixedOutput;
        public short Color, Duplex, YResolution, TTOption, Collate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string FormName;
        public short LogPixels;
        public int BitsPerPel, PelsWidth, PelsHeight, DisplayFlags, DisplayFrequency, I1, I2, I3, I4, I5, I6, I7, I8;
    }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool EnumDisplaySettingsW(string d, int n, ref DevMode m);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int ChangeDisplaySettingsW(ref DevMode m, int f);

    public static int SetResolution(int w, int h)
    {
        var m = new DevMode { Size = (short)Marshal.SizeOf<DevMode>() };
        if (!EnumDisplaySettingsW(null, -1, ref m)) return -100;
        m.PelsWidth = w; m.PelsHeight = h; m.Fields = 0x80000 | 0x100000;
        return ChangeDisplaySettingsW(ref m, 0);
    }

    private static Win Read(IntPtr h)
    {
        var c = new StringBuilder(256);
        GetClassNameW(h, c, c.Capacity);
        var t = new StringBuilder(4096);
        SendMessageTimeoutW(h, 0x000D, (IntPtr)t.Capacity, t, 2, 500, out _);   // WM_GETTEXT, SMTO_ABORTIFHUNG
        GetWindowThreadProcessId(h, out var pid);
        return new Win { Handle = h, Pid = pid, Class = c.ToString(), Text = t.ToString().Replace("&", ""), Enabled = IsWindowEnabled(h) };
    }

    public static List<Win> TopLevel()
    {
        var list = new List<Win>();
        EnumWindows((h, _) => { if (IsWindowVisible(h)) list.Add(Read(h)); return true; }, IntPtr.Zero);
        return list;
    }

    public static List<Win> Children(IntPtr parent)
    {
        var list = new List<Win>();
        EnumChildWindows(parent, (h, _) => { if (IsWindowVisible(h)) list.Add(Read(h)); return true; }, IntPtr.Zero);
        return list;
    }

    public static void Click(IntPtr top, IntPtr button) { Front(top); PostMessageW(button, 0x00F5, IntPtr.Zero, IntPtr.Zero); }  // BM_CLICK

    public static void Front(IntPtr h)
    {
        SetWindowPos(h, (IntPtr)(-1), 0, 0, 0, 0, 0x0043);   // kısa süre en üstte: görüntüde başka pencere kalmasın
        SetWindowPos(h, (IntPtr)(-2), 0, 0, 0, 0, 0x0043);
        SetForegroundWindow(h);
    }

    public static int Suspend(IntPtr process) => NtSuspendProcess(process);
    public static int Resume(IntPtr process) => NtResumeProcess(process);
}

/// <summary>HKLM'de adı veya metin değeri aranan sözcüğü içeren kayıtlar. Yalnız okur (reg.exe query aynı işi ~9 dakikada yapıyordu).</summary>
public static class RegistryScan
{
    public static List<string> Find(string root, string word)
    {
        var found = new List<string>();
        using var key = Registry.LocalMachine.OpenSubKey(root, false);
        if (key != null) Walk(key, "HKEY_LOCAL_MACHINE\\" + root, word, found);
        return found;
    }

    private static bool Has(string s, string word) => s != null && s.Contains(word, StringComparison.OrdinalIgnoreCase);
    private static bool Denied(Exception e) => e is SecurityException or IOException or UnauthorizedAccessException;

    private static void Walk(RegistryKey key, string path, string word, List<string> found)
    {
        foreach (var name in key.GetValueNames())
        {
            object value = null;
            try { value = key.GetValue(name, null, RegistryValueOptions.DoNotExpandEnvironmentNames); } catch (Exception e) when (Denied(e)) { }
            var text = value is string[] many ? string.Join(" ", many) : value as string;
            if (Has(name, word) || Has(text, word)) found.Add(path + " :: " + name + " = " + text);
        }
        foreach (var name in key.GetSubKeyNames())
        {
            var child = path + "\\" + name;
            if (Has(name, word)) found.Add(child);
            RegistryKey sub = null;
            try { sub = key.OpenSubKey(name, false); } catch (Exception e) when (Denied(e)) { }
            if (sub != null) using (sub) Walk(sub, child, word, found);
        }
    }
}

/// <summary>İki JSON dosyasını alan alan karşılaştırır (alan sırası ve boşluk fark sayılmaz).</summary>
public static class JsonDiff
{
    public static List<string> Files(string a, string b)
    {
        var diffs = new List<string>();
        Compare("", JsonNode.Parse(File.ReadAllText(a)), JsonNode.Parse(File.ReadAllText(b)), diffs);
        return diffs;
    }

    private static void Compare(string path, JsonNode a, JsonNode b, List<string> diffs)
    {
        if (a is JsonObject x && b is JsonObject y)
        {
            var keys = new SortedSet<string>();
            foreach (var p in x) keys.Add(p.Key);
            foreach (var p in y) keys.Add(p.Key);
            foreach (var k in keys) Compare(path + "/" + k, x[k], y[k], diffs);
        }
        else if (a is JsonArray m && b is JsonArray n && m.Count == n.Count)
            for (var i = 0; i < m.Count; i++) Compare(path + "[" + i + "]", m[i], n[i], diffs);
        else if (!JsonNode.DeepEquals(a, b)) diffs.Add(path + ": " + (a?.ToJsonString() ?? "yok") + " → " + (b?.ToJsonString() ?? "yok"));
    }
}
