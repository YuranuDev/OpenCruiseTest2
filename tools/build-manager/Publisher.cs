using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json.Nodes;

namespace OpenCruise.BuildManager;

/// <summary>更新サーバー(server/update-server)へ送って、公開する。管理画面と同じ入口を使う(サーバーの側は変えなくてよい)。</summary>
public static class Publisher
{
    public static string CleanUrl(string url)
    {
        url = url.Trim().TrimEnd('/');
        if (url.EndsWith("/admin", StringComparison.Ordinal)) url = url[..^6];
        if (url != "" && !url.Contains("://", StringComparison.Ordinal)) url = "http://" + url;
        return Uri.TryCreate(url, UriKind.Absolute, out var u) && u.Scheme is "http" or "https" ? url : throw new Problem("更新サーバーのアドレスが正しくありません(例 http://192.168.1.20:8765)");
    }

    private static async Task<HttpClient> SignInAsync(string url, string password)
    {
        var http = new HttpClient(new SocketsHttpHandler { CookieContainer = new CookieContainer(), ConnectTimeout = TimeSpan.FromSeconds(10), UseProxy = false }) { BaseAddress = new Uri(url + "/"), Timeout = Timeout.InfiniteTimeSpan };
        http.DefaultRequestHeaders.Add("X-OpenCruise-Admin", "1");
        try
        {
            await ReadAsync(await http.PostAsJsonAsync("api/login", new { password }));
            return http;
        }
        catch (HttpRequestException e) { http.Dispose(); throw new Problem($"更新サーバーに届きません({url}): {e.Message}"); }
        catch { http.Dispose(); throw; }
    }

    private static async Task<JsonNode?> ReadAsync(HttpResponseMessage response, bool allowRefused = false)
    {
        using (response)
        {
            JsonNode? body = null;
            try { body = JsonNode.Parse(await response.Content.ReadAsStringAsync()); } catch (System.Text.Json.JsonException) { }
            if (!response.IsSuccessStatusCode && !allowRefused)
                throw new Problem("更新サーバー: " + ((string?)body?["error"] ?? $"応答 {(int)response.StatusCode}"));
            return body;
        }
    }

    /// <summary>つながるか・パスワードが合うかを確かめる。</summary>
    public static async Task CheckAsync(string url, string password) => (await SignInAsync(url, password)).Dispose();

    public static async Task SendAsync(Jobs job, Item item, string url, string password, string publicKey, CancellationToken stop)
    {
        job.Enter("send", "更新サーバーへ送る");
        using var http = await SignInAsync(url, password);
        if (publicKey != "")
        {
            // アプリの署名を確かめる鍵。最初の 1 回だけ登録される
            try { await ReadAsync(await http.PostAsJsonAsync("api/upload/public-key", new { pem = publicKey }, stop)); }
            catch (Problem e) { job.Log("注意: " + e.Message); }
        }
        var name = Path.GetFileName(item.Path);
        var sha = item.Sha256;
        if (sha == "")
        {
            await using var f = File.OpenRead(item.Path);
            sha = Convert.ToHexStringLower(await System.Security.Cryptography.SHA256.HashDataAsync(f, stop));
        }
        var query = $"size={item.Size}&sha256={sha}";
        for (var retry = 0; ; retry++)
        {
            string trouble;
            try
            {
                var offset = (long)(await ReadAsync(await http.GetAsync($"api/upload/{name}?{query}", stop)))!["offset"]!;
                await using var file = new FileStream(item.Path, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 20, useAsync: true);
                file.Seek(offset, SeekOrigin.Begin);
                using var content = new StreamContent(new Counting(file, n => job.Progress(n, item.Size, name)), 1 << 20);
                content.Headers.ContentType = new MediaTypeHeaderValue("application/octet-stream");
                content.Headers.ContentLength = item.Size - offset;
                var notes = item.Notes.Length > 2000 ? item.Notes[..2000] : item.Notes;
                var answer = await ReadAsync(await http.PutAsync($"api/upload/{name}?{query}&offset={offset}&notes={Uri.EscapeDataString(notes)}", content, stop), allowRefused: true);
                if ((bool?)answer?["done"] == true) break;
                trouble = (string?)answer?["error"] ?? "途中で切れました";
                if (answer?["offset"] is null) throw new Problem("更新サーバー: " + trouble);
            }
            catch (Exception e) when (e is HttpRequestException or IOException && !stop.IsCancellationRequested) { trouble = e.Message; }
            if (retry >= 10) throw new Problem("更新サーバーへ送れませんでした: " + trouble);
            job.Log($"途中で切れました({trouble})。続きから送ります");
            await Task.Delay(3000, stop);
        }
        job.Enter("publish", "公開する");
        await ReadAsync(await http.PostAsJsonAsync("api/publish", new { kind = item.Kind, build = item.Build }, stop));
    }

    /// <summary>読んだ位置を知らせるだけの入れ物(進み具合のため)。</summary>
    private sealed class Counting(Stream inner, Action<long> at) : Stream
    {
        public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken stop = default)
        {
            var n = await inner.ReadAsync(buffer, stop);
            at(inner.Position);
            return n;
        }
        public override int Read(byte[] buffer, int offset, int count) => inner.Read(buffer, offset, count);
        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() { }
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
    }
}
