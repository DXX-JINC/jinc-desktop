using System.Runtime.Loader;
using Microsoft.UI.Xaml.Controls;

namespace Jinc.Settings;

public sealed partial class MainWindow
{
    private void InitPlugins()
    {
        if (PluginPanel.Children.Count != 0) return;
        string root = CoreClient.StorageDirectory("Plugins", "PluginCenter");
        var package = new OptionalPackage(root, OptionalPackage.Panel);
        var bar = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var slot = new StackPanel();
        var version = new TextBlock { VerticalAlignment = Microsoft.UI.Xaml.VerticalAlignment.Center };
        var message = new TextBlock { TextWrapping = Microsoft.UI.Xaml.TextWrapping.Wrap };
        var update = new Button { Content = "更新面板" };
        var restore = new Button { Content = "恢复内置版" };
        bar.Children.Add(version);
        bar.Children.Add(update);
        bar.Children.Add(restore);
        PluginPanel.Children.Add(bar);
        PluginPanel.Children.Add(message);
        PluginPanel.Children.Add(slot);
        AssemblyLoadContext? panelContext = null;
        void ReleasePanel()
        {
            slot.Children.Clear();
            panelContext?.Unload();
            panelContext = null;
        }
        Closed += (_, _) => ReleasePanel();
        void Render()
        {
            ReleasePanel();
            restore.IsEnabled = package.Installed;
            version.Text = "插件面板 · 内置 0.2.4";
            if (package.Enabled)
            {
                try
                {
                    panelContext = new AssemblyLoadContext("PluginPanel", isCollectible: true);
                    var assembly = panelContext.LoadFromStream(new MemoryStream(package.Read(), writable: false));
                    var type = assembly.GetType(OptionalPackage.Panel.Entry!, true)!;
                    var view = (StackPanel)type.GetMethod("Create")!.Invoke(Activator.CreateInstance(type), [root, AppWindow.Id])!;
                    version.Text = "插件面板 · " + package.Current();
                    slot.Children.Add(view);
                    return;
                }
                catch (Exception ex) { ReleasePanel(); message.Text = "已回退至内置面板。" + ex.GetBaseException().Message; }
            }
            slot.Children.Add(new PluginPanelView().Create(root, AppWindow.Id));
        }
        update.Click += async (_, _) =>
        {
            if (!update.IsEnabled || _session.Closed) return;
            update.IsEnabled = restore.IsEnabled = false;
            try
            {
                var picker = new Microsoft.Windows.Storage.Pickers.FileOpenPicker(AppWindow.Id);
                picker.FileTypeFilter.Add(".jincplugin");
                var result = await picker.PickSingleFileAsync();
                if (_session.Closed || result == null) return;
                OptionalPackage.Install(root, result.Path, OptionalPackage.Panel);
                message.Text = "";
                Render();
            }
            catch (Exception ex) { message.Text = ex.GetBaseException().Message; }
            finally
            {
                if (!_session.Closed)
                {
                    update.IsEnabled = true;
                    restore.IsEnabled = package.Installed;
                }
            }
        };
        restore.Click += (_, _) =>
        {
            try
            {
                package.Remove();
                message.Text = "已恢复内置面板，已安装的插件和数据保留。";
                Render();
            }
            catch (Exception ex) { message.Text = ex.Message; }
        };
        Render();
    }
}
