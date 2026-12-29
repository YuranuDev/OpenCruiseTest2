using System.Text.Json;

namespace OpenCruise.UpdateServer;

/// <summary>
/// サーバーの設定(データの置き場所の config.json)。無ければ既定の値で作る。変えたらサービスを起動し直す。
/// </summary>
public sealed class Settings
{
    /// <summary>家の LAN 用の入口(車・管理画面・ビルドする PC)。</summary>
    public int LanPort { get; set; } = 8765;

    /// <summary>Cloudflare Tunnel 用の入口。このパソコンの中(127.0.0.1)からだけつながる。0 なら開かない。</summary>
    public int TunnelPort { get; set; } = 8766;

    /// <summary>1 つの更新ファイルの大きさの上限 [GB]。</summary>
    public int MaxFileGb { get; set; } = 8;

    /// <summary>管理画面に出す、外からのアドレス(例 https://update.example.com)。動きは変わらない。</summary>
    public string PublicUrl { get; set; } = "";

    public static readonly JsonSerializerOptions Json = new()
    {
        WriteIndented = true,
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
    };

    public static Settings Load(string file)
    {
        if (!File.Exists(file))
        {
            var fresh = new Settings();
            fresh.Save(file);
            return fresh;
        }
        return JsonSerializer.Deserialize<Settings>(File.ReadAllText(file), Json) ?? new Settings();
    }

    public void Save(string file) => AtomicFile.Write(file, JsonSerializer.Serialize(this, Json));
}

/// <summary>途中で電源が切れても壊れないように、別の名前で書いてから置き換える。</summary>
public static class AtomicFile
{
    public static void Write(string file, string text)
    {
        var temp = file + ".new";
        using (var stream = new FileStream(temp, FileMode.Create, FileAccess.Write, FileShare.None))
        {
            stream.Write(System.Text.Encoding.UTF8.GetBytes(text));
            stream.Flush(flushToDisk: true);
        }
        File.Move(temp, file, overwrite: true);
    }
}
