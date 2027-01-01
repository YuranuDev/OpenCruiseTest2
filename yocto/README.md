# OpenCruise 専用 OS(Yocto 6.0 "wrynose")

**Windows(WSL)でビルドするなら、[ビルド管理](../tools/build-manager/README.md)(`OpenCruiseBuild.exe`)が簡単です。**
アプリの更新で足りるか OS の更新が要るかを自動で決めて、ビルド・保存・USB 作り・公開まで 1 つの画面でできます。下は、端末から使うときの説明です。

`scripts/build-os.sh` が、PC の準備・レイヤーの取得・設定・ビルド・USB への書き込みまでを質問形式で行います。

```
scripts/build-os.sh --check       # ビルドできる PC か確認(何も変えない)
scripts/build-os.sh               # ウィザード(PC の準備 → 質問 → 取得 → 設定 → ビルド → 書き込み)
scripts/build-os.sh --build       # 前の答えのままやり直す / 途中から再開
scripts/build-os.sh --installer   # 対象の PC に入れるためのフォルダを作る(--build でも最後に作る。下の「対象の PC に入れる」)
scripts/build-os.sh --flash       # できたイメージを USB メモリ / SSD へ書き込む
scripts/build-os.sh --shell       # bitbake を自分で触るシェル
scripts/build-os.sh --status      # 答え・レイヤーの版・前回のビルド結果
scripts/build-os.sh --app-update  # アプリだけビルドして更新ファイル(.ocapp)を作る(下の「アプリの更新」)
scripts/build-os.sh --os-update   # OS 全体の更新ファイル(.raucb)を作る(下の「OS の更新」。x86 実機のみ)
```

作業フォルダは既定で `~/opencruise-yocto`(150GB 前後の空き。`--workdir` で変更)。普通のユーザーで実行します(必要なところだけ sudo)。

## 構成

- poky は wrynose から無いので、openembedded-core(wrynose)+ bitbake(oe-core の `BB_MIN_VERSION` から決めるブランチ。今は 2.18)を別に取る
- meta-openembedded(meta-oe・meta-python・meta-networking)、meta-qt6(wrynose 対応の最新 6.x。今は 6.12)、meta-intel と meta-rauc(x86 実機のみ)
- 使った版は `<作業フォルダ>/layers.lock` に記録し、次回も同じ版を使う。最新にするのは `--update`
- `build/conf/auto.conf` にウィザードの答えを書く(毎回作り直す)。`local.conf` は Yocto のひな形のままで、自分の設定はここに足す(auto.conf より優先)
- Ubuntu 23.10 以降は AppArmor が BitBake のユーザー名前空間を止めるので、ウィザードが `/etc/apparmor.d/opencruise-bitbake` を足す

## レイヤーの中身(`meta-opencruise/`)

