using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.VisualBasic.FileIO;

namespace Jinc.Settings;

internal sealed record CleanupItem(string Path, string Group, long Bytes, string Stamp, bool Sensitive, bool Automatic);

internal sealed class StorageCleanup(string install, string profile, string local, string temp, DateTime now)
{
    private static readonly StringComparer Names = StringComparer.OrdinalIgnoreCase;
    private readonly string? _custom = new DirectoryInfo(profile).Parent is { } parent &&
        Names.Equals(Path.GetFileName(profile), "Profile") && File.Exists(Path.Combine(parent.FullName, ".jinc-storage-v1")) ? parent.FullName : null;
    internal string Root => _custom ?? profile;
    internal string Install => install;
    internal int Skipped { get; private set; }
    private string Plugins => Path.Combine(Root, _custom == null ? "PluginCenter" : "Plugins");
    private static bool Under(string path, string root) => Names.Equals(path, root) ||
        path.StartsWith(Path.TrimEndingDirectorySeparator(root) + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);

    private static bool Safe(string path)
    {
        if (!Path.IsPathFullyQualified(path) || new Uri(path).IsUnc) return false;
        for (string? part = path; part != null; part = Path.GetDirectoryName(part))
            if ((File.GetAttributes(part) & FileAttributes.ReparsePoint) != 0) return false;
        return true;
    }

