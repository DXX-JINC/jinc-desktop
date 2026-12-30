using System.Diagnostics;
using System.Security.Cryptography;
using System.Text.Json;

namespace Jinc.Settings;

internal sealed record DesktopFeed(Version Version, string Root, string Digest, long Size, string Notes)
{
    internal const string GitHub = "https://github.com/DXX-JINC/jinc-desktop/releases/latest/download";
    internal const string Manifest = "jinc-update.json";
    private const long Limit = 512L * 1024 * 1024;
    private static readonly HttpClient Client = new(new HttpClientHandler { MaxAutomaticRedirections = 5 });
    internal string Name => $"jinc-{Version}-win-x64.exe";

    internal static string ValidateRoot(string value)
    {
        string path = value.Trim();
        if (path.Any(char.IsControl) || path.Length > 1024) throw new InvalidDataException("更新源格式错误。");
        if (Uri.TryCreate(path, UriKind.Absolute, out var uri) && uri.Scheme == Uri.UriSchemeHttps
            && uri.UserInfo.Length == 0 && uri.Query.Length == 0 && uri.Fragment.Length == 0)
        {
            return uri.AbsoluteUri.TrimEnd('/');
        }
        if (path.StartsWith(@"\\", StringComparison.Ordinal) && !path.StartsWith(@"\\.", StringComparison.Ordinal)
            && !path.StartsWith(@"\\?", StringComparison.Ordinal) && !path.Contains('/') && !path.Contains(':')
            && path.TrimEnd('\\').Split('\\').Skip(2).Count() >= 2
            && path.TrimEnd('\\').Split('\\').Skip(2).All(x => !string.IsNullOrWhiteSpace(x) && x is not "." and not ".."))
        {
            return path.TrimEnd('\\');
        }
        throw new InvalidDataException("请输入 HTTPS 目录或完整的 NAS 共享目录。");
    }

    internal static DesktopFeed Parse(string root, byte[] bytes, RSA key)
    {
        if (bytes.Length > 65536) throw new InvalidDataException("更新清单过大。");
        using var envelope = JsonDocument.Parse(bytes);
        byte[] data = envelope.RootElement.GetProperty("payload").GetBytesFromBase64();
        byte[] signature = envelope.RootElement.GetProperty("signature").GetBytesFromBase64();
        if (!key.VerifyData(data, signature, HashAlgorithmName.SHA256, RSASignaturePadding.Pss))
            throw new InvalidDataException("更新清单签名无效。");
        using var payload = JsonDocument.Parse(data);
        var item = payload.RootElement;
        string? value = item.GetProperty("version").GetString();
        string digest = item.GetProperty("sha256").GetString() ?? "";
        long size = item.GetProperty("size").GetInt64();
        string notes = item.GetProperty("notes").GetString() ?? "";
        if (item.GetProperty("product").GetString() != "jinc-desktop-win-x64-v1" ||
            !Version.TryParse(value, out var version) || version.Build < 0 || version.Revision >= 0 ||
            version.ToString() != value || size is <= 0 or > Limit || notes.Length > 2000 ||
            digest.Length != 64 || !digest.All(Uri.IsHexDigit))
        {
            throw new InvalidDataException("清单中的产品、版本或文件信息无效。");
        }
        return new DesktopFeed(version, ValidateRoot(root), digest, size, notes);
    }

    private static async Task CopyAsync(string root, string name, Stream output, long max, IProgress<int>? progress, CancellationToken token)
    {
        bool web = root.StartsWith("https://", StringComparison.OrdinalIgnoreCase);
        using var idle = CancellationTokenSource.CreateLinkedTokenSource(token);
        if (web) idle.CancelAfter(TimeSpan.FromSeconds(20));
        using var response = web ? await Client.GetAsync(root + "/" + name, HttpCompletionOption.ResponseHeadersRead, idle.Token).ConfigureAwait(false) : null;
        response?.EnsureSuccessStatusCode();
        if (response != null && response.RequestMessage?.RequestUri?.Scheme != Uri.UriSchemeHttps)
            throw new InvalidDataException("下载地址不安全。");
        using var input = response == null ? File.OpenRead(Path.Combine(root, name)) :
            await response.Content.ReadAsStreamAsync(token).ConfigureAwait(false);
        byte[] buffer = new byte[81920];
        int last = -1;
        int n;
        while ((n = await input.ReadAsync(buffer, idle.Token).ConfigureAwait(false)) > 0)
        {
            if (web) idle.CancelAfter(TimeSpan.FromSeconds(20));
            if (output.Length + n > max) throw new InvalidDataException("下载超出声明大小。");
            await output.WriteAsync(buffer.AsMemory(0, n), token).ConfigureAwait(false);
            int percent = (int)(output.Length * 100 / max);
            if (last != percent) progress?.Report(last = percent);
        }
    }

    internal static async Task<DesktopFeed> CheckAsync(string root, CancellationToken token)
    {
        root = ValidateRoot(root);
        using var output = new MemoryStream();
        await CopyAsync(root, Manifest, output, 65536, null, token).ConfigureAwait(false);
        using var key = RSA.Create();
        key.ImportSubjectPublicKeyInfo(Convert.FromBase64String(ReleaseKey.PublicKey), out _);
        return Parse(root, output.ToArray(), key);
    }

    internal static async Task<DesktopFeed> CheckMirrorsAsync(string[] mirrors, CancellationToken token)
    {
        var result = await MirrorSources.SelectAsync(GitHub, mirrors, CheckAsync, token).ConfigureAwait(false);
        return result.Data;
    }

    internal static bool Matches(string file, Version version)
    {
        var info = FileVersionInfo.GetVersionInfo(file);
        return info.ProductName?.Trim() is "jinc桌面" or "jinc Desktop" && info.FilePrivatePart == 0 &&
            new Version(info.FileMajorPart, info.FileMinorPart, info.FileBuildPart) == version;
    }

    internal async Task VerifyAsync(FileStream stream, CancellationToken token)
    {
        stream.Position = 0;
        if (stream.Length != Size || !Convert.ToHexString(await SHA256.HashDataAsync(stream, token).ConfigureAwait(false))
            .Equals(Digest, StringComparison.OrdinalIgnoreCase) || !Matches(stream.Name, Version))
        {
            throw new InvalidDataException("安装包大小、哈希或版本不匹配。");
        }
    }

    internal Task<string> DownloadFromAsync(string directory, IProgress<int> progress, string[] mirrors,
        IProgress<string> route, CancellationToken token)
    {
        string[] candidates = [Root, GitHub, .. mirrors];
        return MirrorSources.DownloadAsync(candidates, address =>
        {
            route.Report(MirrorSources.Label(address));
            progress.Report(0);
            return (this with { Root = address }).DownloadAsync(directory, progress, token);
        }, token);
    }

    internal async Task<string> DownloadAsync(string directory, IProgress<int> progress, CancellationToken token)
    {
        string folder = Directory.CreateDirectory(Path.Combine(directory, "Signed")).FullName;
        string file = Path.Combine(folder, Name);
        string temp = Path.Combine(folder, $"{Guid.NewGuid():N}.part");
        try
        {
            using (var output = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                await CopyAsync(Root, Name, output, Size, progress, token).ConfigureAwait(false);
            using (var saved = File.OpenRead(temp))
                await VerifyAsync(saved, token).ConfigureAwait(false);
            token.ThrowIfCancellationRequested();
            File.Move(temp, file, true);
            return file;
        }
        finally { File.Delete(temp); }
    }
}
