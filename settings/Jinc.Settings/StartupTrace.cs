using System.Diagnostics;

namespace Jinc.Settings;

internal static class StartupTrace
{
    internal static readonly bool Enabled = Environment.GetCommandLineArgs().Contains("--trace-startup") && CoreClient.Development;
    private static readonly Stopwatch Clock = Stopwatch.StartNew();

    internal static void Mark(string step)
    {
        if (Enabled) AppLog.Info($"startup {step} {Clock.ElapsedMilliseconds}ms");
    }
}