namespace BikeShifters.Core;

/// <summary>Every button the Zwift controller protocol can report.</summary>
public enum ControllerButton
{
    // Zwift Click v2 – left puck
    NavigationUp, NavigationLeft, NavigationRight, NavigationDown,
    ShiftUpLeft,   // the "−" button on the Click v2 left puck
    // Zwift Click v2 – right puck
    Y, Z, A, B,
    ShiftUpRight,  // the "+" button on the Click v2 right puck
    // Zwift Ride only
    ShiftDownLeft, ShiftDownRight, PowerUpLeft, PowerUpRight, OnOffLeft, OnOffRight,
    // Zwift Click (v1)
    ClickPlus, ClickMinus,
}

public static class ControllerButtons
{
    /// <summary>Bit in the Ride / Click v2 RideKeyPadStatus.buttonMap field. Active-low: 0 = pressed.</summary>
    public static uint? RideMask(this ControllerButton button) => button switch
    {
        ControllerButton.NavigationLeft => 0x00001,
        ControllerButton.NavigationUp => 0x00002,
        ControllerButton.NavigationRight => 0x00004,
        ControllerButton.NavigationDown => 0x00008,
        ControllerButton.A => 0x00010,
        ControllerButton.B => 0x00020,
        ControllerButton.Y => 0x00040,
        ControllerButton.Z => 0x00080,
        ControllerButton.ShiftUpLeft => 0x00100,
        ControllerButton.ShiftDownLeft => 0x00200,
        ControllerButton.PowerUpLeft => 0x00400,
        ControllerButton.OnOffLeft => 0x00800,
        ControllerButton.ShiftUpRight => 0x01000,
        ControllerButton.ShiftDownRight => 0x02000,
        ControllerButton.PowerUpRight => 0x04000,
        ControllerButton.OnOffRight => 0x08000,
        _ => null,
    };

    public static readonly ControllerButton[] All = Enum.GetValues<ControllerButton>();
    public static readonly ControllerButton[] RideButtons = All.Where(b => b.RideMask() != null).ToArray();

    /// <summary>Buttons physically present on a Zwift Click v2, in on-device layout order.</summary>
    public static readonly ControllerButton[] ClickV2Buttons =
    [
        ControllerButton.NavigationUp, ControllerButton.NavigationLeft, ControllerButton.NavigationRight,
        ControllerButton.NavigationDown, ControllerButton.ShiftUpLeft,
        ControllerButton.Y, ControllerButton.Z, ControllerButton.A, ControllerButton.B, ControllerButton.ShiftUpRight,
    ];

    public static string DisplayName(this ControllerButton button) => button switch
    {
        ControllerButton.NavigationUp => "Left ▲",
        ControllerButton.NavigationLeft => "Left ◀",
        ControllerButton.NavigationRight => "Left ▶",
        ControllerButton.NavigationDown => "Left ▼",
        ControllerButton.ShiftUpLeft => "Left − (minus)",
        ControllerButton.Y => "Right Y",
        ControllerButton.Z => "Right Z",
        ControllerButton.A => "Right A",
        ControllerButton.B => "Right B",
        ControllerButton.ShiftUpRight => "Right + (plus)",
        ControllerButton.ShiftDownLeft => "Ride: left shift down",
        ControllerButton.ShiftDownRight => "Ride: right shift down",
        ControllerButton.PowerUpLeft => "Ride: left power-up",
        ControllerButton.PowerUpRight => "Ride: right power-up",
        ControllerButton.OnOffLeft => "Ride: left on/off",
        ControllerButton.OnOffRight => "Ride: right on/off",
        ControllerButton.ClickPlus => "Click v1 +",
        ControllerButton.ClickMinus => "Click v1 −",
        _ => button.ToString(),
    };
}
