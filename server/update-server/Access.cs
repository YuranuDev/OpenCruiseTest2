using System.Collections.Concurrent;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;

namespace OpenCruise.UpdateServer;

/// <summary>合言葉・パスワード・ログインと、どこからの接続かの判定。</summary>
public sealed class Access(Store store)
{
    public const string Cookie = "oc_admin";
    private static readonly TimeSpan SessionLife = TimeSpan.FromHours(12);
    private readonly ConcurrentDictionary<string, DateTimeOffset> _sessions = new();
    private readonly ConcurrentDictionary<string, (int Count, DateTimeOffset Until)> _failures = new();

    // ---------------------------------------------------------------- どこから
    /// <summary>家の LAN(プライベートアドレス)か、このパソコン自身か。</summary>
    public static bool IsLan(IPAddress? address)
    {
        if (address is null) return false;
        if (address.IsIPv4MappedToIPv6) address = address.MapToIPv4();
        if (IPAddress.IsLoopback(address)) return true;
        if (address.AddressFamily != AddressFamily.InterNetwork) return address.IsIPv6LinkLocal || address.IsIPv6UniqueLocal;
        var b = address.GetAddressBytes();
        return b[0] == 10 || (b[0] == 172 && b[1] is >= 16 and < 32) || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254);
    }

    /// <summary>
    /// Cloudflare を通ってきた接続か。Tunnel の行き先をまちがえて LAN 用の入口に向けると、管理画面まで外に出てしまうので、
    /// LAN 用の入口ではこれを断る。
    /// </summary>
    public static bool ViaCloudflare(HttpRequest request) =>
        request.Headers.ContainsKey("Cf-Ray") || request.Headers.ContainsKey("Cf-Connecting-Ip") || request.Headers.ContainsKey("Cdn-Loop");

    // ---------------------------------------------------------------- 失敗の回数(総当たりを遅くする)
    public bool Blocked(string who) => _failures.TryGetValue(who, out var f) && f.Count >= 8 && f.Until > DateTimeOffset.Now;

    public void Failed(string who)
    {
        var now = DateTimeOffset.Now;
        if (_failures.Count > 5000) _failures.Clear();
        _failures.AddOrUpdate(who, (1, now.AddMinutes(5)), (_, f) => f.Until < now ? (1, now.AddMinutes(5)) : (f.Count + 1, now.AddMinutes(5)));
    }

    public void Succeeded(string who) => _failures.TryRemove(who, out _);

    // ---------------------------------------------------------------- 合言葉
    /// <summary>読みまちがえやすい文字(0 O 1 I L)を除いた 31 文字の合言葉。車の画面で打てるように 4 文字ずつ区切る。</summary>
    public static string NewKey(int groups)
    {
        const string letters = "23456789ABCDEFGHJKMNPQRSTUVWXYZ";
        return string.Join('-', Enumerable.Range(0, groups).Select(_ => RandomNumberGenerator.GetString(letters, 4)));
    }

    public static string HashKey(string key)
    {
        // 区切り・大文字小文字・空白の違いは無視する
        var plain = new string(key.Where(char.IsAsciiLetterOrDigit).Select(char.ToUpperInvariant).ToArray());
        return Convert.ToHexStringLower(SHA256.HashData(Encoding.ASCII.GetBytes(plain)));
    }

    private static bool Same(string a, string b) =>
        a != "" && CryptographicOperations.FixedTimeEquals(Encoding.ASCII.GetBytes(a), Encoding.ASCII.GetBytes(b));

    public Car? FindCar(string key)
    {
        var hash = HashKey(key);
        return store.Read(d => d.Cars.Find(c => Same(c.KeyHash, hash)));
    }

    public bool UploadTokenOk(string token) => Same(store.Read(d => d.UploadTokenHash), HashKey(token));

    // ---------------------------------------------------------------- 管理画面
    public bool HasPassword => store.Read(d => d.AdminPassword) != "";

    public static string HashPassword(string password)
    {
        const int rounds = 210_000;
        var salt = RandomNumberGenerator.GetBytes(16);
        return $"{rounds}.{Convert.ToBase64String(salt)}.{Convert.ToBase64String(Rfc2898DeriveBytes.Pbkdf2(password, salt, rounds, HashAlgorithmName.SHA512, 32))}";
    }

    public bool PasswordOk(string password)
    {
        var parts = store.Read(d => d.AdminPassword).Split('.');
        if (parts.Length != 3) return false;
        var expected = Convert.FromBase64String(parts[2]);
        var actual = Rfc2898DeriveBytes.Pbkdf2(password, Convert.FromBase64String(parts[1]), int.Parse(parts[0]), HashAlgorithmName.SHA512, expected.Length);
        return CryptographicOperations.FixedTimeEquals(actual, expected);
    }

    public void SignIn(HttpContext context)
    {
        foreach (var (id, until) in _sessions) if (until < DateTimeOffset.Now) _sessions.TryRemove(id, out _);
        var session = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));
        _sessions[session] = DateTimeOffset.Now + SessionLife;
        context.Response.Cookies.Append(Cookie, session, new CookieOptions { HttpOnly = true, SameSite = SameSiteMode.Strict, Path = "/", MaxAge = SessionLife });
    }

    public void SignOut(HttpContext context)
    {
        if (context.Request.Cookies[Cookie] is { } id) _sessions.TryRemove(id, out _);
        context.Response.Cookies.Delete(Cookie);
    }

    /// <summary>パスワードを変えたら、ほかのログインを切る。</summary>
    public void SignOutAll() => _sessions.Clear();

    public bool SignedIn(HttpContext context) =>
        context.Request.Cookies[Cookie] is { } id && _sessions.TryGetValue(id, out var until) && until > DateTimeOffset.Now;
}
