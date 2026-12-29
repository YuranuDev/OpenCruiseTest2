namespace OpenCruise.UpdateServer;

/// <summary>車のアプリが使う入口(LAN 用・Tunnel 用で同じ。Tunnel 用だけ合言葉が要る)。</summary>
public static class CarApi
{
    public const string KeyHeader = "X-OpenCruise-Key";
    private static readonly string[] Methods = ["GET", "HEAD"];

    public static void Map(IEndpointRouteBuilder routes, bool needKey)
    {
        routes.MapMethods("/index.json", Methods, (HttpContext context, Store store, Access access) =>
            Check(context, store, access, needKey) ?? Results.Json(new Dictionary<string, object?>
            {
                ["app"] = Entry(store.Published("app")),
                ["os"] = Entry(store.Published("os")),
            }.Where(e => e.Value is not null).ToDictionary()));

        routes.MapMethods("/{file}", Methods, (string file, HttpContext context, Store store, Access access, ILogger<Store> log) =>
        {
            if (Check(context, store, access, needKey) is { } refused) return refused;
            if (store.PublishedFile(file) is not { } release) return Results.NotFound();
            if (!context.Request.Headers.ContainsKey("Range") && HttpMethods.IsGet(context.Request.Method))
                log.LogInformation("download {File} from {Who}", file, Who(context, needKey));
            // 消す・差し替えるのを邪魔しない開き方(FileShare.Delete)。Range(続きから)に対応
            var stream = new FileStream(store.PathOf(release), FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete, 1 << 16, useAsync: true);
            return Results.File(stream, "application/octet-stream", entityTag: new Microsoft.Net.Http.Headers.EntityTagHeaderValue($"\"{release.Sha256}\""), enableRangeProcessing: true);
        });
    }

    private static object? Entry(Release? r) => r is null ? null : new
    {
        build = r.Build, version = r.Version, file = r.File, size = r.Size, sha256 = r.Sha256, notes = r.Notes,
    };

    // Tunnel 用の入口は cloudflared だけがつなぐので、このヘッダーを信じてよい
    private static string Who(HttpContext context, bool tunnel) =>
        (tunnel ? context.Request.Headers["Cf-Connecting-Ip"].FirstOrDefault() : null) ?? context.Connection.RemoteIpAddress?.ToString() ?? "?";

    private static IResult? Check(HttpContext context, Store store, Access access, bool needKey)
    {
        if (!needKey) return null;
        var who = "car:" + Who(context, true);
        if (access.Blocked(who)) return Results.StatusCode(StatusCodes.Status429TooManyRequests);
        var key = context.Request.Headers[KeyHeader].FirstOrDefault() ?? "";
        var car = key.Length is > 0 and < 100 ? access.FindCar(key) : null;
        if (car is null || !car.Enabled)
        {
            access.Failed(who);
            return Results.StatusCode(StatusCodes.Status401Unauthorized);
        }
        access.Succeeded(who);
        if (car.LastSeen is null || DateTimeOffset.Now - car.LastSeen > TimeSpan.FromMinutes(1))
            store.Change(_ => { car.LastSeen = DateTimeOffset.Now; return 0; });
        return null;
    }
}