| 場所 | 内容 |
|---|---|
| `conf/distro/opencruise-os.conf` | OS の方針(systemd、X11/Wayland なし、ALSA のみ)。名前はアプリのレシピ `opencruise` と別にする(同名だと OVERRIDES と衝突してエラー) |
| `recipes-core/images/qt-appliance-image.bb` | Qt6 専用機の共通ベース(eglfs・ALSA・USB・UVC カメラ・NetworkManager(Wi-Fi)・avahi(mDNS))と、OS の版(`os-build-id`)・A/B 更新の部品(x86 実機) |
| `recipes-core/images/opencruise-image.bb` | 上のベース + OpenCruise アプリ |
| `recipes-opencruise/opencruise/` | アプリのレシピ(qt6-cmake)、自動起動(`opencruise-launch` が版を選ぶ)、USB メモリの読み取り専用マウント、udev・polkit の権限、専用ユーザー |
| (アプリのレシピが入れるもの) `opencruise-hwsetup` | 機種(Chromebook など)に合わせた音のドライバー・経路の設定。もとは `scripts/hwsetup/`(Ubuntu 用のインストーラーと共通)。下の「機種ごとの設定と初期セットアップ」 |
| (アプリのレシピが入れるもの) `/usr/share/opencruise/coreboot/` | リポジトリの `coreboot/`(起動ロゴ `bootlogo.bmp`)をそのまま置いたもの。coreboot の起動ロゴを変えるときの元データ |
| `files/wic/opencruise-x86.wks.in` | x86 UEFI ディスク(EFI(GRUB)+ OS の面 A / B(各 4GB)+ /home 2GB)。wrynose は `files/wic/` しか探さない |
| `files/wic/opencruise-grub.cfg.in` | GRUB の設定。grubenv(RAUC が書く)を見て、起動する面を選ぶ。3 回続けて「起動できた」印が付かない面は飛ばす |
| `recipes-bsp/grub/` | GRUB に埋め込む設定の差し替え。標準のものは、ほかのディスク(挿さっている USB メモリなど)の設定を読んでしまうことがある |
| `recipes-core/opencruise-ab/` | どちらの面でも /home と /boot/efi をつなぐマウント、アプリのユーザーが RAUC を使える D-Bus の許可 |
| `dynamic-layers/rauc/` | meta-rauc があるときだけ読む: RAUC の設定(`system.conf`)と、OS の更新ファイルのレシピ(`opencruise-os-bundle`) |

## 対象の PC に入れる(インストーラーのフォルダ)

ビルドが終わると `<作業フォルダ>/installer/opencruise-os-installer-<ビルド番号>/` ができます(x86 実機のみ)。
対象の PC の内蔵ディスクに OS を入れるための一式で、**フォルダの中身を USB メモリにコピーするだけ**で使えます。

1. USB メモリを FAT32 でフォーマットし、フォルダの「中身」(`EFI`・`opencruise-os`・`install.sh`・`README.txt`)を直下にコピーする
2. 対象の PC をその USB メモリで起動する(UEFI。セキュアブートはオフ)。小さな起動環境が立ち上がり、`install.sh` が動く
3. ディスクの番号を選び、確認のためにディスクの名前を入力する(**選んだディスクの中身はすべて消える**)
4. 終わったら USB メモリを抜いて Enter。/home は、ディスクの残り全部に広がる

- 起動環境の画面は日本語を出せないので英語。ほかの Linux(ライブ USB など)で `sudo sh install.sh` としてもよく、そのときは日本語で出る
- 消す前に、ファイルの sha256 と展開できることを確かめ、書いたあとに読み直して確かめる。USB メモリ自身・動いている OS のディスク・小さいディスクは選べない
- 作りは `scripts/make-os-installer.sh`・`scripts/installer/`(install.sh と README)、`recipes-core/images/opencruise-installer-initramfs.bb` と
  `recipes-core/opencruise-installer/`(起動環境)、`files/kernel/opencruise-storage.cfg`(ディスクなどのドライバーをカーネルに組み込む)
- OS を入れ替えず、Ubuntu / Debian にアプリだけを入れるフォルダは `scripts/make-app-installer.sh`(リポジトリ直下の README)

## アプリの更新(USB メモリ・ネット)

OS を書き込み直さずに、OpenCruise アプリだけを入れ替えられます(設定 > システム > アップデート)。

1. ビルド PC で `scripts/build-os.sh --app-update` → `<作業フォルダ>/updates/opencruise-app-<ビルド番号>.ocapp`
2. 車へ渡す
   - USB: USB メモリの直下か `opencruise-update/` にコピーして挿す(読み取り専用で自動マウントされ、設定画面に出る)
   - ネット(更新サーバー): 家の Windows Server などに [server/update-server](../server/update-server/README.md) を入れる。
     `bash scripts/publish-update.sh --setup` で送り先を決めておくと、ビルドのあとに自動で送る。管理画面で「公開する」を押すと車に出る。外からの更新もできる
   - ネット(手軽に): `scripts/update-server.sh <作業フォルダ>/updates` を動かし、車から「確認」。車のはじめの設定は `http://opencruise-dev.local:8765` なので、
     この PC のホスト名を `opencruise-dev` にするか、車の「更新サーバー」の設定でアドレスを変える(仮想マシンの中なら、ポート 8765 を外へ転送する)
   - 車は Wi-Fi(設定 > システム > ネットワーク)・有線 LAN・USB テザリングでつなぐ
