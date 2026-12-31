using System.Runtime.InteropServices;

namespace Jinc.Settings;

internal static class Program
{
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int SetCurrentProcessExplicitAppUserModelID(string appId);

    internal static StorageCleanup CurrentStorage() => new(
        Path.GetDirectoryName(CoreClient.CoreExe() ?? throw new FileNotFoundException("未找到桌面程序"))!,
        CoreClient.DataDirectory, Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        Path.GetTempPath(), DateTime.UtcNow);

    [STAThread]
    private static int Main(string[] args)
    {
        if (args.Length > 0 && args[0] is "--binary-agent" or "--binary-restore")
        {
            try
            {
                var control = new Jinc.Binary.ResidentControl(CoreClient.StorageDirectory("Plugins", "PluginCenter"));
                return control.Dispatch(args);
            }
            catch (Exception) { return 1; }
        }
        if (args.Length == 1 && args[0] == "--community-check") return CardWorker.Run();
        // Never the install folder: what this starts would inherit it, and a folder some process
        // is in cannot be replaced by an update.
        string profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        if (Directory.Exists(profile)) Environment.CurrentDirectory = profile;
        if (args.Length == 1 && args[0] == "--cleanup-expired")
        {
            try
            {
                var cleanup = CurrentStorage();
                cleanup.Maintain(force: true);
                return 0;
            }
            catch (Exception) { return 1; }
        }
        // Ignore legacy BITS callbacks. MindSet provides browser downloads without package digests.
        if (args.Length > 0 && args[0] is "--queue-update" or "--finish-update" or "--resume-update") return 0;
        Marshal.ThrowExceptionForHR(SetCurrentProcessExplicitAppUserModelID(ProductIdentity.AppId));
        if (args.Contains("--verify-layout"))
        {
            Console.Error.WriteLine("XAML startup");
        }
        XamlGeneratedProgram.XamlGeneratedMain();
        AppLog.Info("settings: exited");
        AppLog.Close();
        return Environment.ExitCode;
    }
}
