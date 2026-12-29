SUMMARY = "Qt6 アプライアンス用の共通ベースイメージ(eglfs・ALSA・USB・カメラ)"
DESCRIPTION = "Qt Quick(QML)アプリを 1 つ全画面で動かす専用機のための土台。OpenCruise 以外の Qt アプリもこの上に載せられる。"
LICENSE = "MIT"

inherit core-image

IMAGE_FEATURES += "${@oe.utils.conditional('OPENCRUISE_READONLY_ROOTFS', '1', 'read-only-rootfs', '', d)}"
IMAGE_LINGUAS = ""

# Qt6(meta-qt6): 画面は eglfs。QML のモジュール(Quick Controls・Multimedia・Qt5Compat など)も実行時に要る。
QT_APPLIANCE_QT = " \
    qtbase qtbase-plugins \
    qtdeclarative qtdeclarative-qmlplugins \
    qtmultimedia qtmultimedia-plugins qtmultimedia-qmlplugins \
    qtshadertools \
    qt5compat qt5compat-qmlplugins \
"

# Qt Multimedia のバックエンドは GStreamer(ALSA だけの構成では FFmpeg バックエンドが使えない: Qt 6.12 は Linux で PulseAudio / PipeWire が必須)。
# バックカメラ(UVC。QCamera)は v4l2src と、MJPEG 用の jpeg デコーダ、色変換・拡縮が実行時に要る。
# MP3 の効果音・起動音(AlsaSoundEffect が QAudioDecoder で読む。Qt 6.12 の中身は playbin3 → appsink)には、
# MPEG 音声の切り出し(audioparsers の mpegaudioparse)・デコーダ(mpg123)・ID3 タグの読み飛ばし(id3demux)が要る。
# 同梱の resources/sounds/start/Bell*.mp3 はどれも ID3 タグ付きで、id3demux が無いと「プラグインが無い」で読めない。
# カメラ画面の録画(アプリが GStreamer を直接使う: appsrc → videoconvert → H.264 → h264parse → mp4mux → filesink)には、
# app(base)・isomp4(good の mp4mux)・videoparsersbad(bad の h264parse)と、エンコーダー(bad の openh264 / va。
# どちらも recipes-multimedia/gstreamer の bbappend で有効にする)が要る。
# 録音(動画に入れる音)と、録画した動画の再生(playbin → qtdemux → openh264dec / va・AAC → appsink)には、
# AAC のエンコーダー・デコーダー(bad の fdkaac。bbappend で有効にする)と、aacparse(good の audioparsers)が要る。
# QAudioOutput(QMediaPlayer の出力)は autoaudiosink(good の autodetect)を、GstPlay は scaletempo(good の audiofx)を要る。

# 無いと「Could not find the autoaudiosink GStreamer element」「scaletempo element not available」と出て、そのあとアプリが libgobject で落ちた。
QT_APPLIANCE_GST = " \
    gstreamer1.0 \
    gstreamer1.0-plugins-base gstreamer1.0-plugins-base-playback gstreamer1.0-plugins-base-typefindfunctions \
    gstreamer1.0-plugins-base-videoconvertscale gstreamer1.0-plugins-base-videorate \
    gstreamer1.0-plugins-base-audioconvert gstreamer1.0-plugins-base-audioresample gstreamer1.0-plugins-base-alsa \
    gstreamer1.0-plugins-base-app \
    gstreamer1.0-plugins-good-video4linux2 gstreamer1.0-plugins-good-jpeg \
    gstreamer1.0-plugins-good-audioparsers gstreamer1.0-plugins-good-mpg123 gstreamer1.0-plugins-good-id3demux \
    gstreamer1.0-plugins-good-autodetect gstreamer1.0-plugins-good-audiofx \
    gstreamer1.0-plugins-good-isomp4 gstreamer1.0-plugins-bad-videoparsersbad \
    gstreamer1.0-plugins-bad-openh264 gstreamer1.0-plugins-bad-va \
    gstreamer1.0-plugins-bad-fdkaac \
"


# 音は ALSA 直(アプリが機器を占有して中で混ぜる)・USB・カメラ(UVC)・タッチ入力
# sof-bin: Chromebook(Intel)などの音声 DSP(SOF)のファームウェアとトポロジ。これが無いと音声デバイスが ALSA に現れない。
# alsa-ucm-conf: コーデックごとの経路の設定(UCM)。SOF のカードは、経路を有効にしないと音が出ないことがある。
QT_APPLIANCE_BASE = " \
    mesa libdrm libinput \
    fontconfig ttf-dejavu-sans \
    alsa-utils alsa-plugins alsa-ucm-conf sof-bin \
    v4l-utils usbutils evtest \
    kernel-modules \
    tzdata \
"

