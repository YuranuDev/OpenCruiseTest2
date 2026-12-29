// OpenCruise の更新サーバー(Windows サービス。コンソールからそのまま動かすこともできる)。
//
// 入口は 2 つに分ける:
//   LAN 用(既定 8765)   … 車(家にいるとき)・管理画面・ビルドする PC からの送信。家の LAN からだけ受け付ける
//   Tunnel 用(既定 8766)… 外にいる車。127.0.0.1 だけで待ち、cloudflared がここへつなぐ。登録した車の合言葉が要り、
//                           公開中の版の一覧とダウンロードのほかは何もできない(管理画面・送信はこの入口には無い)
//
// 車のアプリ(UpdateManager)が読むもの: GET /index.json と GET /<ファイル名>(公開中の版だけ。続きからのダウンロードに対応)
//
// 使い方: OpenCruiseUpdateServer.exe [--data <データの置き場所>] [--reset-password]
using System.Net;
using Microsoft.Extensions.Hosting.WindowsServices;
using OpenCruise.UpdateServer;

string? Option(string name)
{
    var i = Array.IndexOf(args, name);
    return i >= 0 && i + 1 < args.Length ? args[i + 1] : null;
}

var root = Option("--data") ?? Environment.GetEnvironmentVariable("OPENCRUISE_UPDATE_DATA")
           ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "OpenCruiseUpdateServer");
root = Directory.CreateDirectory(root).FullName;
var settings = Settings.Load(Path.Combine(root, "config.json"));

var builder = WebApplication.CreateBuilder(new WebApplicationOptions
{
    ContentRootPath = AppContext.BaseDirectory,   // サービスの作業フォルダは System32 なので、実行ファイルの場所に合わせる
    Args = [],
});
builder.Host.UseWindowsService(o => o.ServiceName = "OpenCruiseUpdateServer");
builder.Logging.SetMinimumLevel(LogLevel.Information).AddFilter("Microsoft", LogLevel.Warning);
builder.WebHost.ConfigureKestrel(kestrel =>
{
    // IPv4 だけで待つ: 家の IPv6 のアドレスはインターネットからそのまま届く種類のことがあるため
    kestrel.Listen(IPAddress.Any, settings.LanPort);
    if (settings.TunnelPort > 0) kestrel.Listen(IPAddress.Loopback, settings.TunnelPort);
    kestrel.AddServerHeader = false;
    kestrel.Limits.MaxRequestBodySize = 1024 * 1024;   // 送信(/api/upload)だけ、その処理の中で広げる
});
builder.Services.AddSingleton(settings);
builder.Services.AddSingleton(s => new Store(root, s.GetRequiredService<ILogger<Store>>()));
builder.Services.AddSingleton<Access>();
builder.Services.AddSingleton<InboxWatcher>();
builder.Services.AddHostedService(s => s.GetRequiredService<InboxWatcher>());

var app = builder.Build();
var store = app.Services.GetRequiredService<Store>();

if (args.Contains("--reset-password"))
{
    store.Change(d => d.AdminPassword = "");
    Console.WriteLine("管理画面のパスワードを消しました。サービスを起動し直し、このパソコンで管理画面を開いて決め直してください。");
    return;
}

app.Use(async (context, next) =>
{
    context.Response.Headers.CacheControl = "private, no-store";   // Cloudflare にためさせない(合言葉なしで配られないように)
    context.Response.Headers.XContentTypeOptions = "nosniff";
    if (context.Connection.LocalPort == settings.LanPort
        && (!Access.IsLan(context.Connection.RemoteIpAddress) || Access.ViaCloudflare(context.Request)))
    {
        context.Response.StatusCode = StatusCodes.Status403Forbidden;
        return;
    }
    await next();
});
app.MapWhen(c => c.Connection.LocalPort != settings.LanPort, tunnel =>
{
    tunnel.UseRouting();
    tunnel.UseEndpoints(e => CarApi.Map(e, needKey: true));
});
app.UseRouting();
CarApi.Map(app, needKey: false);
AdminApi.Map(app);

app.Logger.LogInformation("data: {Root}", root);
app.Logger.LogInformation("LAN port {Lan}, tunnel port {Tunnel} (127.0.0.1 only)", settings.LanPort, settings.TunnelPort);
if (!WindowsServiceHelpers.IsWindowsService()) Console.WriteLine($"管理画面: http://localhost:{settings.LanPort}/admin (止めるときは Ctrl+C)");
app.Run();
