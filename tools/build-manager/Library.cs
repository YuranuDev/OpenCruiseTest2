using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace OpenCruise.BuildManager;

/// <summary>保存したもの 1 つ。Kind は app(.ocapp)/ os(.raucb)/ installer(フォルダ)。</summary>
public sealed record Item(string Kind, string Build, string Path, long Size, DateTimeOffset Time, string Notes, string Base, string Sha256);

/// <summary>
/// 保存先のフォルダ。中身は
///   app\opencruise-app-番号.ocapp と .json(メモ) / os\opencruise-os-番号.raucb と .json / installer\opencruise-os-installer-番号\
/// 一覧はこのフォルダを読んで作るので、エクスプローラーで消したり、別の PC から足したりしてよい。
/// </summary>
public static partial class Library
{
    private sealed record Side(string Build, string Notes, string Base, string Sha256);

    [GeneratedRegex(@"^opencruise-(app|os|os-installer)-(\d{14})(\.ocapp|\.raucb|)$")]
    private static partial Regex NamePattern();

    public static List<Item> List(string root)
    {
        var items = new List<Item>();
        if (root == "" || !Directory.Exists(root)) return items;
        foreach (var kind in (string[])["app", "os", "installer"])
        {
            var folder = new DirectoryInfo(Path.Combine(root, kind));
            if (!folder.Exists) continue;
            foreach (var f in folder.EnumerateFileSystemInfos())
            {
                var m = NamePattern().Match(f.Name);
                if (!m.Success || (f is DirectoryInfo) != (kind == "installer")) continue;
                var side = ReadSide(SidePath(f.FullName));
                items.Add(new Item(kind, m.Groups[2].Value, f.FullName, SizeOf(f), f.LastWriteTime, side?.Notes ?? "", side?.Base ?? "", side?.Sha256 ?? ""));
            }
        }
        return [.. items.OrderByDescending(i => i.Build, StringComparer.Ordinal)];
    }

    public static Item Find(string root, string kind, string build) =>
        List(root).Find(i => i.Kind == kind && i.Build == build) ?? throw new Problem("保存先にありません(消したか、ディスクが外れています)");

    private static string SidePath(string path) => Path.ChangeExtension(Directory.Exists(path) ? path + ".x" : path, ".json");

    private static Side? ReadSide(string path)
    {
        try { return JsonSerializer.Deserialize<Side>(File.ReadAllText(path), AppSettings.Json); }
        catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { return null; }
    }

    public static long SizeOf(FileSystemInfo f) => f switch
    {
        FileInfo file => file.Length,
        DirectoryInfo d => d.EnumerateFiles("*", SearchOption.AllDirectories).Sum(x => x.Length),
        _ => 0,
    };

    /// <summary>WSL の中にできたもの(ファイルかフォルダ)を、保存先へ写す。写し終わって確かめるまでは、別の名前にしておく。</summary>
    public static async Task<string> SaveAsync(string root, string kind, string source, string build, string notes, string basedOn, string sha256, Action<long> written, CancellationToken stop)
    {
        var folder = Directory.CreateDirectory(Path.Combine(root, kind)).FullName;
        var target = Path.Combine(folder, Path.GetFileName(source.TrimEnd('/', '\\')));
        var temp = target + ".copying";
        Remove(temp);
        try
        {
            if (Directory.Exists(source)) await CopyTreeAsync(source, temp, written, stop);
            else
            {
                var sum = await CopyAsync(source, temp, written, stop);
                if (sha256 != "" && sum != sha256) throw new Problem("保存先へ写した中身が、元と違います。もう一度やり直してください");
            }
            Remove(target);
            if (Directory.Exists(temp)) Directory.Move(temp, target); else File.Move(temp, target);
        }
        catch { Remove(temp); throw; }
        await File.WriteAllTextAsync(SidePath(target), JsonSerializer.Serialize(new Side(build, notes, basedOn, sha256), AppSettings.Json), stop);
        return target;
    }

    private static void Remove(string path)
    {
        if (Directory.Exists(path)) Directory.Delete(path, recursive: true);
        else if (File.Exists(path)) File.Delete(path);
    }

    public static async Task CopyTreeAsync(string source, string target, Action<long> written, CancellationToken stop)
    {
        Directory.CreateDirectory(target);
        foreach (var f in Directory.EnumerateFiles(source))
        {
            var to = Path.Combine(target, Path.GetFileName(f));
            await CopyAsync(f, to, written, stop);
        }
        foreach (var d in Directory.EnumerateDirectories(source))
            await CopyTreeAsync(d, Path.Combine(target, Path.GetFileName(d)), written, stop);
    }

    /// <summary>ファイルを写し、ディスクに書き終えてから、読み直して同じか確かめる。中身の sha256 を返す。</summary>
    public static async Task<string> CopyAsync(string source, string target, Action<long> written, CancellationToken stop)
    {
        byte[] sum;
        using (var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256))
        {
            await using var from = new FileStream(source, FileMode.Open, FileAccess.Read, FileShare.Read, 1, FileOptions.Asynchronous | FileOptions.SequentialScan);
            await using var to = new FileStream(target, FileMode.Create, FileAccess.Write, FileShare.None, 1, FileOptions.Asynchronous | FileOptions.WriteThrough);
            var buffer = new byte[4 << 20];
            int n;
            while ((n = await from.ReadAsync(buffer, stop)) > 0)
            {
                hash.AppendData(buffer, 0, n);
                await to.WriteAsync(buffer.AsMemory(0, n), stop);
                written(n);
            }
            to.Flush(flushToDisk: true);
            sum = hash.GetHashAndReset();
        }
        await using var check = new FileStream(target, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 20, FileOptions.Asynchronous | FileOptions.SequentialScan);
        if (!(await SHA256.HashDataAsync(check, stop)).AsSpan().SequenceEqual(sum))
            throw new Problem($"書き込んだ中身が元と違います: {Path.GetFileName(target)}(ディスクか USB メモリが壊れているかもしれません)");
        return Convert.ToHexStringLower(sum);
    }
}