# ネットワーク: NetworkManager(Wi-Fi・有線 LAN・USB テザリング。アプリの Wi-Fi 設定は nmcli を使う)。
# avahi + nss-mdns: 「opencruise-dev.local」のような名前で更新サーバー・開発 PC を探す(ネット経由の更新)
# ca-certificates: 外(インターネット)の更新サーバーへ https でつなぐときに、相手を確かめる証明書
QT_APPLIANCE_NET = " \
    networkmanager networkmanager-nmcli networkmanager-wifi wpa-supplicant \
    avahi-daemon avahi-libnss-mdns \
    ca-certificates \
"

IMAGE_INSTALL += "${QT_APPLIANCE_QT} ${QT_APPLIANCE_GST} ${QT_APPLIANCE_BASE} ${QT_APPLIANCE_NET}"

# ---- OS の版(ビルド番号) ----
# イメージを作るたびに /usr/share/opencruise/os-build-id(YYYYMMDDhhmmss)を書く。アプリ(設定 > システム > アップデート)は
# これを「今の OS」として出し、OS の更新ファイルと比べる。OS の更新ファイル(opencruise-os-bundle)も同じ番号を版にする
# (イメージと一緒にできあがりの場所へ <イメージ名>.os-build-id として置く)
ROOTFS_POSTPROCESS_COMMAND += "opencruise_os_build_id"
opencruise_os_build_id() {
    install -d ${IMAGE_ROOTFS}${datadir}/opencruise
    date -u +%Y%m%d%H%M%S > ${IMAGE_ROOTFS}${datadir}/opencruise/os-build-id
}
IMAGE_POSTPROCESS_COMMAND += "opencruise_deploy_os_build_id"
opencruise_deploy_os_build_id() {
    install -m 0644 ${IMAGE_ROOTFS}${datadir}/opencruise/os-build-id ${IMGDEPLOYDIR}/${IMAGE_LINK_NAME}.os-build-id
}

# ---- OS の A/B 更新(RAUC。x86 実機で scripts/build-os.sh が OPENCRUISE_AB = "1" にする) ----
# x86 実機のディスク(wks)は A/B の形なので、このベースのイメージだけで作るとき(qt-appliance-image)も同じものを入れる。
# OS の更新ファイル(opencruise-os-bundle)は opencruise-image から作る
# ディスクは files/wic/opencruise-x86.wks.in(EFI + 面 A + 面 B + /home)。面の切り替えは GRUB(files/wic/opencruise-grub.cfg.in)。
#  opencruise-ab : /home と /boot/efi のマウント、アプリのユーザーが RAUC を使える D-Bus の許可
#  rauc          : 更新ファイル(.raucb)を確かめて、動いていない方の面へ書く(設定は dynamic-layers/rauc の rauc-conf)
#  grub-editenv  : RAUC が GRUB の起動の記録(grubenv)を書き換えるのに使う
#  kernel-image  : カーネルを各面の /boot/bzImage に入れる(GRUB がそこから読む。OS の更新でカーネルも変わる)
# 「起動できた」印は、RAUC の rauc-mark-good(起動したらすぐ付ける)ではなく、アプリが 30 秒動いたときに付ける
# (UpdateManager。新しい OS でアプリが動かなければ、3 回目の起動のあと前の面へ戻る)
OPENCRUISE_AB ?= "0"
IMAGE_INSTALL += "${@'opencruise-ab rauc rauc-service grub-editenv kernel-image' if d.getVar('OPENCRUISE_AB') == '1' else ''}"
BAD_RECOMMENDATIONS += "rauc-mark-good"
# 面(OPENCRUISE_SLOT_MB)より大きい OS は入らないので、ここでビルドを止める(単位は KB。中身の 1.3 倍で比べる)
IMAGE_ROOTFS_MAXSIZE = "${@str(int(d.getVar('OPENCRUISE_SLOT_MB')) * 1024) if d.getVar('OPENCRUISE_AB') == '1' else ''}"

# GRUB の設定(files/wic/opencruise-grub.cfg.in の @CMDLINE@ をカーネルのコマンドラインに置き換えたもの)。
# wks の bootloader --configfile がこのファイルを読む(wic を作る直前に作る)
OPENCRUISE_GRUB_CFG = "${WORKDIR}/opencruise-grub.cfg"
python opencruise_grub_cfg() {
    src = bb.utils.which(d.getVar('BBPATH'), 'files/wic/opencruise-grub.cfg.in')
    if not src:
        bb.fatal('files/wic/opencruise-grub.cfg.in が見つかりません')
    with open(src) as f:
        cfg = f.read()
    cfg = cfg.replace('@CMDLINE@', d.getVar('OPENCRUISE_CMDLINE') or '')
    with open(d.getVar('OPENCRUISE_GRUB_CFG'), 'w') as f:
        f.write(cfg)
}
do_image_wic[prefuncs] += "opencruise_grub_cfg"
do_image_wic[vardeps] += "OPENCRUISE_CMDLINE"
do_image_wic[file-checksums] += "${@bb.utils.which(d.getVar('BBPATH'), 'files/wic/opencruise-grub.cfg.in')}:True"
