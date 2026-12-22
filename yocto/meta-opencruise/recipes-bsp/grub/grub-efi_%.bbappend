# GRUB に埋め込む設定(files/cfg)を差し替える。
# 標準のもの(oe-core)は「/EFI/BOOT/grub.cfg があるディスク」を探して使うので、OpenCruise を入れた PC に
# インストーラーの USB メモリも挿さっていると、起動したのとは別のディスクの設定を読んでしまう(QEMU で確認)。
# 差し替えると、GRUB は自分が読み込まれたディスクの /EFI/BOOT/grub.cfg をそのまま使う
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
