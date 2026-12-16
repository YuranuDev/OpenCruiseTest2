SUMMARY = "OpenCruise の OS の更新ファイル(RAUC のバンドル .raucb)"
DESCRIPTION = "opencruise-image のルート(ext4)を 1 つの面として入れた RAUC のバンドル。\
scripts/build-os.sh --os-update が作り、<作業フォルダ>/updates/opencruise-os-<ビルド番号>.raucb にコピーする。\
車では設定 > システム > アップデート から入れる(動いていない方の面に書き、再起動で切り替わる)。"
LICENSE = "MIT"

inherit bundle

RAUC_BUNDLE_COMPATIBLE = "opencruise-x86"
RAUC_BUNDLE_FORMAT = "verity"
RAUC_BUNDLE_SLOTS = "rootfs"
RAUC_SLOT_rootfs = "opencruise-image"
RAUC_SLOT_rootfs[fstype] = "ext4"
RAUC_BUNDLE_DESCRIPTION = "OpenCruise OS"
# 署名の鍵・証明書(RAUC_KEY_FILE / RAUC_CERT_FILE)は scripts/build-os.sh が conf/auto.conf に書く

# 版はイメージの OS のビルド番号(opencruise-image.bb がイメージの隣に書く <イメージ名>.os-build-id)にそろえる。
# 車のアプリは、これと /usr/share/opencruise/os-build-id を比べて新しいかを決める
python opencruise_bundle_version() {
    import glob, os
    found = sorted(glob.glob(d.expand('${DEPLOY_DIR_IMAGE}/opencruise-image-${MACHINE}*.os-build-id')), key=os.path.getmtime)
    if not found:
        bb.fatal(d.expand('OS のビルド番号がありません: ${DEPLOY_DIR_IMAGE}/opencruise-image-${MACHINE}*.os-build-id(opencruise-image をビルドしてください)'))
    path = found[-1]
    with open(path) as f:
        build = f.read().strip()
    d.setVar('RAUC_BUNDLE_VERSION', build)
}
do_configure[prefuncs] += "opencruise_bundle_version"

