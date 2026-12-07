# Query the native dialog controls, including an Inno loader's child process.
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public class InstallerControl {
    public IntPtr Handle;
    public string Text;
    public string ClassName;
    public bool Editable;
    public bool CheckBox;
}

public static class InstallerDialog {
    delegate bool EnumProc(IntPtr h, IntPtr tag);
    [DllImport("user32")] static extern bool EnumWindows(EnumProc callback, IntPtr tag);
    [DllImport("user32")] static extern bool EnumChildWindows(IntPtr parent, EnumProc callback, IntPtr tag);
    [DllImport("user32")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32")] static extern bool IsWindowEnabled(IntPtr h);
    [DllImport("user32")] static extern uint GetWindowThreadProcessId(IntPtr h, out int pid);
    [DllImport("user32", CharSet=CharSet.Unicode)] static extern IntPtr GetProp(IntPtr h, string name);
    [DllImport("user32", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int size);
    [DllImport("user32", EntryPoint="GetWindowLongW")] static extern int GetStyle(IntPtr h, int index);
    [DllImport("user32", EntryPoint="SendMessageTimeoutW", CharSet=CharSet.Unicode)]
    static extern IntPtr ReadText(IntPtr h, uint msg, IntPtr length, StringBuilder text, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32", EntryPoint="PostMessageW")] static extern bool Post(IntPtr h, uint msg, IntPtr w, IntPtr l);

    static InstallerControl Describe(IntPtr h) {
        var name = new StringBuilder(128);
        GetClassName(h, name, name.Capacity);
        var text = new StringBuilder(2048);
        IntPtr result;
        ReadText(h, 0x000D, (IntPtr)text.Capacity, text, 2, 300, out result);
        string kind = name.ToString();
        int style = GetStyle(h, -16);
        int buttonStyle = style & 15;
        return new InstallerControl { Handle = h, ClassName = kind, Text = text.ToString(),
            Editable = kind.EndsWith("Edit", StringComparison.OrdinalIgnoreCase) && (style & 0x800) == 0,
            CheckBox = kind.EndsWith("Button", StringComparison.OrdinalIgnoreCase) && (buttonStyle == 2 || buttonStyle == 3) };
    }

    public static InstallerControl[] Read(int[] pids) {
        var controls = new List<InstallerControl>();
        EnumWindows(delegate(IntPtr h, IntPtr tag) {
            int pid;
            GetWindowThreadProcessId(h, out pid);
            if (!IsWindowVisible(h) || Array.IndexOf(pids, pid) < 0) return true;
            controls.Add(Describe(h));
            EnumChildWindows(h, delegate(IntPtr child, IntPtr unused) {
                if (IsWindowVisible(child)) controls.Add(Describe(child));
                return true;
            }, IntPtr.Zero);
            return true;
        }, IntPtr.Zero);
        return controls.ToArray();
    }
    public static bool Click(IntPtr h) { return IsWindowEnabled(h) && Post(h, 0x00F5, IntPtr.Zero, IntPtr.Zero); }
    public static void Uncheck(IntPtr h) { Post(h, 0x00F1, IntPtr.Zero, IntPtr.Zero); }
    public static int ReadyAirloomProcess() {
        int pid = 0;
        EnumWindows(delegate(IntPtr h, IntPtr tag) {
            if (GetProp(h, "Airloom.GracefulExit.v1") == IntPtr.Zero) return true;
            GetWindowThreadProcessId(h, out pid);
            return false;
        }, IntPtr.Zero);
        return pid;
    }
}
'@

function Get-InstallerControls([int]$SetupId) {
    $processes = @(Get-CimInstance Win32_Process -Property ProcessId,ParentProcessId)
    $ids = @($SetupId)
    do {
        $children = @($processes | Where-Object { $_.ParentProcessId -in $ids -and $_.ProcessId -notin $ids } |
            ForEach-Object { [int]$_.ProcessId })
        $ids += $children
    } while ($children.Count)
    [InstallerDialog]::Read([int[]]$ids)
}
