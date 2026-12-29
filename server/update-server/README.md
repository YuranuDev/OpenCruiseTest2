# OpenCruise 更新サーバー(Windows)

車のアプリ(`.ocapp`)と OS(`.raucb`)の更新ファイルを、車へ配るサーバーです。Windows Server 2022(や Windows 10 / 11)でサービスとして動きます。

- **更新ファイルの入れ方は 3 つ**: ビルドのあとに自動で送る / 管理画面に落とす / フォルダ(`inbox`)に置く
- **「公開する」を押した版だけが車に出る**。前の版を公開し直すこともできる
- **家の中は LAN で直接、外からは Cloudflare Tunnel(https)で**。外からは車ごとの合言葉が要る
- **管理画面は家の LAN からだけ**(パスワードつき)。Tunnel の入口には、管理画面も送信も無い

## 1. 入れる

1. `publish` フォルダをサーバーにコピーする(無ければ、下の「作り方」で作る)
2. 管理者の PowerShell で、そのフォルダを開いて実行する

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\install.ps1
   ```

3. 開いた管理画面(`http://localhost:8765/admin`)でパスワードを決める(最初だけ、サーバーのパソコン自身でしか決められない)

最後に表示される「家の中のアドレス」(例 `http://192.168.1.20:8765`)を、あとで車とビルドする PC に入れます。
サーバーの IP アドレスが変わるとつながらなくなるので、ルーターなどで固定してください。

新しい版への入れ替えも同じ `install.ps1` です(更新ファイル・設定・登録した車は残る)。やめるときは `uninstall.ps1`。

## 2. ビルドする PC から自動で送る

1. 管理画面の「つなぎ方と設定」で「送信用の合言葉を作る」を押す
2. ビルドする PC(Linux)で、1 回だけ実行してアドレスと合言葉を入れる

   ```bash
   bash scripts/publish-update.sh --setup
   ```

そのあとは `scripts/build-os.sh --app-update` / `--os-update` が終わると自動で送ります(1 回だけ止めるなら `OPENCRUISE_NO_PUBLISH=1`)。
手で送るときは `bash scripts/publish-update.sh`。途中で切れたら、続きから送り直します。

最初に送ったときに、アプリの署名を確かめる鍵(公開鍵)も登録します。そのあとは、署名が合わないアプリをサーバーが受け付けません。

`inbox` に置くときは、**移動ではなくコピー**してください(移動だと元のフォルダの権限が付いたままになり、サービスが読めないことがあります)。
変更内容のメモを付けるなら、同じ名前の `.json` も置きます(`{"notes": "…"}`)。

## 3. 外から更新できるようにする(Cloudflare Tunnel)

cloudflared が**このサーバーで動いている**なら、使っているトンネルに公開ホスト名を 1 つ足します。

| 項目 | 値 |
|---|---|
| ホスト名 | 例 `update.example.com` |
| サービス | `http://127.0.0.1:8766`(**8765 ではない**) |

- 設定ファイル(`config.yml`)で動かしているなら、`ingress` の最後の行(`http_status:404`)より前に足す

  ```yaml
  - hostname: update.example.com
    service: http://127.0.0.1:8766
  ```

- Cloudflare Access(ログイン画面)はこのホスト名に付けない(車のアプリはログイン画面を通れない)。代わりに車ごとの合言葉で守る
- まちがえて 8765 を指定しても、Cloudflare 経由のアクセスは断る

`https://update.example.com/index.json` をブラウザーで開いて **401** になれば、つながっています(合言葉が無いので断られるのが正しい)。

## 4. 車の設定

設定 > システム > アップデート > 更新サーバー

| 欄 | 入れるもの |
|---|---|
| 家の中のアドレス | `192.168.1.20:8765` |
| 外からのアドレス | `update.example.com`(https だけ) |
| この車の合言葉 | 管理画面の「車」で登録すると出る 16 文字(「-」は省ける) |

車は家の中のアドレスを先に試し、届かなければ外からのアドレスを使います。起動したあとと 6 時間ごとに確かめて、新しい版があれば通知します。

> この設定の欄は、この仕組みが入った版のアプリからあります。最初の 1 回は、今までの方法(USB メモリなど)で入れてください。
> 外から(https)使うには証明書(`ca-certificates`)が入った OS も要るので、最初は **OS の更新**(`--os-update`。アプリも一緒に新しくなる)がおすすめです。

## 署名

- アプリ: `build-os.sh` が最初に `<作業フォルダ>/app-keys/` へ鍵を作り、`.ocapp` に署名を付ける。車は、署名が無い・合わないものを入れない(USB メモリからでも)
- **`app-keys/app-update.key.pem` を無くすと、今までの車がアプリの更新を受け付けなくなる**ので、`rauc-keys/` と一緒に控えを取る。サーバーには置かない
- OS: 今までどおり RAUC の署名を車が確かめる

## つながらないとき

- **車やほかの PC から開けない**: 家の LAN が「パブリック」になっていると、ファイアウォールが通しません。家の LAN なら、管理者の PowerShell で `Get-NetConnectionProfile` で名前を見て `Set-NetConnectionProfile -Name "名前" -NetworkCategory Private`
- **ポートがほかと重なる**: `C:\ProgramData\OpenCruiseUpdateServer\config.json` の `lanPort` / `tunnelPort` を変えて、`install.ps1` をもう一度
- **パスワードを忘れた**: `install.ps1 -ResetPassword`
- **サービスが起動しない**: イベント ビューアー > Windows ログ > Application(ソース `OpenCruiseUpdateServer`)
- **合言葉やパスワードを続けてまちがえた**: 5 分待つ(相手ごとに止まる)

## 置き場所

| 場所 | 中身 |
|---|---|
| `C:\Program Files\OpenCruise Update Server` | プログラム |
| `C:\ProgramData\OpenCruiseUpdateServer\inbox` | 置くと取り込まれるフォルダ |
| `…\files` | 取り込んだ更新ファイル |
| `…\config.json` | ポート・1 ファイルの上限・管理画面に出す外からのアドレス(変えたらサービスを再起動) |
| `…\state.json` | 公開中の版・登録した車(合言葉は元に戻せない形で保存) |

## 作り方

.NET 10 SDK で(Windows でも Linux でもよい)。サーバーに .NET を入れる必要はありません。

```
cd server/update-server
dotnet publish -c Release -r win-x64 -o publish
```

サービスにせずに試すときは `dotnet run -- --data ./data`。車とのやり取りは `scripts/update-server.sh` と同じ形(`index.json` とファイル)です。