3. 「更新する」→「今すぐ再起動」。新しい版は `/home/opencruise/app/versions/` に入り、`opencruise-launch` が起動する
   - 新しい版が 3 回続けて起動できなければ、前の版(無ければ OS に入っている版)へ自動で戻る
   - 設定画面の「前の版に戻す」で手でも戻せる
- `.ocapp` は tar(`manifest.json` + `manifest.sig` + `payload.tar.gz`)。入れる前に署名と sha256 を確かめ、署名が無い・合わないものは入れない(USB でも)
- 署名の鍵は `build-os.sh` が `<作業フォルダ>/app-keys/` に初回だけ自動で作り、確かめる側の鍵をアプリに入れる。
  **`app-update.key.pem` を無くすと、それまでの車がアプリの更新を受け付けなくなる**(OS の更新か書き込み直しが要る)。ほかの PC でビルドするときは、フォルダごと写す。
  署名に対応する前の版のアプリは確かめないので、最初の 1 回は今までどおり入る
- 更新できるのはアプリ(実行ファイル・フォント・効果音)だけ。OS・ライブラリ・udev や polkit の設定を変えたときは、下の「OS の更新」を使う
- OS を更新して、OS に入っているアプリのほうが新しくなったときは、`opencruise-launch` が OS のアプリを起動する(ビルド番号で比べる)

## OS の更新(A/B。x86 実機のみ)

OS 全体(カーネル・ライブラリ・設定・アプリ)を、書き込み直さずに入れ替えられます(設定 > システム > アップデート > OS の更新)。
ディスクには OS の面が 2 つ(A / B)あり、動いていない方の面に新しい OS を書いてから、再起動で切り替えます。RAUC を使います。

1. ビルド PC で `scripts/build-os.sh --os-update` → `<作業フォルダ>/updates/opencruise-os-<ビルド番号>.raucb`(+ 変更内容のメモ `.json`)
2. 車へ渡す(アプリの更新と同じ。USB メモリの直下か `opencruise-update/`、更新サーバー、または `scripts/update-server.sh`)
3. 「更新する」→ 書き込み(数分。その間もそのまま使える)→「本体を今すぐ再起動」
   - アプリが 30 秒動いたら、その面に「起動できた」印を付ける(`rauc status mark-good`)
   - 印が付かないまま 3 回起動すると、GRUB が前の面(前の OS)で起動する
- 更新ファイルには署名が付く。鍵は `build-os.sh` が `<作業フォルダ>/rauc-keys/` に初回だけ自動で作る(手作業は要らない)。
  **このフォルダを消すと、それまでに書き込んだ車には OS の更新を入れられなくなる**(書き込み直しが要る)。ほかの PC でビルドするときは、フォルダごと写す
- ディスクの形が変わったので、この仕組みより前に書き込んだ車は、一度 `--flash` で書き込み直す(/home の中身も消える)
- 面は 4GB(`conf/distro/opencruise-os.conf` の `OPENCRUISE_SLOT_MB`)。OS(中身の 1.3 倍)がそれより大きくなると、ビルドが `IMAGE_ROOTFS_MAXSIZE` で止まる。
  大きさを変えると、もう OS を入れた PC は書き込み直しになる
- ファームウェアは、同じファイルの `MACHINE_EXTRA_RRECOMMENDS` に書いた PC 向けのものだけを入れる(`linux-firmware` 全部だと約 1.8GB 増え、更新ファイルも大きくなる)

