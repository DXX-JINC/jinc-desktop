using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Jinc.Settings;

public sealed partial class AboutPage : UserControl
{
    public AboutPage()
    {
        InitializeComponent();
    }

    private void OnOpenDesign(object sender, RoutedEventArgs e) => OpenLocalPage("Design.html");
    private void OnOpenCredits(object sender, RoutedEventArgs e) => OpenLocalPage("Credits.html");

    private void OpenLocalPage(string name)
    {
        string file = System.IO.Path.Combine(System.AppContext.BaseDirectory, new System.IO.DirectoryInfo(System.AppContext.BaseDirectory).Name == "Runtime" ? "../Help" : ".", name);
        OpenError.Visibility = Visibility.Collapsed;
        try
        {
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(file) { UseShellExecute = true });
        }
        catch (System.Exception ex)
        {
            OpenError.Text = $"{ex.Message}\n{file}";
            OpenError.Visibility = Visibility.Visible;
        }
    }

    internal ComboBox SourceChoice => FeedChoice;
    internal TextBox Mirrors => FeedMirrors;
    internal TextBox SourcePath => FeedPath;
    internal TextBlock SourceHint => FeedHint;
    internal Button SaveSource => SaveFeed;
    internal ProgressBar DownloadBar => DownloadProgress;
    internal Button CancelUpdate => StopDownload;
    internal TextBlock VersionLabel => VersionText;
    internal TextBlock PathLabel => PathText;
    internal TextBlock UpdateStatusText => UpdateStatus;
    internal ProgressRing UpdateProgressRing => UpdateProgress;
    internal Button CheckButton => CheckUpdateButton;
    internal Button ViewButton => ViewUpdate;
    internal event RoutedEventHandler? ViewUpdateClicked;
    private void OnViewUpdate(object sender, RoutedEventArgs e) => ViewUpdateClicked?.Invoke(sender, e);
    internal ToggleTile AutoUpdateToggle => AutoUpdateSwitch;

    internal event RoutedEventHandler? CheckForUpdatesClicked;
    internal event RoutedEventHandler? AutoUpdateToggled;

    internal void Load(BarSettings s) => AutoUpdateSwitch.IsOn = s.AutoUpdate;

    private void OnCheckForUpdates(object sender, RoutedEventArgs e) => CheckForUpdatesClicked?.Invoke(sender, e);
    private void OnAutoUpdateToggled(object sender, RoutedEventArgs e) => AutoUpdateToggled?.Invoke(sender, e);
}
