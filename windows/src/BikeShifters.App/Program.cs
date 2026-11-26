namespace BikeShifters.App;

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        using var mutex = new Mutex(true, "BikeShifters-single-instance", out var isFirst);
        if (!isFirst)
        {
            MessageBox.Show("BikeShifters is already running. Look for its icon in the notification area.",
                "BikeShifters", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }
        ApplicationConfiguration.Initialize();
        Application.Run(new MainForm());
    }
}