## 公開用のビルド(イメージを配るとき)

開発用のビルドは、SSH とパスワードなしの root ログインが入っていて、そのまま配ると誰でも root で入れてしまいます。配るイメージは、次の手順で作ります。

```
scripts/build-os.sh --release          # 公開用のビルド(ウィザードで「公開用のビルド: はい」でも同じ)
scripts/build-os.sh --release-pack     # 配るものを <作業フォルダ>/release/<機種>-<日付>/ に集める
```

- **公開用のビルドでの違い**: SSH・パスワードなしの root を入れません。`license.manifest` とパッケージごとのライセンス文をイメージの `/usr/share/common-licenses/` に入れ、GPL / LGPL のソースを `build/tmp/deploy/sources/` に集めます(`archiver`)。
- **アプリのソース**: 配るイメージは、アプリのソースを「GitHub の main」にして作ってください(push していない手元の変更が入らず、配るソースとイメージの中身が一致します)。
- **まとめるもの**: イメージ(`.wic` は zstd で圧縮)、`license.manifest`、`licenses.tar.xz`、`sources.tar`、`layers.lock`(使ったレイヤーの版)、`LICENSE`、`THIRD-PARTY-NOTICES.md`、`SHA256SUMS`。これをそのままリリースに添付します。
- **まだ手でやること**: README に「検証専用・公開ネットワークにつながない」などの注意を書く。H.264 の特許(`openh264`)と、効果音・音声・画像(`extras/`)の権利を確認する。`linux-firmware` を使うものだけに絞る(今は多くのファームウェアが入ります)。

## タッチが効かないとき

ゲストに入って(SSH か、シリアルコンソールから root で)、上から順に確かめます。どこで止まるかで原因が分かります。

```
ls -l /dev/input/                       # event* があるか。group が input で mode が 660 か
cat /proc/bus/input/devices             # タッチパネルが「入力デバイス」として見えているか(名前・Handlers=eventN)
libinput list-devices                   # libinput が「タッチスクリーン(Capabilities: touch)」として認識しているか
systemctl stop opencruise               # アプリを止めてから、指で触りながら次を実行して、TOUCH_DOWN が出るか見る
libinput debug-events
evtest /dev/input/eventN                # libinput を通さない生のイベント(N は上の番号)
```

- **`/proc/bus/input/devices` に無い**: カーネルがタッチパネルを認識していません。`lsusb` で見えるか、`dmesg | grep -i -E 'hid|touch|i2c'` を見ます。I²C 接続のものは、そのドライバ(`i2c-hid` など)が要ります。
- **`event*` が root:root や 600 で、group が input でない**: udev の規則が効いていません。アプリは `input` グループで動くので、権限があるか `ls -l` と `id opencruise` で確かめます。
- **`libinput list-devices` に出ない、`debug-events` で何も出ない**: libinput が権限か udev の情報(`udevadm info -q property -n /dev/input/eventN` の `ID_INPUT_TOUCHSCREEN=1`)で認識できていません。
- **`debug-events` では出るのに、アプリで効かない**: Qt 側の問題です。`/etc/opencruise/opencruise.env` の `QT_LOGGING_RULES=qt.qpa.input=true` を有効にして `systemctl restart opencruise` し、`journalctl -u opencruise` を見ます。それでも直らなければ、`QT_QPA_EGLFS_NO_LIBINPUT=1` と `QT_QPA_EVDEV_TOUCHSCREEN_PARAMETERS=/dev/input/eventN` を有効にして evdev に切り替えて試します。
- **触った位置がずれる・向きが違う**: `/etc/udev/rules.d/` に `LIBINPUT_CALIBRATION_MATRIX` の規則を入れます(`scripts/install.sh` が Debian 用に作るものと同じ書き方です)。
- **一覧にタッチパネルが無い(カーネルが認識していない)**: 内蔵のタッチパネルは I²C 接続のことが多く、`files/kernel/opencruise-touch.cfg`(`i2c-hid`・`hid-multitouch`・Intel の LPSS と GPIO のドライバ)を、レイヤーがカーネルに足します。カーネルの作り直し(数十分)が要ります。入ったかは、実機で `zcat /proc/config.gz | grep -E 'I2C_HID|HID_MULTITOUCH|PINCTRL_SUNRISEPOINT'` で確かめます。
- **QEMU で試すとき**: `-device usb-tablet` は「タッチスクリーン」ではなく、絶対位置のマウスとして見えます。タップやドラッグは効きますが、`Capabilities: touch` にはなりません。タッチ専用の処理(マルチタッチなど)の確認は実機でします。

