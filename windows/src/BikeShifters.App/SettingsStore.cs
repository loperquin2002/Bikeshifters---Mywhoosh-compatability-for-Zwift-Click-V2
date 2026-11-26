using BikeShifters.Core;

namespace BikeShifters.App;

/// <summary>Saves the profile as JSON in %APPDATA%\BikeShifters\settings.json.</summary>
internal static class SettingsStore
{
    public static string Folder => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "BikeShifters");
    private static string FilePath => Path.Combine(Folder, "settings.json");

    public static Profile Load()
    {
        try { return Profile.FromJson(File.Exists(FilePath) ? File.ReadAllText(FilePath) : null); }
        catch (IOException) { return Profile.MyWhooshDefault(); }
        catch (UnauthorizedAccessException) { return Profile.MyWhooshDefault(); }
    }

    public static void Save(Profile profile)
    {
        try
        {
            Directory.CreateDirectory(Folder);
            var temp = FilePath + ".tmp";
            File.WriteAllText(temp, profile.ToJson());
            File.Move(temp, FilePath, overwrite: true);
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    /// <summary>Random ID identifying this install to OpenBikeControl apps.</summary>
    public static string DeviceId()
    {
        var path = Path.Combine(Folder, "device-id");
        try
        {
            if (File.Exists(path)) return File.ReadAllText(path).Trim();
            var id = System.Security.Cryptography.RandomNumberGenerator.GetHexString(12, lowercase: true);
            Directory.CreateDirectory(Folder);
            File.WriteAllText(path, id);
            return id;
        }
        catch (Exception) { return "bikeshifters"; }
    }
}
