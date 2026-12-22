SUMMARY = "OpenCruise OS インストーラーの小さな起動環境(initramfs)"
DESCRIPTION = "USB メモリから起動して OS を内蔵ディスクへ書くための、RAM の上だけで動く環境。カーネルは OS と同じもの。\
scripts/make-os-installer.sh が、これと OS のイメージを 1 つのフォルダにまとめる。"
LICENSE = "MIT"

PACKAGE_INSTALL = "opencruise-installer-init base-passwd ${ROOTFS_BOOTSTRAP_INSTALL}"
# OS のイメージ向けの機能(SSH など)とカーネルは入れない(ドライバーは files/kernel/opencruise-storage.cfg で組み込みにしてある)
IMAGE_FEATURES = ""
EXTRA_IMAGE_FEATURES = ""
IMAGE_INSTALL = ""
IMAGE_LINGUAS = ""
PACKAGE_EXCLUDE = "kernel-image-*"
IMAGE_NAME_SUFFIX ?= ""

# どのカーネルでも読める gzip にする
IMAGE_FSTYPES = "cpio.gz"
inherit core-image

IMAGE_ROOTFS_SIZE = "8192"
IMAGE_ROOTFS_EXTRA_SPACE = "0"

COMPATIBLE_HOST = "x86_64.*-linux"