## 機種ごとの設定と初期セットアップ

必要なドライバー・ファームウェア・経路の設定は、対応機種の分をすべて OS に入れてあり、起動のたびに、その PC に合うものを選びます(ネットは要りません)。

1. `opencruise-hwsetup.service`(ドライバーが読まれる前。毎回): 機種(DMI)と音声チップ(ACPI)を調べ、使うドライバー(SOF / AVS / SST)を `/run/modprobe.d/opencruise-hw.conf` に書く。
   ディスクには何も書かないので、再起動は要らず、OS の A/B 更新の後や、ディスクを別の PC に移したときも、その PC に合う
2. `opencruise-hwsetup-audio@<カード>.service`(サウンドカードが現れたとき): UCM(Chromebook 用は alsa-ucm-conf-cros を足したもの)で音の経路を有効にし、スピーカー・ヘッドホン・マイクの番号を調べる
3. 結果は `/run/opencruise-hw/status`。アプリは、これを初期セットアップの画面(初回の起動で出る。設定 > システム > 初期セットアップ からも開ける)に出し、
   出力先が「自動」のときの機器として使う(スピーカーとヘッドホンが別々の番号の機種では、ヘッドホンの差し込みで切り替える)

| 機種 | ドライバー |
|---|---|
| Chromebook: Gemini Lake・Comet Lake(IdeaPad CB-13IML05 など)・Jasper Lake・Tiger Lake・Alder Lake 以降 | SOF |
| Chromebook: Skylake・Kaby Lake・Apollo Lake | AVS(MAX98357A のスピーカーは、音量を抑える仕組みが無く壊れるおそれがあるので使わない) |
| Chromebook: Bay Trail・Braswell・Broadwell の一部 | SST(ファームウェアが無ければ SOF。この OS では Bay Trail・Braswell は SOF) |
| ふつうの PC | カーネルの自動(HDA など) |
| AMD の Chromebook | 未対応(この OS は Intel 用) |

- 今の判別: `/usr/libexec/opencruise-hwsetup detect` / 記録: `journalctl -b -u 'opencruise-hwsetup*'`
- 手で変える: `/etc/opencruise/hwsetup.conf` に `DSP_DRIVER=sof` など(書き方は `scripts/hwsetup/opencruise-hwsetup` の先頭)。OS を更新すると、このファイルは戻る

## 音声デバイスが見つからないとき(Chromebook など)

Chromebook(Intel)の音声は、Intel の DSP(SOF)のファームウェアとトポロジ、カーネルの SOF ドライバとマシンドライバがそろって初めて、ALSA のカードとして現れます。
このリポジトリは `files/kernel/opencruise-audio.cfg`(カーネル)と `recipes-kernel/sof-bin/`(ファームウェアとトポロジ。thesofproject/sof-bin のリリースを取得)、イメージへの `alsa-ucm-conf` と `sof-bin` の追加で、これをそろえます。カーネルの作り直し(数十分)が要ります。

実機で、上から順に確かめます。

