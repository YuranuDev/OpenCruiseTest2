# OpenCruise の RAUC の設定(files/system.conf)と、更新ファイルの署名を確かめる証明書。
# 証明書(opencruise-ca.cert.pem)は scripts/build-os.sh が作業フォルダの rauc-keys/ に作り、
# conf/auto.conf の FILESEXTRAPATHS:prepend:pn-rauc-conf でそこを探させる(リポジトリには入れない)
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
RAUC_KEYRING_FILE = "opencruise-ca.cert.pem"
