using System.Diagnostics;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Jinc.Settings;

public sealed partial class MainWindow
{
    private bool _startupUpdateChecked, _checkingLocal;
    private static string LocalFeed => CoreClient.StorageDirectory("Updates", "Updates");
    private const string Suffix = "-win-x64.exe";

    private void InitUpdates()
    {
        MainAbout.SourceChoice.SelectionChanged += (_, _) => DisplaySource();
        MainAbout.SaveSource.Click += (_, _) => SaveSource();
        MainAbout.CancelUpdate.Click += (_, _) => _feedCancellation?.Cancel();
        Closed += (_, _) => _feedCancellation?.Cancel();
        try
        {
            if (!File.Exists(FeedPreference))
            {
                _savedFeed = DesktopFeed.GitHub;
                MainAbout.SourceChoice.SelectedIndex = 1;
            }
            else
            {
                string root = File.ReadAllText(FeedPreference);
                if (root.Length > 0)
                {
                    _savedFeed = DesktopFeed.ValidateRoot(root);
                    MainAbout.SourceChoice.SelectedIndex = _savedFeed == DesktopFeed.GitHub ? 1 : 2;
                    if (MainAbout.SourceChoice.SelectedIndex == 2) MainAbout.SourcePath.Text = _savedFeed;
                }
            }
        }
        catch (Exception) { MainAbout.UpdateStatusText.Text = "无法读取更新源，使用本地目录。"; }
        try
        {
            _savedMirrors = MirrorSources.Load(MirrorPreference);
            MainAbout.Mirrors.Text = string.Join(Environment.NewLine, _savedMirrors);
        }
        catch (Exception) { _savedMirrors = []; }
        DisplaySource();
        MainAbout.ViewUpdateClicked += OnOpenUpdate;
        MainAbout.CheckForUpdatesClicked += OnOpenUpdate;
        MainAbout.AutoUpdateToggled += OnAutoUpdateToggled;
    }

