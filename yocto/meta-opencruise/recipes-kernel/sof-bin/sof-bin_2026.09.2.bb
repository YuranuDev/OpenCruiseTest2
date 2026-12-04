SUMMARY = "Sound Open Firmware (SOF): Intel オーディオ DSP のファームウェアとトポロジ"
DESCRIPTION = "Chromebook(Intel)などの音声は、Intel の DSP(SOF)が動いて初めて ALSA のカードとして現れる。\
カーネルの SOF ドライバが /lib/firmware/intel/sof*(ファームウェア)と sof-tplg*(トポロジ)を読むので、その配布版(thesofproject/sof-bin)を入れる。\
x86 用だけを入れる(NXP の i.MX 用は入れない)。"
HOMEPAGE = "https://github.com/thesofproject/sof-bin"

# LICENCE.Intel: Intel の「限定的な特許ライセンス」+ BSD-3-Clause。再配布できる(バイナリのまま)。
LICENSE = "Firmware-sof-bin"
LIC_FILES_CHKSUM = "file://LICENCE.Intel;md5=54b4f1a2dd35fd85bc7a1d4afa731b78"
NO_GENERIC_LICENSE[Firmware-sof-bin] = "LICENCE.Intel"

# GitHub のリリース(sof-bin-<版>.tar.gz。展開すると sof-bin-<版>/ ができる = ${BP})
SRC_URI = "https://github.com/thesofproject/sof-bin/releases/download/v${PV}/sof-bin-${PV}.tar.gz"
SRC_URI[sha256sum] = "5f7bc30b2b5c1e6b0da55a33fc44e2b7f56ae9b06952edcde614f51ef6b943e1"

inherit allarch

INHIBIT_DEFAULT_DEPS = "1"
do_configure[noexec] = "1"
do_compile[noexec] = "1"

# sof(IPC3 の ファームウェア)・sof-tplg(トポロジ)・sof-ipc4*(Meteor Lake 以降の IPC4)。
# sof/ の中の sof-tgl.ri などは署名済みの版(intel-signed/)へのシンボリックリンクで、そのまま使える。
# シンボリックリンクは壊さずに写す(-P)。所有者は写さない(ビルドした人の ID が混ざらないように)。
do_install() {
    install -d ${D}${nonarch_base_libdir}/firmware/intel
    for d in sof sof-tplg sof-ipc4 sof-ipc4-lib sof-ipc4-tplg sof-ace-tplg; do
        if [ -e ${S}/$d ]; then
            cp -R -P --preserve=mode,links --no-preserve=ownership ${S}/$d ${D}${nonarch_base_libdir}/firmware/intel/
        fi
    done
}

PACKAGES = "${PN}"
FILES:${PN} = "${nonarch_base_libdir}/firmware/intel"
# ファームウェアは書き換えない・実行しない塊なので、その検査には掛からない
INSANE_SKIP:${PN} += "arch"
