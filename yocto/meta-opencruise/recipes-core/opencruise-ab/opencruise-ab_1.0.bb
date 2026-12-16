SUMMARY = "OpenCruise: OS の A/B 更新(RAUC)の土台"
DESCRIPTION = "どちらの OS の面で起動しても /home と /boot/efi が同じようにつながるマウントと、\
アプリのユーザーが RAUC(OS の更新)を使えるようにする D-Bus の許可。opencruise-image が OPENCRUISE_AB = 1 のときに入れる。"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = " \
    file://home.mount \
    file://boot-efi.mount \
    file://opencruise-rauc.conf \
"
S = "${UNPACKDIR}"

inherit systemd allarch

do_install() {
    install -d ${D}${systemd_system_unitdir}
    install -m 0644 ${UNPACKDIR}/home.mount ${D}${systemd_system_unitdir}/home.mount
    install -m 0644 ${UNPACKDIR}/boot-efi.mount ${D}${systemd_system_unitdir}/boot-efi.mount
    # 読み取り専用のルートでもつなげるよう、つなぐ先のフォルダを作っておく
    install -d ${D}/boot/efi
    install -d ${D}${sysconfdir}/dbus-1/system.d
    install -m 0644 ${UNPACKDIR}/opencruise-rauc.conf ${D}${sysconfdir}/dbus-1/system.d/opencruise-rauc.conf
}

SYSTEMD_SERVICE:${PN} = "home.mount boot-efi.mount"
SYSTEMD_AUTO_ENABLE = "enable"
FILES:${PN} += "${systemd_system_unitdir} /boot/efi ${sysconfdir}/dbus-1/system.d"
