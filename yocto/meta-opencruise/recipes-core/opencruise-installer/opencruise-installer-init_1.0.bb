SUMMARY = "OpenCruise OS インストーラーの起動環境の /init"
DESCRIPTION = "起動した USB メモリ(インストーラーのフォルダの中身を入れたもの)を探し、その中の install.sh を実行する。"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://init"
S = "${UNPACKDIR}"

# シェルスクリプトを置くだけなので、コンパイラーは要らない
INHIBIT_DEFAULT_DEPS = "1"

do_install() {
    install -d ${D}/media
    install -m 0755 ${UNPACKDIR}/init ${D}/init
}
FILES:${PN} = "/init /media"

# install.sh(scripts/installer/os-install.sh)が使うもの
RDEPENDS:${PN} = " \
    busybox coreutils zstd \
    util-linux-lsblk util-linux-blkid util-linux-blockdev util-linux-partx util-linux-sfdisk util-linux-mount util-linux-umount \
    e2fsprogs-e2fsck e2fsprogs-resize2fs \
    efibootmgr \
"
