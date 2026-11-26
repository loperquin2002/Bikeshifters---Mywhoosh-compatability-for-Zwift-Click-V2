using System.Text.Json;
using System.Text.Json.Serialization;

namespace BikeShifters.Core;

/// <summary>What happens while a controller button is held.</summary>
public enum PressAction { Tap, Hold, RepeatWhileHeld }

/// <summary>How button presses reach the training app.</summary>
public enum OutputMode
{
    /// <summary>MyWhoosh connects to us over the network (OpenBikeControl).</summary>
    OpenBikeControl,
    /// <summary>Synthetic key presses into the app in front.</summary>
    Keystrokes,
}

public static class EnumLabels
{
    public static string Label(this PressAction action) => action switch
    {
        PressAction.Tap => "Tap",
        PressAction.Hold => "Hold",
        _ => "Repeat",
    };

    public static string Label(this OutputMode mode) =>
        mode == OutputMode.OpenBikeControl ? "Direct connection (OpenBikeControl)" : "Keystrokes";
}

public sealed record ButtonMapping
{
    /// <summary>Key sent in keystroke mode.</summary>
    public KeyCombo? Key { get; init; }
    /// <summary>Action sent in direct (OpenBikeControl) mode.</summary>
    public ObcAction? Direct { get; init; }
    public PressAction Action { get; init; } = PressAction.Tap;
}

/// <summary>All button assignments and behaviour settings. Saved as JSON.</summary>
public sealed record Profile
{
    public Dictionary<ControllerButton, ButtonMapping> Mappings { get; init; } = [];
    public OutputMode OutputMode { get; init; } = OutputMode.OpenBikeControl;
    public ZwiftProtocol.HandshakeMode Handshake { get; init; } = ZwiftProtocol.HandshakeMode.ClickV2Split;
    /// <summary>Keystroke mode: only send keys while a window of this app is in front.</summary>
    public bool OnlyWhenTargetFrontmost { get; init; } = true;
    public string TargetAppName { get; init; } = "MyWhoosh";
    public int RepeatDelayMs { get; init; } = 400;
    public int RepeatIntervalMs { get; init; } = 180;

    public ButtonMapping Mapping(ControllerButton button) =>
        Mappings.TryGetValue(button, out var m) ? m : new ButtonMapping();

    public Profile With(ControllerButton button, Func<ButtonMapping, ButtonMapping> change)
    {
        var mappings = new Dictionary<ControllerButton, ButtonMapping>(Mappings) { [button] = change(Mapping(button)) };
        return this with { Mappings = mappings };
    }

    /// <summary>
    /// MyWhoosh defaults: K = shift up, I = shift down, A / D = steer (held), H = show/hide UI.
    /// The Click v2's left puck may be locked to Zwift, so B on the right puck doubles as shift down.
    /// </summary>
    public static Profile MyWhooshDefault()
    {
        static ButtonMapping Map(string key, PressAction action)
        {
            var combo = new KeyCombo(KeyNames.Code(key)!.Value);
            return new ButtonMapping { Key = combo, Direct = OpenBikeControl.EquivalentTo(combo), Action = action };
        }
        var up = Map("K", PressAction.RepeatWhileHeld);
        var down = Map("I", PressAction.RepeatWhileHeld);
        return new Profile
        {
            Mappings = new()
            {
                [ControllerButton.ShiftUpRight] = up,
                [ControllerButton.ShiftUpLeft] = down,
                [ControllerButton.B] = down,
                [ControllerButton.NavigationLeft] = Map("A", PressAction.Hold),
                [ControllerButton.NavigationRight] = Map("D", PressAction.Hold),
                [ControllerButton.Y] = Map("H", PressAction.Tap),
                [ControllerButton.ShiftDownRight] = down,
                [ControllerButton.ShiftDownLeft] = down,
                [ControllerButton.ClickPlus] = up,
                [ControllerButton.ClickMinus] = down,
            },
        };
    }

    public static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        Converters = { new JsonStringEnumConverter() },
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
    };

    public string ToJson() => JsonSerializer.Serialize(this, JsonOptions);

    /// <summary>Parses saved settings, or returns the defaults if they're missing or unreadable.</summary>
    public static Profile FromJson(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return MyWhooshDefault();
        try { return JsonSerializer.Deserialize<Profile>(json, JsonOptions) ?? MyWhooshDefault(); }
        catch (JsonException) { return MyWhooshDefault(); }
    }
}

/// <summary>Turns successive "which buttons are down" snapshots into press / release edges.</summary>
public sealed class ButtonStateTracker
{
    public readonly record struct Edge(ControllerButton Button, bool Pressed);

    public IReadOnlySet<ControllerButton> Pressed { get; private set; } = new HashSet<ControllerButton>();

    public List<Edge> Update(IReadOnlySet<ControllerButton> now)
    {
        var edges = Pressed.Except(now).Order().Select(b => new Edge(b, false))
            .Concat(now.Except(Pressed).Order().Select(b => new Edge(b, true)))
            .ToList();
        Pressed = new HashSet<ControllerButton>(now);
        return edges;
    }
}
