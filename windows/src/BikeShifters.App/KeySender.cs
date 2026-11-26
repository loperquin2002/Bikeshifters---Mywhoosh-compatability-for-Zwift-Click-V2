using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using BikeShifters.Core;

namespace BikeShifters.App;

/// <summary>Sends keystrokes to the window in front using SendInput (scan codes, which games read reliably).</summary>
internal sealed class KeySender : IKeyOutput
{
    public string? Blocker(Profile profile)
    {
        if (!profile.OnlyWhenTargetFrontmost || string.IsNullOrWhiteSpace(profile.TargetAppName)) return null;
        return ForegroundMatches(profile.TargetAppName.Trim()) ? null : $"{profile.TargetAppName} is not the app in front";
    }

    public void Press(KeyCombo combo)
    {
        var inputs = new List<Native.INPUT>();
        foreach (var vk in Modifiers(combo.Modifiers)) inputs.Add(Key(vk, down: true));
        inputs.Add(Key(combo.VirtualKey, down: true));
        Send(inputs);
    }

    public void Release(KeyCombo combo)
    {
        var inputs = new List<Native.INPUT> { Key(combo.VirtualKey, down: false) };
        foreach (var vk in Modifiers(combo.Modifiers).Reverse()) inputs.Add(Key(vk, down: false));
        Send(inputs);
    }

    private static IEnumerable<ushort> Modifiers(KeyModifiers m)
    {
        if (m.HasFlag(KeyModifiers.Control)) yield return KeyNames.Control;
        if (m.HasFlag(KeyModifiers.Alt)) yield return KeyNames.Alt;
        if (m.HasFlag(KeyModifiers.Shift)) yield return KeyNames.Shift;
    }

    private static Native.INPUT Key(ushort vk, bool down)
    {
        var scan = (ushort)Native.MapVirtualKey(vk, Native.MAPVK_VK_TO_VSC);
        uint flags = Native.KEYEVENTF_SCANCODE;
        if (KeyNames.ExtendedKeys.Contains(vk)) flags |= Native.KEYEVENTF_EXTENDEDKEY;
        if (!down) flags |= Native.KEYEVENTF_KEYUP;
        return new Native.INPUT
        {
            type = Native.INPUT_KEYBOARD,
            U = new Native.InputUnion { ki = new Native.KEYBDINPUT { wVk = 0, wScan = scan, dwFlags = flags } },
        };
    }

    private static void Send(List<Native.INPUT> inputs) =>
        Native.SendInput((uint)inputs.Count, inputs.ToArray(), Marshal.SizeOf<Native.INPUT>());

    private static bool ForegroundMatches(string target)
    {
        var hwnd = Native.GetForegroundWindow();
        if (hwnd == IntPtr.Zero) return false;
        var title = new StringBuilder(256);
        Native.GetWindowText(hwnd, title, title.Capacity);
        if (title.ToString().Contains(target, StringComparison.OrdinalIgnoreCase)) return true;
        Native.GetWindowThreadProcessId(hwnd, out var pid);
        try
        {
            using var process = Process.GetProcessById((int)pid);
            return process.ProcessName.Contains(target, StringComparison.OrdinalIgnoreCase);
        }
        catch (ArgumentException) { return false; }
        catch (InvalidOperationException) { return false; }
    }

    private static class Native
    {
        public const uint INPUT_KEYBOARD = 1;
        public const uint KEYEVENTF_EXTENDEDKEY = 0x0001, KEYEVENTF_KEYUP = 0x0002, KEYEVENTF_SCANCODE = 0x0008;
        public const uint MAPVK_VK_TO_VSC = 0;

        [StructLayout(LayoutKind.Sequential)]
        public struct INPUT { public uint type; public InputUnion U; }

        [StructLayout(LayoutKind.Explicit)]
        public struct InputUnion
        {
            [FieldOffset(0)] public MOUSEINPUT mi;
            [FieldOffset(0)] public KEYBDINPUT ki;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct MOUSEINPUT { public int dx, dy; public uint mouseData, dwFlags, time; public IntPtr dwExtraInfo; }

        [StructLayout(LayoutKind.Sequential)]
        public struct KEYBDINPUT { public ushort wVk, wScan; public uint dwFlags, time; public IntPtr dwExtraInfo; }

        [DllImport("user32.dll", SetLastError = true)]
        public static extern uint SendInput(uint nInputs, INPUT[] pInputs, int cbSize);

        [DllImport("user32.dll")]
        public static extern uint MapVirtualKey(uint uCode, uint uMapType);

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int count);

        [DllImport("user32.dll")]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
    }
}
