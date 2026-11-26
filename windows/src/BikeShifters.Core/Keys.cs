namespace BikeShifters.Core;

[Flags]
public enum KeyModifiers { None = 0, Control = 1, Alt = 2, Shift = 4 }

/// <summary>A key plus modifiers. <c>VirtualKey</c> is a Windows virtual-key code (VK_*).</summary>
public readonly record struct KeyCombo(ushort VirtualKey, KeyModifiers Modifiers = KeyModifiers.None)
{
    public string DisplayName
    {
        get
        {
            var prefix = "";
            if (Modifiers.HasFlag(KeyModifiers.Control)) prefix += "Ctrl+";
            if (Modifiers.HasFlag(KeyModifiers.Alt)) prefix += "Alt+";
            if (Modifiers.HasFlag(KeyModifiers.Shift)) prefix += "Shift+";
            return prefix + KeyNames.Name(VirtualKey);
        }
    }
}

/// <summary>Windows virtual-key codes and their display names.</summary>
public static class KeyNames
{
    public const ushort Shift = 0x10, Control = 0x11, Alt = 0x12;

    public static readonly ushort[] ModifierKeys = [0x10, 0x11, 0x12, 0x5B, 0x5C, 0xA0, 0xA1, 0xA2, 0xA3, 0xA4, 0xA5];

    /// <summary>Keys that need the "extended" flag when sent as scan codes.</summary>
    public static readonly ushort[] ExtendedKeys = [0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28, 0x2D, 0x2E, 0x6F, 0x90];

    private static readonly Dictionary<ushort, string> Names = BuildNames();

    private static Dictionary<ushort, string> BuildNames()
    {
        var names = new Dictionary<ushort, string>();
        for (ushort vk = 0x41; vk <= 0x5A; vk++) names[vk] = ((char)vk).ToString();          // A–Z
        for (ushort vk = 0x30; vk <= 0x39; vk++) names[vk] = ((char)vk).ToString();          // 0–9
        for (ushort i = 0; i < 12; i++) names[(ushort)(0x70 + i)] = $"F{i + 1}";             // F1–F12
        for (ushort i = 0; i < 10; i++) names[(ushort)(0x60 + i)] = $"Num {i}";
        var named = new (ushort, string)[]
        {
            (0x25, "←"), (0x26, "↑"), (0x27, "→"), (0x28, "↓"),
            (0x20, "Space"), (0x0D, "Enter"), (0x09, "Tab"), (0x1B, "Esc"), (0x08, "Backspace"),
            (0x2E, "Delete"), (0x2D, "Insert"), (0x24, "Home"), (0x23, "End"), (0x21, "Page Up"), (0x22, "Page Down"),
            (0xBD, "-"), (0xBB, "="), (0xDB, "["), (0xDD, "]"), (0xDC, "\\"), (0xBA, ";"), (0xDE, "'"),
            (0xBC, ","), (0xBE, "."), (0xBF, "/"), (0xC0, "`"),
            (0x6A, "Num *"), (0x6B, "Num +"), (0x6D, "Num -"), (0x6E, "Num ."), (0x6F, "Num /"),
        };
        foreach (var (vk, name) in named) names[vk] = name;
        return names;
    }

    public static string Name(ushort vk) => Names.TryGetValue(vk, out var name) ? name : $"Key 0x{vk:X2}";

    public static ushort? Code(string name) =>
        Names.FirstOrDefault(p => string.Equals(p.Value, name, StringComparison.OrdinalIgnoreCase)) is { Value: not null } p ? p.Key : null;
}

/// <summary>MyWhoosh's default keyboard shortcuts (per BikeControl's MyWhoosh keymap).</summary>
public static class MyWhooshShortcuts
{
    private static readonly Dictionary<string, string> Actions = new()
    {
        ["K"] = "Shift up – harder gear",
        ["I"] = "Shift down – easier gear",
        ["A"] = "Steer left (hold)",
        ["D"] = "Steer right (hold)",
        ["←"] = "Steer / navigate left (hold)",
        ["→"] = "Steer / navigate right (hold)",
        ["H"] = "Show / hide the on-screen UI",
        ["1"] = "Emote: Peace",
        ["2"] = "Emote: Wave",
        ["3"] = "Emote: Fist Bump",
        ["4"] = "Emote: Dab",
        ["5"] = "Emote: Elbow Flick",
        ["6"] = "Emote: Toast",
        ["7"] = "Emote: Thumbs Up",
    };

    public static string? Action(KeyCombo combo) =>
        combo.Modifiers == KeyModifiers.None && Actions.TryGetValue(KeyNames.Name(combo.VirtualKey), out var a) ? a : null;
}