    private void OnAutoUpdateToggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        CurrentSettings.AutoUpdate = MainAbout.AutoUpdateToggle.IsOn;
        Changed();
    }

    private void OpenUpdates()
    {
        if (_session.Closed) return;
        SelectPage(9);
        _ = CheckForUpdatesAsync(true);
    }

    private async void OnOpenUpdate(object sender, RoutedEventArgs e) => await CheckForUpdatesAsync(true);

    private static Version? NewestBuild()
    {
        if (!Directory.Exists(LocalFeed)) return null;
        Version? best = null;
        foreach (string file in Directory.EnumerateFiles(LocalFeed, "jinc-*" + Suffix))
        {
            string name = Path.GetFileName(file);
            if (name.Length <= 5 + Suffix.Length || !Version.TryParse(name[5..^Suffix.Length], out var version)) continue;
            if (version.Build < 0 || version.Revision >= 0 || best >= version) continue;
            if (name == $"jinc-{version}{Suffix}" && DesktopFeed.Matches(file, version)) best = version;
        }
        return best;
    }
    private CancellationTokenSource? _feedCancellation;
    private string[] _savedMirrors = [];
    private static string MirrorPreference => Path.Combine(CoreClient.DataDirectory, "desktop-mirrors.txt");
    private string _savedFeed = "";
    private static string FeedPreference => Path.Combine(CoreClient.DataDirectory, "desktop-update-source.txt");

    private void DisplaySource()
    {
        int index = MainAbout.SourceChoice.SelectedIndex;
        MainAbout.Mirrors.Visibility = index == 1 ? Visibility.Visible : Visibility.Collapsed;
        MainAbout.SourcePath.Visibility = index == 2 ? Visibility.Visible : Visibility.Collapsed;
        MainAbout.SourceHint.Text = index switch
        {
            1 => $"主源 {DesktopFeed.GitHub}\n响应慢或连接失败时尝试已配置的备用源。所有线路均验证签名和安装包。",
            2 => "只使用可信的 NAS。请勿在地址中填写密码或令牌。",
            _ => "本地更新目录见下方检查结果。请只放入可信的安装包。"
        };
        MainAbout.ViewButton.Visibility = UpdateAvailableButton.Visibility = Visibility.Collapsed;
        MainAbout.CheckButton.Visibility = Visibility.Visible;
        MainAbout.UpdateStatusText.Text = "可直接检查所选来源。保存后用于下次自动检查。";
    }

    private string SelectedSource() => MainAbout.SourceChoice.SelectedIndex switch
    {
        1 => DesktopFeed.GitHub,
        2 => DesktopFeed.ValidateRoot(MainAbout.SourcePath.Text),
        _ => ""
    };

    private void SaveSource()
    {
        try
        {
            string source = SelectedSource();
            if (source == DesktopFeed.GitHub)
            {
                string[] next = MirrorSources.Parse(MainAbout.Mirrors.Text);
                MirrorSources.Save(MirrorPreference, next);
                _savedMirrors = next;
            }
            string path = FeedPreference;
            string temp = path + "." + Guid.NewGuid().ToString("N");
            try
            {
                File.WriteAllText(temp, source);
                File.Move(temp, path, true);
            }
            finally { File.Delete(temp); }
            _savedFeed = source;
            MainAbout.UpdateStatusText.Text = "更新源已保存。";
        }
        catch (Exception ex) { MainAbout.UpdateStatusText.Text = ex.Message; }
    }

    private async Task CheckForUpdatesAsync(bool showUpdate = false)
    {
        if (_checkingLocal || _session.Closed) return;
        _checkingLocal = true;
        using var cts = new CancellationTokenSource();
        _feedCancellation = cts;
        MainAbout.Mirrors.IsEnabled = MainAbout.SourceChoice.IsEnabled = MainAbout.SourcePath.IsEnabled = MainAbout.SaveSource.IsEnabled = MainAbout.ViewButton.IsEnabled = MainAbout.CheckButton.IsEnabled = false;
        MainAbout.CancelUpdate.Visibility = MainAbout.UpdateProgressRing.Visibility = Visibility.Visible;
        MainAbout.UpdateProgressRing.IsActive = true;
        MainAbout.UpdateStatusText.Text = "正在检查更新…";
        try
        {
            string root = showUpdate ? SelectedSource() : _savedFeed;
            bool local = root.Length == 0;
            string source = local ? "本地" : root == DesktopFeed.GitHub ? "GitHub" : "NAS";
            using var check = CancellationTokenSource.CreateLinkedTokenSource(cts.Token);
            check.CancelAfter(TimeSpan.FromSeconds(15));
            bool github = root == DesktopFeed.GitHub;
            string[] mirrors = !github ? [] : showUpdate ? MirrorSources.Parse(MainAbout.Mirrors.Text) : _savedMirrors;
            var elapsed = Stopwatch.StartNew();
            var feed = local ? null : await Task.Run(() => github
                ? DesktopFeed.CheckMirrorsAsync(mirrors, check.Token)
                : DesktopFeed.CheckAsync(root, check.Token), check.Token).WaitAsync(check.Token);
            if (github && feed != null) source = $"{MirrorSources.Label(feed.Root)} · {elapsed.ElapsedMilliseconds} ms";
            var next = feed?.Version ?? await Task.Run(NewestBuild, check.Token).WaitAsync(check.Token);
            if (_session.Closed || cts.IsCancellationRequested) return;
            var current = typeof(MainWindow).Assembly.GetName().Version!;
            bool available = next != null && next > current;
            MainAbout.ViewButton.Visibility = UpdateAvailableButton.Visibility = available ? Visibility.Visible : Visibility.Collapsed;
            MainAbout.CheckButton.Visibility = available ? Visibility.Collapsed : Visibility.Visible;
            if (next == null || !available)
            {
                MainAbout.UpdateStatusText.Text = $"{source} 没有更新版本。当前版本 {current.ToString(3)}" + (local ? $"\n{LocalFeed}" : "");
                return;
            }
            MainAbout.UpdateStatusText.Text = $"{source} 发现新版本 {next}";
            if (!showUpdate || _dialog != null || _closePending) return;
            string file = Path.Combine(LocalFeed, $"jinc-{next}{Suffix}");
            string detail = feed == null ? $"请确认此本地安装包可信。\n{file}" : $"{source} · {feed.Size / 1048576.0:F1} MiB\n{feed.Notes}";
            MainAbout.CancelUpdate.Visibility = Visibility.Collapsed;
            if (await AskAsync(new ContentDialog
            {
                Title = $"更新至 jinc桌面 {next}",
                Content = new ScrollViewer
                {
                    MaxHeight = 300,
                    Content = new TextBlock
                    {
                        TextWrapping = TextWrapping.Wrap,
                        Text = $"更新将关闭并重新启动桌面，保留个人设置。请先保存更改。\n\n{detail}"
                    }
                },
                PrimaryButtonText = local ? "立即更新" : "下载并安装",
                CloseButtonText = Loc.T("Cancel"),
                DefaultButton = ContentDialogButton.Close,
            }) != ContentDialogResult.Primary || _session.Closed)
            {
                return;
            }
            using var identity = System.Security.Principal.WindowsIdentity.GetCurrent();
            if (new System.Security.Principal.WindowsPrincipal(identity).IsInRole(System.Security.Principal.WindowsBuiltInRole.Administrator))
            {
                MainAbout.UpdateStatusText.Text = "请以普通用户权限打开设置后更新。";
                return;
            }
            if (feed != null)
            {
                MainAbout.CancelUpdate.Visibility = MainAbout.DownloadBar.Visibility = Visibility.Visible;
                MainAbout.DownloadBar.Value = 0;
                MainAbout.UpdateStatusText.Text = "正在下载并校验更新…";
                string line = source;
                var route = new Progress<string>(host => line = host);
                elapsed.Restart();
                var progress = new Progress<int>(value =>
                {
                    if (_session.Closed || _feedCancellation != cts) return;
                    if (value == 0) elapsed.Restart();
                    MainAbout.DownloadBar.Value = value;
                    MainAbout.UpdateStatusText.Text = line + " · " + MirrorSources.Transfer(value, feed.Size, elapsed.Elapsed);
                });
                using var download = CancellationTokenSource.CreateLinkedTokenSource(cts.Token);
                download.CancelAfter(TimeSpan.FromMinutes(10));
                string directory = LocalFeed;
                file = await Task.Run(() => github
                    ? feed.DownloadFromAsync(directory, progress, mirrors, route, download.Token)
                    : feed.DownloadAsync(directory, progress, download.Token), download.Token).WaitAsync(download.Token);
            }
            using var locked = File.Open(file, FileMode.Open, FileAccess.Read, FileShare.Read);
            if (feed != null) await feed.VerifyAsync(locked, cts.Token);
            else if (!DesktopFeed.Matches(file, next)) throw new InvalidDataException("本地文件已变化。");
            if (_session.Closed || cts.IsCancellationRequested) return;
            MainAbout.UpdateStatusText.Text = "正在启动安装程序…";
            Process.Start(new ProcessStartInfo(file) { UseShellExecute = true, WorkingDirectory = Path.GetDirectoryName(file)! });
        }
        catch (OperationCanceledException)
        {
            if (!_session.Closed) MainAbout.UpdateStatusText.Text = cts.IsCancellationRequested ? "更新已取消。" : "连接超时，请检查更新源或切换到本地。";
        }
        catch (Exception error)
        {
            if (!_session.Closed) MainAbout.UpdateStatusText.Text = $"更新失败。{error.Message}";
        }
        finally
        {
            _feedCancellation = null;
            _checkingLocal = false;
            if (!_session.Closed)
            {
                MainAbout.CancelUpdate.Visibility = MainAbout.DownloadBar.Visibility = MainAbout.UpdateProgressRing.Visibility = Visibility.Collapsed;
                MainAbout.UpdateProgressRing.IsActive = false;
                MainAbout.Mirrors.IsEnabled = MainAbout.SourceChoice.IsEnabled = MainAbout.SourcePath.IsEnabled = MainAbout.SaveSource.IsEnabled = MainAbout.ViewButton.IsEnabled = MainAbout.CheckButton.IsEnabled = true;
            }
        }
    }
}
