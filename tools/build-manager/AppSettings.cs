using System.Security.Cryptography;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;

namespace OpenCruise.BuildManager;

/// <summary>管理画面の設定(%LOCALAPPDATA%\OpenCruiseBuild\settings.json)。</summary>
public sealed class AppSettings
{
    /// <summary>WSL の Linux の名前(wsl -l で出るもの)。</summary>
    public string Distro { get; set; } = "";

    /// <summary>リポジトリと作業フォルダ(どちらも Linux の中のパス)。</summary>
    public string Repo { get; set; } = "";
    public string WorkDir { get; set; } = "";

    /// <summary>できたものの保存先(Windows のフォルダ。例 D:\OpenCruise)。</summary>
    public string SaveDir { get; set; } = "";

    /// <summary>OpenH264 などの「commercial」のライセンス区分を受け入れた(初回のビルドに要る)。</summary>
    public bool LicenseAccepted { get; set; }

    /// <summary>比べる前に GitHub の最新を取り込む(リポジトリが WSL の中にあるときだけ)。</summary>
    public bool Pull { get; set; } = true;

    /// <summary>OS を作るとき、新しい PC に入れるためのインストーラーも作る。</summary>
    public bool Installer { get; set; } = true;

    /// <summary>車に入っている OS(空なら、最後に配ったもの)。</summary>
    public string CarOs { get; set; } = "";

    public string ServerUrl { get; set; } = "";

    /// <summary>更新サーバーの管理画面のパスワード(この Windows のユーザーだけが読める形で保存)。</summary>
    public string ServerPassword { get; set; } = "";

    public bool Ready => Distro != "" && Repo != "" && WorkDir != "" && SaveDir != "" && LicenseAccepted;

    public static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    {
        WriteIndented = true,
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
    };

    public static string Folder { get; } = Directory.CreateDirectory(
        Environment.GetEnvironmentVariable("OPENCRUISE_BUILD_DATA")
        ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OpenCruiseBuild")).FullName;

    private static string FilePath => Path.Combine(Folder, "settings.json");

    public static AppSettings Load()
    {
        try { return JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(FilePath), Json) ?? new(); }
        catch (Exception e) when (e is IOException or JsonException) { return new(); }
    }

    public void Save()
    {
        var temp = FilePath + ".new";
        File.WriteAllText(temp, JsonSerializer.Serialize(this, Json));
        File.Move(temp, FilePath, overwrite: true);
    }

    // ---- パスワード: Windows のユーザーの鍵(DPAPI)で暗号化する。できない環境では保存しない
    public void SetServerPassword(string password) =>
        ServerPassword = OperatingSystem.IsWindows()
            ? Convert.ToBase64String(ProtectedData.Protect(Encoding.UTF8.GetBytes(password), null, DataProtectionScope.CurrentUser)) : "";

    public string GetServerPassword()
    {
        if (ServerPassword == "" || !OperatingSystem.IsWindows()) return "";
        try { return Encoding.UTF8.GetString(ProtectedData.Unprotect(Convert.FromBase64String(ServerPassword), null, DataProtectionScope.CurrentUser)); }
        catch (Exception e) when (e is CryptographicException or FormatException) { return ""; }
    }
}

/// <summary>画面にそのまま出す失敗の理由。</summary>
public sealed class Problem(string message) : Exception(message);