    private static bool Matches(string name, string pattern) =>
        Regex.IsMatch(name, pattern, RegexOptions.IgnoreCase | RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));

    private static string[] Children(string dir)
    {
        if (!Directory.Exists(dir) || !Safe(dir)) return [];
        return Directory.GetFileSystemEntries(dir);
    }

    private static bool BatteryFiles(string path) => Children(path).All(x => File.Exists(x) &&
        Matches(Path.GetFileName(x), @"^(LICENSE|README\.md|TRADEMARK\.md|Jinc\.Battery-source\.zip|Jinc\.Battery\.exe(\.sig)?)$"));

    private static (long Bytes, DateTime Latest, string Stamp) Inspect(string path)
    {
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        long bytes = 0;
        var last = DateTime.MinValue;
        int count = 0;
        void Walk(string entry, int depth)
        {
            if (++count > 50000 || depth > 48 || (File.GetAttributes(entry) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("Unsafe or oversized tree");
            bool directory = Directory.Exists(entry);
            long size = directory ? 0 : new FileInfo(entry).Length;
            var changed = File.GetLastWriteTimeUtc(entry);
            if (last < changed) last = changed;
            bytes += size;
            hash.AppendData(Encoding.UTF8.GetBytes($"{entry}\0{size}\0{changed.Ticks}\0"));
            if (directory)
                foreach (string child in Directory.GetFileSystemEntries(entry).Order(Names)) Walk(child, depth + 1);
        }
        Walk(path, 0);
        return (bytes, last, Convert.ToHexString(hash.GetHashAndReset()));
    }

    internal List<CleanupItem> Scan(bool automaticOnly = false)
    {
        var list = new List<CleanupItem>();
        if (File.Exists(Path.Combine(install, ".jinc-transition"))) return list;
        Skipped = 0;
        void Try(Action action)
        {
            try { action(); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException or FormatException) { Skipped++; }
        }
        void Candidate(string path, string group, double days, bool sensitive = false, bool automatic = false)
        {
            if (automaticOnly && !automatic) return;
            path = Path.GetFullPath(path);
            if (Under(install, path) || Under(path, install) || Under(Root, path) || (!automatic && Under(path, Root) && group != "插件卸载残留")) return;
            if (!Safe(path) || list.Any(x => Under(path, x.Path) || Under(x.Path, path))) return;
            var (bytes, latest, stamp) = Inspect(path);
            if (latest > now.AddDays(-days)) return;
            list.Add(new(path, group, bytes, stamp, sensitive, automatic));
        }
        void Each(string dir, Action<string, string> visit) => Try(() =>
        {
            foreach (string file in Children(dir)) Try(() => visit(file, Path.GetFileName(file)));
        });
        var dumps = new List<FileInfo>();
        var archives = new List<FileInfo>();
        Each(Path.Combine(Root, "Logs"), (path, name) =>
        {
            if (!File.Exists(path) || !Safe(path)) return;
            if (Matches(name, @"^crash-\d{8}-\d{6}-\d+\.dmp$")) dumps.Add(new FileInfo(path));
            else if (Matches(name, @"^(core|settings)[._-]\d+\.log$")) archives.Add(new FileInfo(path));
        });
        void Retain(List<FileInfo> files, long limit, int count)
        {
            long total = 0;
            int kept = 0;
            foreach (var file in files.OrderByDescending(f => f.LastWriteTimeUtc).ThenBy(f => f.Name, Names))
            {
                total += file.Length;
                bool excess = ++kept > count || total > limit;
                Candidate(file.FullName, excess ? "超出保留上限的诊断文件" : "过期日志和崩溃记录", excess ? 1 : 30, automatic: true);
            }
        }
        Retain(dumps, 128L * 1024 * 1024, 3);
        Retain(archives, 32L * 1024 * 1024, int.MaxValue);
        Each(_custom == null ? profile : Path.Combine(Root, "Cache"), (path, name) =>
        {
            if (File.Exists(path) && Matches(name, @"^(weather\.json|start_layout_cache\.txt)$"))
                Candidate(path, "过期缓存", 14, automatic: true);
        });
        Each(Plugins, (path, name) =>
        {
            if (!Directory.Exists(path)) return;
            if (Matches(name, @"^Battery[0-9a-f]{32}\.old$") && BatteryFiles(path) &&
                (File.Exists(Path.Combine(Plugins, "Battery", "Jinc.Battery.exe")) || File.Exists(Path.Combine(Plugins, "Battery.removed"))))
            {
                Candidate(path, "插件历史版本", automaticOnly ? 7 : 1d / 24, automatic: true);
            }
            if (Names.Equals(name, "Battery") && File.Exists(Path.Combine(Plugins, "Battery.removed")) &&
                !File.Exists(Path.Combine(path, "Jinc.Battery.exe")) && BatteryFiles(path))
            {
                Candidate(path, "插件卸载残留", 1d / 24);
            }
        });
        if (automaticOnly) return list;
        Each(temp, (path, name) =>
        {
            if (!Directory.Exists(path)) return;
            if (Matches(name, @"^jinc-unified-[a-f0-9]{32}$") && File.Exists(Path.Combine(path, "ApplyLocalUpdate.ps1")) &&
                File.Exists(Path.Combine(path, "payload", "package-manifest.json")) && File.Exists(Path.Combine(path, "result.json")))
            {
                Candidate(path, "历史安装临时文件", 1d / 24);
            }
            if (Matches(name, @"^jinc-(market|new)-[a-z0-9]{8}\.[a-z0-9]{3}$") && Children(path).Any(x => x.EndsWith(".jincplugin", StringComparison.OrdinalIgnoreCase)))
                Candidate(path, "插件测试临时文件", 1d / 24);
        });
        Each(Path.GetDirectoryName(install)!, (path, name) =>
        {
            if (!Directory.Exists(path)) return;
            string prefix = @"^(jinc桌面|FengJin桌面|Vitro|" + Regex.Escape(Path.GetFileName(install)) + @")\.";
            bool manifest = File.Exists(Path.Combine(path, "package-manifest.json"));
            if (Matches(name, prefix + @"previous-[0-9a-f]{32}$") && manifest)
                Candidate(path, "历史回滚备份", 1, true);
            if (Matches(name, prefix + @"update-[0-9a-f]{32}$") && (manifest || Children(path).Length == 0))
                Candidate(path, "旧升级暂存目录", 1, true);
        });
        foreach (string name in new[] { "FengJin", "Jinc" })
        {
            string path = Path.Combine(local, name);
            Try(() =>
            {
                if (Directory.Exists(path) && !Under(path, Root) && !Under(Root, path) &&
                    File.Exists(Path.Combine(path, "settings.json")) && File.Exists(Path.Combine(profile, "settings.json")))
                {
                    Candidate(path, "旧版个人数据", 0, true);
                }
            });
        }
        return list;
    }

    internal int Maintain(bool force = false)
    {
        if (File.Exists(Path.Combine(install, ".jinc-transition")) || !Safe(Root)) return 0;
        // Only schedule recurring maintenance in a marked, migrated data folder.
        if (_custom == null) return force ? Clean(Scan(true), true) : 0;
        string cache = Path.Combine(Root, "Cache");
        if (!Directory.Exists(cache) || !Safe(cache)) return 0;
        string stamp = Path.Combine(cache, ".jinc-maintenance");
        if (File.Exists(stamp) && !Safe(stamp)) return 0;
        using var gate = new FileStream(stamp, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        if (gate.Length == sizeof(long) && !force)
        {
            Span<byte> bytes = stackalloc byte[sizeof(long)];
            gate.ReadExactly(bytes);
            long last = BitConverter.ToInt64(bytes);
            if (last <= now.Ticks && last > now.AddDays(-1).Ticks) return 0;
        }
        if (gate.Length is not (0 or sizeof(long))) return 0;
        var expired = Scan(true);
        int count = expired.Count == 0 ? 0 : Clean(expired, true);
        gate.Position = 0;
        gate.Write(BitConverter.GetBytes(now.Ticks));
        return count;
    }

    internal int Clean(IEnumerable<CleanupItem> requested, bool automatic = false)
    {
        var live = Scan(automatic).ToHashSet();
        int done = 0;
        foreach (var item in requested)
        {
            if (!live.Contains(item) || (automatic && (!item.Automatic || item.Sensitive))) continue;
            try
            {
                if (!Safe(item.Path) || Inspect(item.Path).Stamp != item.Stamp) continue;
                if (automatic)
                {
                    if (Directory.Exists(item.Path))
                    {
                        if (!BatteryFiles(item.Path)) continue;
                        foreach (string file in Children(item.Path)) File.Delete(file);
                        Directory.Delete(item.Path, false);
                    }
                    else { File.Delete(item.Path); }
                }
                else if (Directory.Exists(item.Path))
                {
                    FileSystem.DeleteDirectory(item.Path, UIOption.AllDialogs, RecycleOption.SendToRecycleBin, UICancelOption.ThrowException);
                }
                else
                {
                    FileSystem.DeleteFile(item.Path, UIOption.AllDialogs, RecycleOption.SendToRecycleBin, UICancelOption.ThrowException);
                }
                done++;
            }
            catch (OperationCanceledException) { break; }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException) { }
        }
        return done;
    }
}
