using Jinc.Settings;
using System.Security.Cryptography;

static void Require(bool value, string note)
{
    if (!value) throw new InvalidOperationException(note);
    Console.WriteLine($"PASS {note}");
}
string temp = Directory.CreateTempSubdirectory("jinc-mirror-").FullName;
try
{
    string path = Path.Combine(temp, "lines.txt");
    string[] roots = MirrorSources.Parse("https://a.example/base/\r\nhttps://b.example\nhttps://a.example/base");
    MirrorSources.Save(path, roots);
    Require(roots.Length == 2 && roots.SequenceEqual(MirrorSources.Load(path)), "persist and deduplicate");
    foreach (string bad in new[] { "http://bad", "https://x:y@example.org", "https://host/?token=1", "https://h/#k", "file:///C:/", "https://a\nhttps://b\nhttps://c" })
    {
        try { MirrorSources.Parse(bad); throw new InvalidOperationException("Invalid address accepted"); }
        catch (InvalidDataException) { }
    }
    int count = 0;
    var preferred = await MirrorSources.SelectAsync("main", roots, (s, _) => Task.FromResult(++count), default);
    Require(preferred.Root == "main" && count == 1, "fast primary avoids mirrors");
    var winner = await MirrorSources.SelectAsync("slow", roots, async (s, token) =>
    {
        await Task.Delay(s == roots[1] ? 1 : 6000, token);
        return s;
    }, default);
    Require(winner.Root == roots[1], "slow primary and fast second mirror");
    using var cancel = new CancellationTokenSource();
    int attempts = 0;
    try
    {
        await MirrorSources.DownloadAsync<int>(roots, _ =>
        {
            attempts++;
            cancel.Cancel();
            throw new OperationCanceledException(cancel.Token);
        }, cancel.Token);
        throw new InvalidOperationException("cancel ignored");
    }
    catch (OperationCanceledException) { Require(attempts == 1, "cancel stops retries"); }
    if (args.Length != 4) return;
    byte[] catalog = File.ReadAllBytes(args[0]);
    byte[] package = File.ReadAllBytes(args[1]);
    var snapshot = await MarketItem.RefreshAsync(temp, roots, default, (u, _, _, _) =>
        u.Host == "b.example" && u.AbsolutePath == "/catalog.json" ? Task.FromResult(catalog) : throw new HttpRequestException());
    Require(!snapshot.Offline && snapshot.Source == roots[1], "primary unavailable, backup catalog");
    var cached = await MarketItem.RefreshAsync(temp, roots, default, (_, _, _, _) => Task.FromResult("bad"u8.ToArray()));
    Require(cached.Offline && cached.Items.SequenceEqual(snapshot.Items), "invalid feeds preserve offline cache");
    var item = snapshot.Items.Single(x => x.Spec == OptionalPackage.Panel);
    var prior = OptionalPackage.Install(temp, args[2], OptionalPackage.Panel);
    var panel = new OptionalPackage(temp, prior);
    byte[] badBytes = package.ToArray();
    badBytes[80] ^= 1;
    try
    {
        (item with { Hash = Convert.ToHexString(SHA256.HashData(badBytes)) }).Install(temp, badBytes);
        throw new InvalidOperationException("invalid signature accepted");
    }
    catch (InvalidDataException) { Require(panel.Current() == new Version(0,2,3), "signature rejection even with matching hash"); }
    string used = await item.ApplyFromAsync(temp, snapshot.Source, roots, new Progress<double>(), default, (url, _, _, _) =>
        Task.FromResult(url.Host == "a.example" && url.AbsolutePath == "/base/PluginPanel-0.2.4.jincplugin" ? package : badBytes));
    Require(used == "a.example" && panel.Current() == new Version(0,2,4), "corrupt transfers retried; signed update installed");
    byte[] manifest = File.ReadAllBytes(Path.Combine(args[3], "jinc-update.json"));
    var result = await MirrorSources.SelectAsync(DesktopFeed.GitHub, roots, (root, token) =>
    {
        using var key = RSA.Create();
        key.ImportSubjectPublicKeyInfo(Convert.FromBase64String(ReleaseKey.PublicKey), out _);
        return Task.FromResult(DesktopFeed.Parse(root, root == roots[0] ? manifest : "{}"u8.ToArray(), key));
    }, default);
    var feed = result.Data;
    Require(result.Root == roots[0] && feed.Version == new Version(0,2,1), "valid signed desktop manifest from alternate");
    var exe = await MirrorSources.DownloadAsync<string>(roots, root =>
        (feed with { Root = root == roots[0] ? temp : args[3] }).DownloadAsync(temp,new Progress<int>(),default),default);
    Require(File.Exists(exe) && !Directory.EnumerateFiles(temp,"*.part",SearchOption.AllDirectories).Any(), "desktop staging and partial cleanup");
}
finally { Directory.Delete(temp, true); }
