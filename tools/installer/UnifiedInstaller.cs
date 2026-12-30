using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Windows.Forms;
using Microsoft.Win32;

internal static class InstallDetection
{
    internal sealed class Install
    {
        internal string Root;
        internal Version Version;
    }

    internal static Install Detect(IEnumerable<string> candidates, Version target, bool manualReinstall = false)
    {
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        Install found = null;
        foreach (string candidate in candidates)
        {
            if (String.IsNullOrWhiteSpace(candidate)) continue;
            string root = Path.GetFullPath(Environment.ExpandEnvironmentVariables(candidate.Trim().Trim('"'))).TrimEnd('\\');
            if (!seen.Add(root)) continue;
            string core = Path.Combine(root, "Jinc.exe");
            if (!File.Exists(core)) core = Path.Combine(root, "Vitro.exe");
            string manifest = Path.Combine(root, "package-manifest.json");
            if (!File.Exists(core))
            {
                if (File.Exists(manifest)) throw new InvalidOperationException("Installation is incomplete: " + root);
                continue;
            }
            var info = FileVersionInfo.GetVersionInfo(core);
            if (info.ProductName != "jinc\u684c\u9762" && info.ProductName != "FengJin\u684c\u9762")
                throw new InvalidOperationException("Unrecognized desktop executable: " + core);
            Version version;
            if (!Version.TryParse(info.FileVersion, out version))
                throw new InvalidOperationException("Cannot determine installed version: " + core);
            version = new Version(version.Major, version.Minor, Math.Max(0, version.Build), Math.Max(0, version.Revision));
            if (version > target && !manualReinstall) throw new InvalidOperationException("Installed version " + version + " is newer than " + target + ". Downgrade refused.");
            if (!File.Exists(manifest)) throw new InvalidOperationException("This old installation has no package manifest. An automatic upgrade cannot safely preserve its files: " + root);
            if (found != null) throw new InvalidOperationException("Multiple installations found. Resolve the conflicting paths before upgrading:\n" + found.Root + "\n" + root);
            found = new Install { Root = root, Version = version };
        }
        return found;
    }

    private static string ReadRegistry(RegistryHive hive, RegistryView view, string subkey, string value)
    {
        try {
            using (var baseKey = RegistryKey.OpenBaseKey(hive, view))
            using (var key = baseKey.OpenSubKey(subkey))
                return key == null ? null : key.GetValue(value) as string;
        }
        catch (System.Security.SecurityException) { return null; }
        catch (UnauthorizedAccessException) { return null; }
    }

    internal static IEnumerable<string> Candidates()
    {
        foreach (RegistryView view in new[] { RegistryView.Registry32, RegistryView.Registry64 })
        {
            yield return ReadRegistry(RegistryHive.CurrentUser, view, "Software\\jinc\u684c\u9762", "InstallDir");
            foreach (RegistryHive hive in new[] { RegistryHive.CurrentUser, RegistryHive.LocalMachine })
                yield return ReadRegistry(hive, view, @"Software\Microsoft\Windows\CurrentVersion\Uninstall\JincDesktop_is1", "InstallLocation");
        }
        const string uninstall = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\FengJinDesktop_is1";
        foreach (RegistryView view in new[] { RegistryView.Registry32, RegistryView.Registry64 })
            yield return ReadRegistry(RegistryHive.CurrentUser, view, "Software\\FengJin\u684c\u9762", "InstallDir");
        foreach (RegistryHive hive in new[] { RegistryHive.CurrentUser, RegistryHive.LocalMachine })
            foreach (RegistryView view in new[] { RegistryView.Registry32, RegistryView.Registry64 })
                yield return ReadRegistry(hive, view, uninstall, "InstallLocation");
        string programs = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs");
        yield return Path.Combine(programs, "jinc\u684c\u9762");
        yield return Path.Combine(programs, "FengJin\u684c\u9762");
        yield return "D:\\APP\\FengJin\u684c\u9762";
    }
}

internal static class UnifiedInstaller
{
    const string Title = "jinc\u684c\u9762";
    private static Version Target { get { return Assembly.GetExecutingAssembly().GetName().Version; } }

