using System.Security.Cryptography;
using System.Text.Json;
using Jinc.Settings;

static void Reject(Action act)
{
    try { act(); }
    catch (InvalidDataException) { return; }
    throw new InvalidOperationException("Unexpected acceptance");
}

using var key = RSA.Create(2048);
byte[] Sample(string version = "0.2.1", long size = 1024, string product = "jinc-desktop-win-x64-v1", bool broken = false)
{
    var payload = JsonSerializer.SerializeToUtf8Bytes(new { product, version, size, sha256 = new string('A', 64), notes = "test" });
    byte[] signature = key.SignData(payload, HashAlgorithmName.SHA256, RSASignaturePadding.Pss);
    if (broken) signature[0] ^= 1;
    return JsonSerializer.SerializeToUtf8Bytes(new { payload, signature });
}
foreach (string root in new[] { "http://a/b", "https://user:pass@example.org", "https://example.org/?token=a", @"\\.\pipe\x", @"\\server", @"C:\temp" })
    Reject(() => DesktopFeed.ValidateRoot(root));
foreach (string root in new[] { @"\\server\updates", "https://nas.example.org/jinc/", DesktopFeed.GitHub })
{
    var feed = DesktopFeed.Parse(root, Sample(), key);
    if (feed.Name != "jinc-0.2.1-win-x64.exe") throw new InvalidOperationException("name");
    Reject(() => DesktopFeed.Parse(root, Sample(broken: true), key));
    Reject(() => DesktopFeed.Parse(root, Sample("0.2.0.1"), key));
    Reject(() => DesktopFeed.Parse(root, Sample(size: 999999999), key));
    Reject(() => DesktopFeed.Parse(root, Sample(product: "plugin"), key));
    Reject(() => DesktopFeed.Parse(root, new byte[65537], key));
}
Console.WriteLine("PASS GitHub, HTTPS, UNC, credentials, size, product, version, signature");
if (args.Length != 1) return;
using var pub = RSA.Create();
pub.ImportSubjectPublicKeyInfo(Convert.FromBase64String(ReleaseKey.PublicKey), out _);
var actual = DesktopFeed.Parse(DesktopFeed.GitHub, File.ReadAllBytes(Path.Combine(args[0], DesktopFeed.Manifest)), pub);
using var package = File.OpenRead(Path.Combine(args[0], actual.Name));
await actual.VerifyAsync(package, default);
try
{
    await (actual with { Digest = new string('0', 64) }).VerifyAsync(package, default);
    throw new InvalidOperationException("Tampered hash accepted");
}
catch (InvalidDataException) { }
Console.WriteLine($"PASS signed release {actual.Version} with exact file size, SHA256 and executable metadata");

string stage = Directory.CreateTempSubdirectory("jinc-feed-check-").FullName;
var local = actual with { Root = Path.GetFullPath(args[0]) };
var progress = new Progress<int>();
try
{
    string staged = await local.DownloadAsync(stage, progress, default);
    using (var saved = File.OpenRead(staged)) await actual.VerifyAsync(saved, default);
    try
    {
        await (local with { Digest = new string('0', 64) }).DownloadAsync(stage, progress, default);
        throw new InvalidOperationException("Bad download accepted");
    }
    catch (InvalidDataException) { }
    try
    {
        await local.DownloadAsync(stage, progress, new CancellationToken(true));
        throw new InvalidOperationException("Cancellation ignored");
    }
    catch (OperationCanceledException) { }
    if (Directory.EnumerateFiles(Path.Combine(stage, "Signed"), "*.part").Any())
        throw new InvalidOperationException("Partial file retained");
    using var prior = File.OpenRead(staged);
    await actual.VerifyAsync(prior, default);
    Console.WriteLine("PASS staged file, cancellation, bad hash, prior package preservation and partial cleanup");
}
finally
{
    File.Delete(Path.Combine(stage, "Signed", actual.Name));
    Directory.Delete(Path.Combine(stage, "Signed"));
    Directory.Delete(stage);
}
