using System.Formats.Tar;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace OpenCruise.UpdateServer;

/// <summary>更新ファイルとして受け付けられないとき(メッセージは管理画面と送信元にそのまま出す)。</summary>
public sealed class PackageException(string message) : Exception(message);

/// <summary>更新ファイルを読んで分かったこと。</summary>
public sealed record PackageInfo(string Kind, string Build, string Version, string Notes, string Source, string Signature)
{
    /// <summary>置くときの名前(車のアプリと scripts/ の決まりと同じ)。</summary>
    public string FileName => Kind == "app" ? $"opencruise-app-{Build}.ocapp" : $"opencruise-os-{Build}.raucb";
}

/// <summary>
/// 更新ファイルの中身を確かめる。
///  .ocapp … tar(manifest.json・manifest.sig・payload.tar.gz)。payload の sha256 を manifest と比べ、署名があれば確かめる
///  .raucb … OS の更新(RAUC のバンドル)。名前のビルド番号と、ファイルの形だけを見る。署名は車の RAUC が確かめる
/// </summary>
public static partial class Packages
{
    [GeneratedRegex(@"^opencruise-os-([0-9]{8,20})\.raucb$")]
    private static partial Regex OsName();

    [GeneratedRegex(@"^[0-9]{8,20}$")]
    private static partial Regex BuildNumber();

    public static bool Acceptable(string fileName) =>
        fileName.EndsWith(".ocapp", StringComparison.OrdinalIgnoreCase) || OsName().IsMatch(fileName);

    public static async Task<PackageInfo> ReadAsync(string path, string originalName, string notes, string? publicKeyPem, CancellationToken stop)
    {
        if (originalName.EndsWith(".ocapp", StringComparison.OrdinalIgnoreCase)) return await ReadAppAsync(path, notes, publicKeyPem, stop);
        var match = OsName().Match(originalName);
        if (!match.Success)
            throw new PackageException("名前が更新ファイルの形ではありません(アプリは .ocapp、OS は opencruise-os-<ビルド番号>.raucb)");
        await using var stream = File.OpenRead(path);
        var magic = new byte[4];
        if (await stream.ReadAtLeastAsync(magic, 4, throwOnEndOfStream: false, stop) < 4 || !magic.AsSpan().SequenceEqual("hsqs"u8))
            throw new PackageException("OS の更新ファイル(RAUC のバンドル)ではないか、壊れています");
        return new PackageInfo("os", match.Groups[1].Value, "", notes, "", "device");
    }

    private static async Task<PackageInfo> ReadAppAsync(string path, string notes, string? publicKeyPem, CancellationToken stop)
    {
        byte[]? manifest = null, signature = null;
        string? payloadHash = null;
        try
        {
            await using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 20, useAsync: true);
            await using var tar = new TarReader(stream);
            while (await tar.GetNextEntryAsync(copyData: false, stop) is { } entry)
            {
                if (entry.DataStream is null) continue;
                switch (entry.Name)
                {
                    case "manifest.json": manifest = await ReadSmallAsync(entry, 256 * 1024, stop); break;
                    case "manifest.sig": signature = await ReadSmallAsync(entry, 1024, stop); break;
                    case "payload.tar.gz": payloadHash = Convert.ToHexStringLower(await SHA256.HashDataAsync(entry.DataStream, stop)); break;
                }
            }
        }
        catch (Exception e) when (e is InvalidDataException or EndOfStreamException or FormatException)
        {
            throw new PackageException("アプリの更新ファイル(.ocapp)として開けません(壊れています)");
        }
        if (manifest is null) throw new PackageException("manifest.json がありません(.ocapp ではないか、壊れています)");
        if (payloadHash is null) throw new PackageException("payload.tar.gz がありません(壊れています)");

        JsonElement root;
        try
        {
            root = JsonDocument.Parse(manifest).RootElement;
        }
        catch (JsonException)
        {
            throw new PackageException("manifest.json を読めません(壊れています)");
        }
        string Text(string key) => root.ValueKind == JsonValueKind.Object && root.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString()! : "";
        var build = Text("build");
        if (!BuildNumber().IsMatch(build)) throw new PackageException("manifest.json のビルド番号が正しくありません");
        if (!string.Equals(Text("payloadSha256"), payloadHash, StringComparison.OrdinalIgnoreCase))
            throw new PackageException("中身が壊れています(payload の sha256 が合いません)");

        var source = "";
        if (root.TryGetProperty("source", out var src) && src.ValueKind == JsonValueKind.Object)
        {
            string S(string key) => src.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString()! : "";
            var commit = S("commit");
            source = $"{(S("source") == "github" ? "GitHub" : "手元のフォルダ")} {S("branch")} {(commit.Length > 7 ? commit[..7] : commit)}".Trim();
            if (S("dirty") == "yes") source += "(コミットしていない変更あり)";
        }
        return new PackageInfo("app", build, Text("version"), notes != "" ? notes : Text("notes"), source, CheckSignature(manifest, signature, publicKeyPem));
    }

    private static async Task<byte[]> ReadSmallAsync(TarEntry entry, int limit, CancellationToken stop)
    {
        if (entry.Length > limit) throw new PackageException($"{entry.Name} が大きすぎます");
        using var memory = new MemoryStream();
        await entry.DataStream!.CopyToAsync(memory, stop);
        return memory.ToArray();
    }

    /// <summary>"valid" 署名が合う / "invalid" 合わない / "unknown" 署名はあるが鍵が無くて確かめられない / "none" 署名なし</summary>
    public static string CheckSignature(byte[] manifest, byte[]? signature, string? publicKeyPem)
    {
        if (signature is null) return "none";
        if (string.IsNullOrWhiteSpace(publicKeyPem)) return "unknown";
        try
        {
            using var key = ECDsa.Create();
            key.ImportFromPem(publicKeyPem);
            return key.VerifyData(manifest, signature, HashAlgorithmName.SHA256, DSASignatureFormat.Rfc3279DerSequence) ? "valid" : "invalid";
        }
        catch (Exception e) when (e is CryptographicException or ArgumentException)
        {
            return "invalid";
        }
    }

    public static bool ValidPublicKey(string pem)
    {
        try
        {
            if (pem.Contains("PRIVATE", StringComparison.Ordinal)) return false;   // 秘密の鍵は受け取らない
            using var key = ECDsa.Create();
            key.ImportFromPem(pem);
            return key.KeySize == 256;
        }
        catch (Exception e) when (e is CryptographicException or ArgumentException)
        {
            return false;
        }
    }
}