```
cat /proc/asound/cards                              # 音声カードが 1 枚でもあるか(HDMI だけ、でも出る)
aplay -l                                            # 再生デバイスの一覧
ls /lib/firmware/intel/                             # sof, sof-tplg, sof-ipc4 ... があるか
dmesg | grep -i -E 'sof|snd|audio|firmware|rt5682|max98|da7219|nau8825|cs42l42'
cat /sys/class/dmi/id/product_name /sys/class/dmi/id/board_name   # 機種名(マシンドライバの選択に使う)
```

- **`dmesg` に `firmware: failed to load intel/sof/...` や `topology ... failed`**: ファームウェアかトポロジのファイル名が合っていません。表示されたファイル名が `/lib/firmware/intel/` の下にあるか確かめます。
- **`dmesg` に `sof-audio-pci-intel-*` や `snd_sof` が出ない**: SOF のドライバが読み込まれていません。`lsmod | grep snd` と、`zcat /proc/config.gz | grep SND_SOC_SOF` で確かめます。
- **SOF は読み込まれるのに、カードが 1 枚も出ない**: マシンドライバ(コーデックの組み合わせ)が見つかっていません。機種名と `dmesg` の `no matching ... machine` の行を、教えてください。
- **起動直後に、スピーカーとヘッドホンの両方から出る・どちらからも出ない(初期状態の音の設定が不定)**: アプリが起動時と 1 秒ごとに、使う出口(ヘッドホンを挿していればヘッドホン、なければスピーカー)だけを入れ、もう一方とライン出力を切ります。OpenCruise 専用 OS ではこれが既定です(設定「音 > 出力先」の「内蔵の音の出口」が「挿したら切り替え」)。HDMI は切りません。ヘッドホンの差し込みが読めない機器では、両方を入れたままにします
- **カードは出るのに、音が出ない**: コーデックの経路(DAPM)が有効になっていない可能性があります。`opencruise-hwsetup` が自動で有効にするので、まず `/run/opencruise-hw/status` の `ucm_problem` と `journalctl -b -u 'opencruise-hwsetup*'` を見ます。手では `ALSA_CONFIG_UCM2=/run/opencruise-hw/ucm2 alsaucm -c hw:0 set _verb HiFi set _enadev Speaker` で試します。

## 確認済み・未確認

- 確認済み: 実際の wrynose のレイヤーで、取得 → 設定 → `bitbake -p`(全レシピの読み込み)→ `bitbake -n opencruise-image`(依存関係の解決)がエラー・警告なしで通る(intel-corei7-64 / qemux86-64、Android Auto あり・なし、読み取り専用ルート)
- 確認済み(アプリの更新): 更新ファイルの作成、USB とネット(HTTP)からの取り込み・sha256 の確認・展開・切り替え、
  `opencruise-launch` の版の選択と 3 回失敗したときの戻し(PC 上で、ダミーのアプリで)
- 確認済み(OS の更新): meta-rauc(wrynose)を足した構成で `bitbake -p` と `bitbake -g opencruise-os-bundle`(依存関係の解決)がエラー・警告なしで通る。
  署名の鍵の自動作成と、その鍵で作ったバンドルの署名の確認(PC の rauc 1.11 で)。GRUB 設定の文法(grub-script-check)。
  `opencruise-launch` の「OS のアプリのほうが新しければ OS のアプリ」(PC 上で、ダミーのアプリで)
- 確認済み(QEMU の UEFI。ダミーの OS と Ubuntu のカーネルで): インストーラーの USB メモリからの起動 → 書き込み → 内蔵ディスクからの起動、
  /home の拡大、入れ直し、壊れたファイルのときに何も消さずに止まること。GRUB の面の切り替えと、3 回失敗したときの戻し
- 未確認: 実際のコンパイル(数時間かかる)と実機での起動、rauc install の実機での動作、Wi-Fi・USB の自動マウントの実機での動作



失敗したら `<作業フォルダ>/logs/`(`build-*.log` と、失敗した作業のログの写し `failed-*.log`)を見てください。
