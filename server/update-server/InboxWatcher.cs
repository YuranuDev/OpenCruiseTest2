namespace OpenCruise.UpdateServer;

/// <summary>
/// inbox フォルダに置かれた更新ファイルを取り込む。コピーの途中のものを読まないように、大きさと時刻が 2 回続けて同じで、
/// ほかのプログラムが書いていないことを確かめてから取り込む。取り込めなかったものは、そのまま残して理由を管理画面に出す。
/// OS の更新ファイルの隣に同じ名前の .json(変更内容のメモ)があれば、一緒に読む。
/// </summary>
public sealed class InboxWatcher(Store store, ILogger<InboxWatcher> log) : BackgroundService
{
    private readonly Dictionary<string, (long Size, DateTime Time)> _seen = [];
    private readonly Dictionary<string, (long Size, DateTime Time, string Reason)> _failed = [];

    /// <summary>取り込めなかったファイル(名前と理由)。</summary>
    public List<(string File, string Reason)> Problems()
    {
        lock (_failed) return [.. _failed.Select(f => (Path.GetFileName(f.Key), f.Value.Reason))];
    }

    protected override async Task ExecuteAsync(CancellationToken stop)
    {
        while (!stop.IsCancellationRequested)
        {
            try
            {
                await ScanAsync(stop);
            }
            catch (Exception e) when (e is not OperationCanceledException)
            {
                log.LogError(e, "inbox scan failed");
            }
            await Task.Delay(TimeSpan.FromSeconds(3), stop).ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
        }
    }

    private async Task ScanAsync(CancellationToken stop)
    {
        var files = new DirectoryInfo(store.Inbox).GetFiles().Where(f => Packages.Acceptable(f.Name)).ToList();
        foreach (var gone in _seen.Keys.Where(k => files.All(f => f.FullName != k)).ToList()) _seen.Remove(gone);
        lock (_failed)
            foreach (var gone in _failed.Keys.Where(k => files.All(f => f.FullName != k)).ToList()) _failed.Remove(gone);

        foreach (var file in files)
        {
            var now = (file.Length, file.LastWriteTimeUtc);
            lock (_failed)
                if (_failed.TryGetValue(file.FullName, out var failed) && (failed.Size, failed.Time) == now) continue;   // 変わっていなければ試し直さない
            if (!_seen.TryGetValue(file.FullName, out var before) || before != now || file.Length == 0)
            {
                _seen[file.FullName] = now;
                continue;
            }
            var temp = Path.Combine(store.Partial, $"inbox-{Guid.NewGuid():N}");
            try
            {
                using (new FileStream(file.FullName, FileMode.Open, FileAccess.ReadWrite, FileShare.None)) { }   // だれも開いていないか
                var side = Path.ChangeExtension(file.FullName, ".json");
                var notes = ReadNotes(side);
                File.Move(file.FullName, temp);
                try
                {
                    await store.ImportAsync(temp, file.Name, notes, "", "フォルダ", stop);
                    if (File.Exists(side)) File.Delete(side);
                }
                catch
                {
                    if (File.Exists(temp) && !File.Exists(file.FullName)) File.Move(temp, file.FullName);   // 元の場所へ戻す
                    throw;
                }
            }
            catch (PackageException e)
            {
                lock (_failed) _failed[file.FullName] = (now.Item1, File.GetLastWriteTimeUtc(file.FullName), e.Message);
                store.Note($"inbox の {file.Name} は取り込めませんでした: {e.Message}");
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                log.LogDebug("{File} is still in use: {Message}", file.Name, e.Message);   // コピー中。次の回に見る
            }
        }
    }

    private static string ReadNotes(string side)
    {
        try
        {
            if (!File.Exists(side) || new FileInfo(side).Length > 65536) return "";
            using var json = System.Text.Json.JsonDocument.Parse(File.ReadAllText(side));
            return json.RootElement.TryGetProperty("notes", out var n) ? n.GetString() ?? "" : "";
        }
        catch (Exception e) when (e is System.Text.Json.JsonException or IOException or InvalidOperationException)
        {
            return "";
        }
    }
}
