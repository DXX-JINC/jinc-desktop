using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Jinc.Settings;

public sealed partial class MainWindow
{
    private static string StorageSize(long bytes) => bytes switch
    {
        >= 1073741824 => $"{bytes / 1073741824d:0.00} GiB",
        >= 1048576 => $"{bytes / 1048576d:0.00} MiB",
        >= 1024 => $"{bytes / 1024d:0.0} KiB",
        _ => $"{bytes} B"
    };

    private void InitStorage()
    {
        if (StoragePanel.Children.Count != 0) return;
        static TextBlock Label(string text) => new() { Text = text, TextWrapping = TextWrapping.Wrap };
        var status = Label("");
        StorageCleanup service;
        try { service = global::Jinc.Settings.Program.CurrentStorage(); }
        catch (Exception ex) { StoragePanel.Children.Add(Label(ex.Message)); return; }

        void AddFolder(string title, string path)
        {
            var row = new Grid { ColumnSpacing = 14 };
            row.ColumnDefinitions.Add(new ColumnDefinition());
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var open = new Button { Content = "打开目录" };
            Grid.SetColumn(open, 1);
            row.Children.Add(Label(title + "\n" + path));
            row.Children.Add(open);
            StoragePanel.Children.Add(row);
            open.Click += async (_, _) =>
            {
                try
                {
                    if (!await Windows.System.Launcher.LaunchFolderPathAsync(path)) status.Text = "无法打开目录。";
                }
                catch (Exception ex) { status.Text = ex.Message; }
            };
        }
        AddFolder("桌面程序", service.Install);
        AddFolder("个人数据", service.Root);
        StoragePanel.Children.Add(Label("更改数据位置请重新运行安装包，选择自定义位置。"));
        var summary = Label("正在扫描…");
        summary.FontSize = 20;
        var list = new StackPanel { Spacing = 8 };
        var scan = new Button { Content = "重新扫描" };
        var clear = new Button { Content = "清理所选", IsEnabled = false };
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
        actions.Children.Add(scan);
        actions.Children.Add(clear);
        StoragePanel.Children.Add(summary);
        StoragePanel.Children.Add(actions);
        StoragePanel.Children.Add(status);
        StoragePanel.Children.Add(Label("升级成功后检查过期文件。使用自定义数据目录时，打开设置也会检查，每 24 小时最多一次。缓存保留 14 天，旧电量插件保留 7 天，归档日志和崩溃记录保留 30 天。归档日志上限 32 MiB，崩溃记录最多 3 份、共 128 MiB，最近 24 小时的诊断文件受保护。手动清理使用 Windows 回收站，清空后才释放磁盘空间。"));
        StoragePanel.Children.Add(list);
        var selected = new HashSet<CleanupItem>();
        void UpdateTotal()
        {
            summary.Text = $"已选 {selected.Count} 项   ·   {StorageSize(selected.Sum(x => x.Bytes))}";
            clear.IsEnabled = selected.Count > 0 && scan.IsEnabled;
        }
        async Task Refresh(string result)
        {
            list.Children.Clear();
            selected.Clear();
            scan.IsEnabled = clear.IsEnabled = false;
            summary.Text = "正在扫描…";
            try
            {
                service = global::Jinc.Settings.Program.CurrentStorage();
                var items = await Task.Run(() => service.Scan());
                status.Text = result + (items.Count == 0 ? "没有可清理的历史文件。" : $"发现 {items.Count} 项，共 {StorageSize(items.Sum(x => x.Bytes))}。");
                if (service.Skipped != 0) status.Text += $" 已跳过 {service.Skipped} 个无法安全读取的位置。";
                foreach (var group in items.OrderBy(x => x.Sensitive).GroupBy(x => x.Group))
                {
                    var heading = Label($"{group.Key}   ·   {StorageSize(group.Sum(x => x.Bytes))}");
                    heading.FontSize = 16;
                    list.Children.Add(heading);
                    foreach (var item in group)
                    {
                        var box = new CheckBox
                        {
                            Content = Label($"{item.Path}\n{StorageSize(item.Bytes)}" + (item.Sensitive ? "   ·   请先核对备份" : "")),
                            IsChecked = !item.Sensitive,
                            HorizontalAlignment = HorizontalAlignment.Stretch
                        };
                        if (!item.Sensitive) selected.Add(item);
                        box.Checked += (_, _) => { selected.Add(item); UpdateTotal(); };
                        box.Unchecked += (_, _) => { selected.Remove(item); UpdateTotal(); };
                        list.Children.Add(box);
                    }
                }
            }
            catch (Exception ex) { status.Text = ex.Message; }
            finally { scan.IsEnabled = true; UpdateTotal(); }
        }
        scan.Click += async (_, _) => await Refresh("");
        clear.Click += async (_, _) =>
        {
            CleanupItem[] chosen = [.. selected];
            bool risk = chosen.Any(x => x.Sensitive);
            var dialog = new ContentDialog
            {
                XamlRoot = StoragePanel.XamlRoot,
                Title = risk ? "包含旧版数据或恢复备份" : "确认清理所选文件？",
                Content = new ScrollViewer
                {
                    MaxHeight = 320,
                    Content = Label(
                    (risk ? "清理后可能无法恢复旧设置或回滚。请先确认当前桌面、账号及插件正常，且已另行备份。\n\n" : "") +
                    $"准备移入回收站，共 {StorageSize(chosen.Sum(x => x.Bytes))}。如 Windows 提示永久删除，可取消。\n\n" +
                    string.Join("\n\n", chosen.Select(x => x.Path)))
                },
                PrimaryButtonText = "确认清理",
                CloseButtonText = "取消",
                DefaultButton = ContentDialogButton.Close
            };
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
            scan.IsEnabled = clear.IsEnabled = list.IsHitTestVisible = false;
            status.Text = "正在重新核对所选文件…";
            try
            {
                int count = await Task.Run(() => global::Jinc.Settings.Program.CurrentStorage().Clean(chosen));
                await Refresh($"已处理 {count} 项，跳过 {chosen.Length - count} 项。");
            }
            catch (Exception ex) { status.Text = ex.Message; }
            finally { scan.IsEnabled = list.IsHitTestVisible = true; UpdateTotal(); }
        };
        _ = Refresh("");
    }
}
