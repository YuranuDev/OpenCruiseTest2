using System.Diagnostics;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace OpenCruise.BuildManager;

/// <summary>
/// WSL の Linux で仕事を動かす。中身は scripts/build-manager.py(標準入力から python3 に渡すので、Linux の側に何も置かなくてよい)。
/// Linux の上で動かしているとき(試験用)は、WSL を通さずにそのまま動かす。
/// </summary>
public static class Wsl
{
    private static readonly string BuiltIn = new StreamReader(typeof(Wsl).Assembly.GetManifestResourceStream("build-manager.py")!).ReadToEnd();

    /// <summary>リポジトリの scripts/build-manager.py(基準を書き換えたらすぐ効くように)。無い・やり取りの版が違うときは、exe に入っているもの。</summary>
    private static string Helper(AppSettings s)
    {
        if (s.Repo != "")
            try
            {
                var text = File.ReadAllText(ToWindows(s.Distro, s.Repo + "/scripts/build-manager.py"));
                if (text.Contains("\nAPI = 1", StringComparison.Ordinal)) return text;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        return BuiltIn;
    }

    private static ProcessStartInfo Start(string exe, params string[] args)
    {
        var info = new ProcessStartInfo(exe)
        {
            CreateNoWindow = true, UseShellExecute = false,
            RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
            StandardOutputEncoding = new UTF8Encoding(false), StandardErrorEncoding = new UTF8Encoding(false), StandardInputEncoding = new UTF8Encoding(false),
        };
        foreach (var a in args) info.ArgumentList.Add(a);
        info.Environment["WSL_UTF8"] = "1";       // wsl.exe 自身の出力も UTF-8 にする(無いと UTF-16)
        return info;
    }

    private static ProcessStartInfo Linux(string distro, bool root, params string[] command)
    {
        if (!OperatingSystem.IsWindows()) return Start(command[0], command[1..]);
        string[] head = root ? ["-d", distro, "-u", "root", "--cd", "/", "--exec"] : ["-d", distro, "--cd", "/", "--exec"];
        return Start("wsl.exe", [.. head, .. command]);
    }

    /// <summary>短いコマンド。失敗したら null。</summary>
    public static async Task<string?> RunAsync(string distro, params string[] command) => await CaptureAsync(Linux(distro, false, command));

    public static async Task<string?> CaptureAsync(ProcessStartInfo info, string input = "")
    {
        try
        {
            using var p = Process.Start(info)!;
            var output = p.StandardOutput.ReadToEndAsync();
            var error = p.StandardError.ReadToEndAsync();
            await p.StandardInput.WriteAsync(input);
            p.StandardInput.Close();
            await p.WaitForExitAsync();
            await error;
            return p.ExitCode == 0 ? await output : null;
        }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or IOException) { return null; }
    }

    /// <summary>使える Linux の一覧(既定のものを先に)。</summary>
    public static async Task<List<string>> DistrosAsync()
    {
        if (!OperatingSystem.IsWindows()) return ["Linux"];
        var text = await CaptureAsync(Start("wsl.exe", "--list", "--verbose"));
        if (text is null) return [];
        var list = new List<(bool First, string Name)>();
        foreach (var line in text.Replace("\0", "").Split('\n').Skip(1))
        {
            var part = line.TrimEnd('\r').Split(' ', StringSplitOptions.RemoveEmptyEntries);
            if (part.Length < 3) continue;
            var first = part[0] == "*";
            var name = string.Join(' ', part[(first ? 1 : 0)..^2]);      // 名前 状態 版
            if (!name.StartsWith("docker-desktop", StringComparison.Ordinal)) list.Add((first, name));
        }
        return [.. list.OrderByDescending(d => d.First).Select(d => d.Name)];
    }

    /// <summary>scripts/build-manager.py を動かす。「@@」の行は event、ほかの行は log に渡し、最後の結果を返す。</summary>
    public static async Task<JsonNode> HelperAsync(AppSettings s, object request, Action<JsonNode>? onEvent = null, Action<string>? onLog = null, bool root = false)
    {
        var body = JsonSerializer.SerializeToNode(request, AppSettings.Json)!.AsObject();
        body["repo"] ??= s.Repo;
        body["workdir"] ??= s.WorkDir;
        var json = Convert.ToBase64String(Encoding.UTF8.GetBytes(body.ToJsonString()));
        Process p;
        try { p = Process.Start(Linux(s.Distro, root, "python3", "-", "--json", json))!; }
        catch (System.ComponentModel.Win32Exception) { throw new Problem("WSL を動かせませんでした(wsl.exe が見つかりません)"); }
        using (p)
        {
            JsonNode? result = null;
            string? failure = null;
            var last = new Queue<string>();
            void Plain(string line)
            {
                onLog?.Invoke(line);
                if (line.Trim() == "") return;
                last.Enqueue(line.Trim());
                if (last.Count > 4) last.Dequeue();
            }
            var errors = Task.Run(async () => { while (await p.StandardError.ReadLineAsync() is { } line) lock (last) Plain(line); });
            try
            {
                await p.StandardInput.WriteAsync(Helper(s));
                p.StandardInput.Close();
            }
            catch (IOException) { /* 起動できなかった。理由は標準エラーに出る */ }
            while (await p.StandardOutput.ReadLineAsync() is { } line)
            {
                if (!line.StartsWith("@@", StringComparison.Ordinal)) { lock (last) Plain(line); continue; }
                var node = JsonNode.Parse(line[2..])!;
                if (node["result"] is { } r) result = r;
                else if (node["error"] is { } e) failure = (string)e!;
                else onEvent?.Invoke(node);
            }
            await errors;
            await p.WaitForExitAsync();
            if (failure is not null) throw new Problem(failure);
            return result ?? throw new Problem("Linux の側の処理が終わりませんでした: " + string.Join(" / ", last));
        }
    }

    /// <summary>Linux の中のパスを、Windows から開けるパスにする(\\wsl.localhost\名前\…)。</summary>
    public static string ToWindows(string distro, string path)
    {
        if (!OperatingSystem.IsWindows()) return path;
        if (path.Length >= 6 && path.StartsWith("/mnt/", StringComparison.Ordinal) && char.IsAsciiLetter(path[5]) && (path.Length == 6 || path[6] == '/'))
            return char.ToUpperInvariant(path[5]) + ":" + path[6..].Replace('/', '\\');
        var tail = distro + path.Replace('/', '\\');
        var modern = @"\\wsl.localhost\" + tail;
        return Path.Exists(modern) ? modern : @"\\wsl$\" + tail;
    }

    /// <summary>Windows のパスを、WSL の中のパスにする。</summary>
    public static async Task<string?> ToLinuxAsync(string distro, string path) =>
        OperatingSystem.IsWindows() ? (await RunAsync(distro, "wslpath", "-a", path))?.Trim() : path;
}