    static string programPath;
    static bool Suitable(string root)
    {
        try {
            var drive = new DriveInfo(root);
            return drive.IsReady && drive.DriveType == DriveType.Fixed &&
                (drive.DriveFormat == "NTFS" || drive.DriveFormat == "ReFS");
        } catch (IOException) { return false; }
          catch (UnauthorizedAccessException) { return false; }
    }
    static string DefaultBase(string local)
    {
        if (Suitable(@"D:\")) return @"D:\jinc桌面";
        foreach (var drive in DriveInfo.GetDrives())
            if (!String.Equals(drive.Name, Path.GetPathRoot(local), StringComparison.OrdinalIgnoreCase)
                && Suitable(drive.Name)) return Path.Combine(drive.Name, "jinc桌面");
        return Path.Combine(local, "Programs", "jinc桌面");
    }
    static string ProgramDirectory(string input)
    {
        string raw = input.Trim();
        if (!System.Text.RegularExpressions.Regex.IsMatch(raw, @"^[A-Za-z]:\\") ||
            raw.IndexOfAny(new char[]{'"','*','?','<','>','|'}) >= 0 || raw.Substring(2).Contains(":"))
            throw new IOException("请选择本地磁盘上的完整安装目录。");
        string parent = Path.GetFullPath(raw).TrimEnd('\\');
        if (parent.Length <= 2) parent = Path.Combine(parent + "\\", "jinc桌面");
        if (parent.Length > 168 || !Suitable(Path.GetPathRoot(parent)) || File.Exists(parent))
            throw new IOException("请选择可用的本地 NTFS 或 ReFS 磁盘及较短路径。");
        string app = Path.Combine(parent, "Program");
        if (File.Exists(app) || Directory.Exists(app))
            throw new IOException("此处已有 Program 文件或目录，请选择新的安装位置，避免覆盖原文件。");
        if (File.Exists(Path.Combine(parent, "package-manifest.json")) || HasProfile(parent))
            throw new IOException("请不要将程序安装在已有程序或个人数据目录中。");
        return app;
    }
    static string selectedRoot = "";
    static string recoveryFrom = "", recoveryMode = "";
    static bool HasProfile(string root)
    {
        return !String.IsNullOrWhiteSpace(root) && File.Exists(Path.Combine(root, ".jinc-storage-v1"))
            && Directory.Exists(Path.Combine(root, "Profile"));
    }
    static void SetStorageEnvironment(ProcessStartInfo info)
    {
        info.EnvironmentVariables["JINC_SETUP_DATA"] = selectedRoot;
        info.EnvironmentVariables["JINC_SETUP_RECOVER_FROM"] = recoveryFrom;
        info.EnvironmentVariables["JINC_SETUP_RECOVER_MODE"] = recoveryMode;
    }
    internal static bool InstallIdle(string root)
    {
        string hash;
        using(var sha=System.Security.Cryptography.SHA256.Create())
            hash=BitConverter.ToString(sha.ComputeHash(System.Text.Encoding.UTF8.GetBytes(root.TrimEnd('\\').ToUpperInvariant()))).Replace("-","").Substring(0,16);
        using(var gate=new System.Threading.Mutex(false,@"Local\Personal.Jinc.Update.Install."+hash)){
            bool held=false;
            try{
                try{held=gate.WaitOne(1200);}
                catch(System.Threading.AbandonedMutexException){held=true;}
                return held;
            } finally { if(held)gate.ReleaseMutex(); }
        }
    }

    static string notificationLog;
    static int freshResult;
    static void RegisterNotifications(string work)
    {
        string dir=Path.Combine(work,"notification");
        string log=work.Replace(Path.GetFileName(work),"jinc-notify-"+Guid.NewGuid().ToString("N"))+".log";
        try {
            var start=new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe"),
                "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \""+Path.Combine(dir,"NotificationIdentity.ps1")+
                "\" -Action Enable -InstallDir \""+programPath+"\" -CertificateHash CERT_DIGEST -PackageHash MSIX_DIGEST");
            start.WorkingDirectory=dir;
            start.UseShellExecute=false;
            start.CreateNoWindow=true;
            start.RedirectStandardError=true;
            using(var registration=Process.Start(start)){
                var read=registration.StandardError.ReadToEndAsync();
                registration.WaitForExit();
                if(registration.ExitCode==0)return;
                throw new IOException("Windows PowerShell "+registration.ExitCode+Environment.NewLine+read.Result);
            }
        } catch(Exception ex) {
            notificationLog=log;
            try { File.WriteAllText(log,ex.Message,System.Text.Encoding.UTF8); }
            catch(Exception){notificationLog="";}
        }
    }
    static void InstallFresh(string work, Action<int> report)
    {
        ExtractPayload(work, report);
        report(21);
        string setup = Path.Combine(work, "setup.exe");
        using (var resource = Assembly.GetExecutingAssembly().GetManifestResourceStream("setup.exe"))
        using (var file = File.Create(setup)) resource.CopyTo(file);
        string log = work + ".log";
        var fresh = new ProcessStartInfo(setup) { UseShellExecute = false, WorkingDirectory = work,
            Arguments = "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LAUNCH=0 /TASKS=\"desktopicon\" /LOG=\"" + log + "\" /DIR=\"" + programPath + "\"" };
        fresh.EnvironmentVariables["JINC_SETUP_COMPACT"] = "1";
        fresh.EnvironmentVariables["JINC_FRESH_UI"] = "1";

        SetStorageEnvironment(fresh);
        using (var child = Process.Start(fresh))
        {
            int last=21;
            while(!child.WaitForExit(160))
            {
                try {
                    int n;
                    if (Int32.TryParse(File.ReadAllText(Path.Combine(work,"fresh-progress.txt")),out n) && n>last && n<100)
                        report(last=n);
                } catch(IOException) {} catch(UnauthorizedAccessException) {}
            }
            if (child.ExitCode != 0 || !File.Exists(Path.Combine(programPath,"Jinc.exe")))
                throw new IOException("安装未完成（代码 " + child.ExitCode + "）。请检查磁盘空间及写入权限。\n安装日志：" + log);
        }
        report(96);
        RegisterNotifications(work);
        try {File.Delete(log);} catch(IOException) {} catch(UnauthorizedAccessException) {}
    }

    static bool ChooseStorage(InstallDetection.Install existing, string work)
    {
        string old = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Jinc\Storage", "DataRoot", null) as string;
        string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        string current = old ?? Path.Combine(local, "Jinc");
        if (old == null && !Directory.Exists(current) && Directory.Exists(Path.Combine(local, "FengJin")))
            current = Path.Combine(local, "FengJin");
        bool repair = !String.IsNullOrEmpty(old) && !HasProfile(old);
        bool keep = !repair && (existing != null || old != null || Directory.Exists(current));
        string initialBase = DefaultBase(local);
        string suggestion = Path.Combine(initialBase, "JincData");
        using (var form = new Form())
        using (var browse = new FolderBrowserDialog())
        {
            form.Text = "jinc桌面 · 个人数据位置";
            form.Font = System.Drawing.SystemFonts.MessageBoxFont;
            form.AutoScaleMode = AutoScaleMode.Font;
            form.ClientSize = new System.Drawing.Size(570, 318);
            form.FormBorderStyle = FormBorderStyle.FixedDialog;
            form.StartPosition = FormStartPosition.CenterScreen;
            form.MaximizeBox = form.MinimizeBox = false;
            var heading = new Label { Text = "选择个人数据位置，程序安装目录另行设置。", AutoSize = true, Left = 20, Top = 16 };
            var same = new RadioButton { Text = "沿用当前位置", Left = 20, Top = 46, AutoSize = true, Enabled = keep, Checked = keep };
            var original = new TextBox { Text = current, ReadOnly = true, Left = 40, Top = 72, Width = 505 };
            var change = new RadioButton { Text = "自定义位置（自动创建 JincData 文件夹）", Left = 20, Top = 107, AutoSize = true, Checked = !keep };
            var path = new TextBox { Text = suggestion, Left = 40, Top = 134, Width = 402, Enabled = !keep };
            var pick = new Button { Text = "浏览…", Left = 452, Top = 132, Width = 92, Height = 28 };
            var note = new Label { Text = "建议使用非系统盘。设置、账号、插件、缓存、日志和更新将分类存放。\n迁移时会校验副本，并保留原目录。", Left = 21, Top = 170, Width = 532, Height = 44 };
            var ok = new Button { Text = "继续", Left = 342, Top = 267, Width = 96, Height = 32 };
            var cancel = new Button { Text = "取消", Left = 450, Top = 267, Width = 96, Height = 32, DialogResult = DialogResult.Cancel };
            var consent = new CheckBox { Text = "我同意随附的 Microsoft 运行库许可条款", Left = 21, Top = 221, AutoSize = true };
            var terms = new LinkLabel { Text = "查看许可条款", Left = 439, Top = 222, AutoSize = true };
            terms.LinkClicked += delegate {
                using (var viewer = new Form { Text = "jinc桌面 · 许可条款", StartPosition = FormStartPosition.CenterParent,
                    Size = new System.Drawing.Size(760, 560), MinimizeBox = false })
                using (var pages = new TabControl { Dock = DockStyle.Fill })
                {
                    string[] titles = { "说明", "Windows App SDK", "Windows SDK", "GNU AGPL" };
                    string[] ids = { "terms.info", "terms.appsdk", "terms.sdk", "terms.agpl" };
                    for (int i = 0; i < ids.Length; i++)
                    {
                        using (var reader = new StreamReader(Assembly.GetExecutingAssembly().GetManifestResourceStream(ids[i])))
                        {
                            var page = new TabPage(titles[i]);
                            page.Controls.Add(new TextBox { ReadOnly = true, Multiline = true, ScrollBars = ScrollBars.Vertical,
                                MaxLength = 0, Dock = DockStyle.Fill, Text = reader.ReadToEnd().Replace("\r\n", "\n").Replace("\n", "\r\n") });
                            pages.TabPages.Add(page);
                        }
                    }
                    var notice=new TabPage("通知授权说明");
                    notice.Controls.Add(new TextBox { ReadOnly=true, Multiline=true, Dock=DockStyle.Fill, ScrollBars=ScrollBars.Vertical,
                        Text="安装时会请求 Windows 管理员授权，为当前用户注册实时通知。注册期间临时信任本机证书，完成后移除临时信任，不加入根证书库。可在 Windows 授权提示中拒绝，其他桌面功能仍可用。\r\n\r\nCN=Jinc Desktop Notifications\r\nSHA-256：CERT_DIGEST" });
                    pages.TabPages.Add(notice);
                    viewer.Controls.Add(pages);
                    viewer.ShowDialog(form);
                }
            };
            ok.Enabled = false;
            consent.CheckedChanged += delegate { ok.Enabled = consent.Checked; };
            form.Controls.AddRange(new Control[] { heading,same,original,change,path,pick,note,consent,terms,ok,cancel });
            var launch = new CheckBox {Text="安装后启动 jinc桌面",AutoSize=true,Left=21,Top=353,Checked=true};
            bool running=false, done=false;
            form.FormClosing += delegate(object sender,FormClosingEventArgs e){if(running)e.Cancel=true;};
            var location = new TextBox { Text = initialBase, Left = 21, Top = 40, Width = 420 };
            if (existing == null)
            {
                form.Text = "安装 jinc桌面  " + Target.ToString(3);
                form.ClientSize = new System.Drawing.Size(570, 414);
                foreach (Control control in form.Controls) control.Top += 84;
                ok.Text = "安装";
                ok.Top=cancel.Top=346;
                form.Controls.Add(launch);
                var choose = new Button { Text = "浏览…", Left = 452, Top = 38, Width = 92, Height = 28 };
                var label = new Label { Text = "安装根目录（程序存放在 Program，数据默认存放在 JincData）", Left = 20, Top = 12, AutoSize = true };
                heading.Text = "个人数据位置（可单独指定）";
                change.Text = "使用下列数据位置";
                form.Controls.AddRange(new Control[] { label, location, choose });
                choose.Click += delegate {
                    browse.Description = "请选择安装根目录";
                    if (browse.ShowDialog(form) == DialogResult.OK) location.Text = browse.SelectedPath;
                };
                location.TextChanged += delegate {
                    string value = location.Text.Trim().TrimEnd('\\');
                    if (value.Length == 2 && value[1] == ':') value += @"\jinc桌面";
                    path.Text = value + @"\JincData";
                };
            }
            else heading.Text = "程序原位升级，个人数据可沿用原位置或另行迁移。";
            if (repair)
            {
                heading.Text = "原数据位置不可用，请检查盘符和目录权限。";
                same.Text = "原位置（接回数据盘后可重新运行安装包）";
                change.Text = "重新选择数据位置";
                path.Text = "";
                note.Text = "优先选择原有的 JincData 文件夹，可继续使用其中的设置。\n若选择空的上级目录，将新建 JincData，旧数据不会自动迁移。";
            }
            form.AcceptButton = ok;
            form.CancelButton = cancel;
            change.CheckedChanged += delegate { path.Enabled = change.Checked; };
            pick.Click += delegate {
                browse.Description = "选择用于保存 JincData 的本地目录";
                if (browse.ShowDialog(form) == DialogResult.OK) {
                    change.Checked = true;
                    path.Text = browse.SelectedPath.EndsWith(@"\JincData", StringComparison.OrdinalIgnoreCase) ? browse.SelectedPath : Path.Combine(browse.SelectedPath, "JincData");
                }
            };
            ok.Click += delegate {
                if(running)return;
                if(done){
                    if(launch.Checked && freshResult==0){
                        try {Process.Start(new ProcessStartInfo(Path.Combine(programPath,"Jinc.exe")){WorkingDirectory=programPath,UseShellExecute=true});}
                        catch(Exception ex){MessageBox.Show(form,ex.Message,Title);}
                    }
                    form.DialogResult=DialogResult.OK;
                    return;
                }
                try {
                    if (existing == null) programPath = ProgramDirectory(location.Text);
                    selectedRoot = old ?? "";
                    recoveryFrom = recoveryMode = "";
                    if (change.Checked) {
                        string raw = path.Text.Trim().TrimEnd('\\');
                        if (!System.Text.RegularExpressions.Regex.IsMatch(raw + "\\", @"^[A-Za-z]:\\") ||
                            raw.IndexOfAny(new char[]{'"','*','?','<','>','|'}) >= 0 || raw.Substring(2).Contains(":"))
                            throw new IOException("请选择本地磁盘上的绝对路径。");
                        string full = Path.GetFullPath(raw.EndsWith(@"\JincData", StringComparison.OrdinalIgnoreCase) ? raw : Path.Combine(raw + "\\","JincData"));
                        var disk = new DriveInfo(Path.GetPathRoot(full));
                        if (disk.DriveType != DriveType.Fixed || (disk.DriveFormat != "NTFS" && disk.DriveFormat != "ReFS") || full.Length > 180)
                            throw new IOException("请选择本地 NTFS 或 ReFS 固定磁盘上的较短路径。");
                        if (repair) {
                            if (HasProfile(old))
                                throw new IOException("原数据位置已恢复，请重新运行安装包并沿用原位置。");
                            bool relink = HasProfile(full);
                            if (!relink && (Directory.Exists(full) || File.Exists(full) || String.Equals(full, old, StringComparison.OrdinalIgnoreCase)))
                                throw new IOException("该位置缺少数据标记或 Profile 目录。请保留原文件，选择完整的 JincData 或其他新位置。");
                            string prompt = relink ? "重新关联以下目录，使用其中的设置、账号和插件？" :
                                "在以下位置新建空白数据目录？\n原设置、账号和插件不会迁移。若需要保留原配置，请选“否”并找回原目录。";
                            if (MessageBox.Show(form, prompt + "\n\n" + full, Title, MessageBoxButtons.YesNo,
                                MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2) != DialogResult.Yes) return;
                            recoveryFrom = old;
                            recoveryMode = relink ? "link" : "new";
                        }
                        else if ((File.Exists(full) || Directory.Exists(full)) && !String.Equals(full,old,StringComparison.OrdinalIgnoreCase))
                            throw new IOException("目标已存在，请选择新的位置，避免覆盖原数据。");
                        if (existing != null && (full + "\\").StartsWith(existing.Root + "\\",StringComparison.OrdinalIgnoreCase))
                            throw new IOException("请将个人数据放在程序目录以外。");
                        path.Text=full;
                        selectedRoot = full;
                    }
                    if(existing!=null){form.DialogResult=DialogResult.OK;return;}
                    string app=programPath+"\\", data=selectedRoot.TrimEnd('\\')+"\\";
                    if(selectedRoot.Length>0 && (app.StartsWith(data,StringComparison.OrdinalIgnoreCase)||data.StartsWith(app,StringComparison.OrdinalIgnoreCase)))
                        throw new IOException("请将程序与个人数据放在两个独立目录。");
                    running=true;
                    foreach(Control c in form.Controls)c.Enabled=false;
                    cancel.Visible=false;
                    launch.Visible=false;
                    ok.Visible=false;
                    var bar=new ProgressBar{Left=21,Top=346,Width=524,Height=12};
                    var status=new Label{Left=21,Top=365,Width=522,Height=36,Text="正在准备安装…"};
                    form.Controls.AddRange(new Control[]{bar,status});
                    var worker=new System.ComponentModel.BackgroundWorker{WorkerReportsProgress=true};
                    worker.DoWork+=delegate {InstallFresh(work,worker.ReportProgress);};
                    worker.ProgressChanged+=delegate(object sender,System.ComponentModel.ProgressChangedEventArgs e){
                        int n=Math.Min(99,e.ProgressPercentage);
                        bar.Value=Math.Max(bar.Value,n);
                        status.Text=(n<21?"正在解压并校验文件":n<77?"正在安装程序":n<86?"正在整理运行库":n<94?"正在准备个人数据":n<96?"正在完成安装":"正在配置通知，请确认 Windows 授权") + "   "+n+"%";
                    };
                    worker.RunWorkerCompleted+=delegate(object sender,System.ComponentModel.RunWorkerCompletedEventArgs e){
                        running=false;done=true;
                        freshResult=e.Error==null?0:1;
                        bar.Visible=false;
                        ok.Visible=true;ok.Enabled=true;ok.Left=450;
                        ok.Text=freshResult==0?"完成":"关闭";
                        status.SetBounds(21,340,420,66);
                        if(e.Error!=null)status.Text=e.Error.Message;
                        else{
                            status.Text=notificationLog==null?"安装完成  100%":"安装完成，通知配置失败。";
                            if(!String.IsNullOrEmpty(notificationLog)){
                                var details=new LinkLabel{Text="查看通知日志",AutoSize=true,Left=245,Top=340};
                                details.LinkClicked+=delegate{try{Process.Start("notepad.exe","\""+notificationLog+"\"");}catch(Exception ex){MessageBox.Show(form,ex.Message);}};
                                form.Controls.Add(details);details.BringToFront();
                            }
                            launch.Top=374;launch.Enabled=true;launch.Visible=true;launch.BringToFront();
                        }
                        form.AcceptButton=ok;
                        ok.Focus();
                        worker.Dispose();
                    };
                    worker.RunWorkerAsync();
                }
                catch (Exception e) { MessageBox.Show(form,e.Message,Title); }
            };
            return form.ShowDialog() == DialogResult.OK;
        }
    }

    internal static void Repair(string root)
    {
        string temp = Path.Combine(Path.GetTempPath(), "jinc-repair-" + Guid.NewGuid().ToString("N") + ".ps1");
        using (var input = Assembly.GetExecutingAssembly().GetManifestResourceStream("RepairInterrupted.ps1"))
        using (var output = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            input.CopyTo(output);
        try
        {
            string shell = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            var start = new ProcessStartInfo(shell, "-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File \"" + temp + "\" -InstallDirectory \"" + root + "\"");
            start.UseShellExecute = false;
            start.CreateNoWindow = true;
            start.RedirectStandardError = true;
            using (var child = Process.Start(start))
            {
                string detail = child.StandardError.ReadToEnd();
                child.WaitForExit();
                if (child.ExitCode != 0 || File.Exists(Path.Combine(root, ".jinc-transition")))
                    throw new InvalidOperationException("恢复未完成，请关闭桌面和设置，检查数据盘后重试。请保留原目录和备份。\n" + "PowerShell " + child.ExitCode + " (0x" + child.ExitCode.ToString("X8") + ")\n" + detail);
            }
        }
        finally { File.Delete(temp); }
    }

    [STAThread]
    private static int Main(string[] args)
    {
        string work = null;
        bool created = false;
        try
        {
            if (args.Length == 0)
            {
                foreach (string candidate in InstallDetection.Candidates())
                {
                    if (String.IsNullOrWhiteSpace(candidate)) continue;
                    string root = Path.GetFullPath(Environment.ExpandEnvironmentVariables(candidate.Trim().Trim('"'))).TrimEnd('\\');
                    if (!File.Exists(Path.Combine(root, ".jinc-transition"))) continue;
                    if (MessageBox.Show("发现未完成的升级，请先退出桌面和设置。\n" + root +
                        "\n\n是否校验备份并恢复原程序，再继续安装？", Title, MessageBoxButtons.YesNo,
                        MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2) != DialogResult.Yes) return 0;
                    using (var progress = new UpgradeProgress(Target.ToString(3), true))
                    {
                        progress.Run(delegate(Action<int> report) { Repair(root); }, true);
                    }
                }
            }
            var existing = InstallDetection.Detect(InstallDetection.Candidates(), Target, args.Length == 0);
            if (args.Length == 1 && args[0] == "--detect-only")
            {
                Console.WriteLine(existing == null ? "fresh" : "upgrade: " + existing.Version + " " + existing.Root);
                return existing == null ? 10 : 11;
            }
            if (args.Length != 0) throw new ArgumentException("Unsupported arguments.");
            string version = Target.ToString(3);
            bool downgrade = existing != null && existing.Version > Target;
            if (existing != null)
            {
                while (!InstallIdle(existing.Root))
                {
                    if(MessageBox.Show("安装目录仍被另一个更新或卸载进程占用。\n"+existing.Root+
                        "\n\n请先结束之前的安装或卸载窗口，再点“重试”。如果一直没有响应，请保存工作，重启电脑后直接运行本包修复，无需先卸载。",
                        Title,MessageBoxButtons.RetryCancel,MessageBoxIcon.Warning,MessageBoxDefaultButton.Button2)!=DialogResult.Retry)return 0;
                }
                string prompt = "已安装 jinc桌面 " + existing.Version.ToString(3) + "\n" + existing.Root + "\n\n" +
                    (downgrade ? "确认回装到较早版本 " + version + "？\n较新版本的设置或插件可能不兼容，请先备份个人数据。" :
                     existing.Version == Target ? "确认原位修复当前版本及卸载组件？无需先卸载。" : "确认升级到 " + version + "？") +
                    "\n\n保留个人设置和桌面布局。安装失败时尝试恢复原程序。";
                if (MessageBox.Show(prompt, Title, MessageBoxButtons.YesNo,
                    downgrade ? MessageBoxIcon.Warning : MessageBoxIcon.Question,
                    MessageBoxDefaultButton.Button2) != DialogResult.Yes) return 0;
            }

            Application.EnableVisualStyles();
            work = Path.Combine(Path.GetTempPath(), "jinc-unified-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(work);
            created = true;
            if (!ChooseStorage(existing, work)) return 0;
            if (existing == null) return freshResult;
            bool notifications=true;
            using (var dialog = new UpgradeProgress(version, existing.Version >= Target, Path.Combine(work, "notification-warning.txt")))
                dialog.Run(delegate(Action<int> report) { Upgrade(work, existing.Root, notifications, report, downgrade ? existing.Version : null); });
            return 0;
        }
        catch (Exception e)
        {
            if (args.Length == 1 && args[0] == "--detect-only") { Console.Error.WriteLine(e.Message); return 12; }
            MessageBox.Show(e.Message, Title, MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
        finally
        {
            if (created && work != null &&
                String.Equals(Path.GetDirectoryName(Path.GetFullPath(work)), Path.GetFullPath(Path.GetTempPath()).TrimEnd('\\'), StringComparison.OrdinalIgnoreCase) &&
                Path.GetFileName(work).StartsWith("jinc-unified-", StringComparison.Ordinal))
                for (int attempt = 0; attempt < 5; ++attempt)
                {
                    try { Directory.Delete(work, true); break; }
                    catch (DirectoryNotFoundException) { break; }
                    catch (IOException) { }
                    catch (UnauthorizedAccessException) { break; }
                    System.Threading.Thread.Sleep(60 << attempt);
                }
        }
    }

    internal static bool TryProgress(string line, out int percent)
    {
        percent = 0;
        const string prefix = "JINC_PROGRESS:";
        return line.StartsWith(prefix, StringComparison.Ordinal) &&
            int.TryParse(line.Substring(prefix.Length), out percent) &&
            (percent == -1 || (percent >= 20 && percent <= 99));
    }

    private static void Upgrade(string work, string install, bool notifications, Action<int> report, Version approvedVersion)
    {
        ExtractPayload(work, report);
        RunUpgrade(work, install, notifications, report, approvedVersion);
    }

    // Cabinet entries use generated ASCII names. The embedded index supplies
    // the exact UTF-8 destination paths and hashes from the verified ZIP.
    private static void ExpandCabinet(string work, Action<int> report, Stream cabinet)
    {
        string temp = Path.Combine(work, "cab-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(temp);
        string file = Path.Combine(temp, "payload.cab");
        using (var output = new FileStream(file, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            cabinet.CopyTo(output);
        report(2);
        var start = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "expand.exe"), "-F:* payload.cab .");
        start.WorkingDirectory = temp;
        start.UseShellExecute = false;
        start.CreateNoWindow = true;
        start.RedirectStandardOutput = true;
        using (var proc = Process.Start(start))
        {
            int lines = 0;
            while (proc.StandardOutput.ReadLine() != null)
                if (++lines % 50 == 0 && lines <= 500) report(2 + lines / 50);
            proc.WaitForExit();
            if (proc.ExitCode != 0) throw new InvalidDataException("安装文件解压失败，错误码 " + proc.ExitCode);
        }
        report(14);
        File.Delete(file);
        string[] entries;
        using (var index = new StreamReader(Assembly.GetExecutingAssembly().GetManifestResourceStream("data.index")))
            entries = index.ReadToEnd().Split(new char[] { '\n' }, StringSplitOptions.RemoveEmptyEntries);
        if (entries.Length == 0) throw new InvalidDataException("安装清单为空。");
        int last = 14;
        using (var hash = System.Security.Cryptography.SHA256.Create())
        for (int i = 0; i < entries.Length; ++i)
        {
            string[] row = entries[i].TrimEnd('\r').Split('\t');
            if (row.Length != 2 || row[1].Contains(":") || Path.IsPathRooted(row[1]))
                throw new InvalidDataException("安装清单无效。");
            string output = Path.GetFullPath(Path.Combine(work, row[1]));
            if (!output.StartsWith(work + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Unsafe archive path.");
            string source = Path.Combine(temp, "p" + i.ToString("D5", System.Globalization.CultureInfo.InvariantCulture));
            using (var input = File.OpenRead(source))
                if (!String.Equals(BitConverter.ToString(hash.ComputeHash(input)).Replace("-", ""), row[0], StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("安装文件校验失败 " + row[1]);
            Directory.CreateDirectory(Path.GetDirectoryName(output));
            File.Move(source, output);
            int percent = 14 + 6 * (i + 1) / entries.Length;
            if (percent > last) report(last = percent);
        }
        Directory.Delete(temp);
    }

    private static void ExtractPayload(string work, Action<int> report)
    {
        using (var cab = Assembly.GetExecutingAssembly().GetManifestResourceStream("data.cab"))
        {
            if (cab != null) { ExpandCabinet(work, report, cab); return; }
        }
        using (var resource = Assembly.GetExecutingAssembly().GetManifestResourceStream("update.zip"))
        using (var zip = new ZipArchive(resource, ZipArchiveMode.Read))
        {
            long total = 0, done = 0;
            foreach (var entry in zip.Entries) total += entry.Length;
            int last = 0;
            foreach (var item in zip.Entries)
            {
                string output = Path.GetFullPath(Path.Combine(work, item.FullName));
                if (!output.StartsWith(work + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase)) throw new InvalidDataException("Unsafe archive path.");
                if (String.IsNullOrEmpty(item.Name)) { Directory.CreateDirectory(output); continue; }
                Directory.CreateDirectory(Path.GetDirectoryName(output));
                item.ExtractToFile(output, false);
                done += item.Length;
                int percent = (int)(20 * done / Math.Max(1L, total));
                if (percent > last) report(last = percent);
            }
        }
    }

    private static void RunUpgrade(string work, string install, bool notifications, Action<int> report, Version approvedVersion)
    {
        var ps = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        var start = new ProcessStartInfo(ps, "-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File \"" + Path.Combine(work, "ApplyLocalUpdate.ps1") + "\" -InstallDirectory \"" + install + "\"" + (notifications ? " -EnableNotifications" : ""));
        if (approvedVersion != null) start.Arguments += " -ConfirmedFrom " + approvedVersion.ToString(3);
        start.UseShellExecute = false; start.CreateNoWindow = true; start.WorkingDirectory = work;
        start.RedirectStandardOutput = true;
        start.EnvironmentVariables["JINC_SETUP_COMPACT"] = "1";
        SetStorageEnvironment(start);
        start.EnvironmentVariables["JINC_INSTALL_PROGRESS"] = "1";
        using (var child = Process.Start(start))
        {
            // A restarted app may inherit stdout. Completion depends on the
            // updater exiting, not on all its descendants closing the pipe.
            while (true)
            {
                var read = child.StandardOutput.ReadLineAsync();
                while (!read.Wait(200) && !child.HasExited) { }
                if (!read.IsCompleted || read.Result == null) break;
                int percent;
                if (TryProgress(read.Result, out percent)) report(percent);
            }
            child.WaitForExit();
            if (child.ExitCode != 0)
            {
                var failure = Path.Combine(work, "failure.txt");
                throw new InvalidOperationException(File.Exists(failure) ? File.ReadAllText(failure) : "Upgrade error: " + child.ExitCode);
            }
        }
    }
}

internal sealed class UpgradeProgress : Form
{
    readonly Label stage = new Label();
    readonly Label amount = new Label();
    readonly Label note = new Label();
    readonly ProgressBar bar = new ProgressBar();
    bool finished, rollingBack;

    readonly Button done = new Button();
    readonly string warningPath;

    internal UpgradeProgress(string version, bool repair, string warningPath = null)
    {
        Text = "jinc\u684c\u9762  " + version + (repair ? "  \u91cd\u65b0\u5b89\u88c5" : "  \u5347\u7ea7");
        AutoScaleDimensions = new System.Drawing.SizeF(96F, 96F);
        AutoScaleMode = AutoScaleMode.Dpi;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        StartPosition = FormStartPosition.CenterScreen;
        ControlBox = false;
        this.warningPath = warningPath;
        done.SetBounds(326, 92, 90, 32);
        done.Text = "\u5b8c\u6210";
        done.Visible = false;
        done.Click += delegate { Close(); };
        ClientSize = new System.Drawing.Size(440, 144);
        Icon = System.Drawing.Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        stage.SetBounds(24, 24, 310, 26);
        amount.SetBounds(336, 24, 80, 26);
        amount.TextAlign = System.Drawing.ContentAlignment.TopRight;
        bar.SetBounds(24, 57, 392, 18);
        bar.Style = ProgressBarStyle.Continuous;
        note.SetBounds(24, 94, 392, 42);
        note.ForeColor = System.Drawing.SystemColors.GrayText;
        note.Text = "\u8bf7\u52ff\u5173\u95ed\u7535\u8111\u6216\u624b\u52a8\u542f\u52a8 jinc\u684c\u9762\u3002";
        Controls.AddRange(new Control[] { stage, amount, bar, note, done });
        FormClosing += delegate(object sender, FormClosingEventArgs e) {
            if (!finished && e.CloseReason == CloseReason.UserClosing) e.Cancel = true;
        };
        Display(0);
    }

    internal static string Caption(int p)
    {
        if (p < 0) return "\u6b63\u5728\u6062\u590d\u539f\u7248\u672c\u548c\u8bbe\u7f6e";
        if (p < 20) return "\u6b63\u5728\u89e3\u538b\u5b89\u88c5\u5305";
        if (p < 35) return "\u6b63\u5728\u6821\u9a8c\u5b89\u88c5\u6587\u4ef6";
        if (p < 36) return "\u6b63\u5728\u7b49\u5f85\u8bbe\u7f6e\u4e2d\u5fc3\u5173\u95ed";
        if (p < 46) return "\u6b63\u5728\u590d\u6838\u66f4\u65b0\u5305";
        if (p < 52) return "\u6b63\u5728\u68c0\u67e5\u73b0\u6709\u6587\u4ef6";
        if (p < 65) return "\u6b63\u5728\u51c6\u5907\u65b0\u7248\u6587\u4ef6";
        if (p < 68) return "\u6b63\u5728\u5173\u95ed jinc\u684c\u9762";
        if (p < 78) return "\u6b63\u5728\u5907\u4efd\u539f\u7248\u672c";
        if (p < 90) return "\u6b63\u5728\u5b89\u88c5\u7a0b\u5e8f\u6587\u4ef6";
        if (p == 91) return "正在压缩并校验设置运行库";
        if (p < 92) return "\u6b63\u5728\u68c0\u67e5\u548c\u8fc1\u79fb\u4e2a\u4eba\u8bbe\u7f6e";
        if (p < 95) return "\u6b63\u5728\u542f\u52a8\u5e76\u9a8c\u8bc1\u684c\u9762";
        if (p < 97) return "\u6b63\u5728\u9a8c\u8bc1\u8bbe\u7f6e\u4e2d\u5fc3";
        if (p < 99) return "\u6b63\u5728\u5b8c\u6210\u5b89\u88c5";
        if (p < 100) return "\u6b63\u5728\u6ce8\u518c Windows \u901a\u77e5";
        return "\u5b89\u88c5\u5b8c\u6210";
    }

    internal void Display(int p)
    {
        if (rollingBack || finished || (p >= 0 && p < bar.Value)) return;
        stage.Text = Caption(p);
        if (p < 0)
        {
            rollingBack = true;
            bar.Style = ProgressBarStyle.Marquee;
            amount.Text = "";
            note.Text = "\u5b89\u88c5\u672a\u6210\u529f\uff0c\u8bf7\u7b49\u5f85\u56de\u6eda\u7ed3\u675f\u3002";
            return;
        }
        bar.Value = p;
        amount.Text = p + "%";
        if (p == 99) note.Text = "\u5982\u679c Windows \u5f39\u51fa\u6388\u6743\u63d0\u793a\uff0c\u8bf7\u6309\u9700\u9009\u62e9\u3002";
        if (p == 100) note.Text = "";
    }

    internal void Run(Action<Action<int>> install, bool recovering = false)
    {
        if (recovering)
        {
            stage.Text = "正在校验并恢复原程序";
            bar.Style = ProgressBarStyle.Marquee;
        }
        Exception failure = null;
        using (var worker = new System.ComponentModel.BackgroundWorker())
        {
            worker.WorkerReportsProgress = true;
            worker.DoWork += delegate { install(worker.ReportProgress); };
            worker.ProgressChanged += delegate(object sender, System.ComponentModel.ProgressChangedEventArgs e) { Display(e.ProgressPercentage); };
            worker.RunWorkerCompleted += delegate(object sender, System.ComponentModel.RunWorkerCompletedEventArgs e) {
                failure = e.Error;
                if (recovering) { finished = true; Close(); return; }
                if (failure == null && !rollingBack) Display(100);
                if (rollingBack && failure == null) failure = new InvalidOperationException("Update rolled back.");
                finished = true;
                if (failure != null) { Close(); return; }
                if (File.Exists(warningPath))
                {
                    try { note.Text = File.ReadAllText(warningPath); }
                    catch (IOException) { note.Text = "Windows \u901a\u77e5\u914d\u7f6e\u672a\u5b8c\u6210"; }
                    note.Height = Math.Max(note.Height, note.GetPreferredSize(new System.Drawing.Size(note.Width, 0)).Height);
                    done.Top = note.Bottom + 8;
                    ClientSize = new System.Drawing.Size(ClientSize.Width, done.Bottom + 18);
                }
                else note.Visible = false;
                done.Visible = true;
                AcceptButton = done;
                done.Focus();
            };
            Shown += delegate { worker.RunWorkerAsync(); };
            ShowDialog();
        }
        if (failure != null) throw failure;
    }
}
