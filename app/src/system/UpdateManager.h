/**
 * @file UpdateManager.h
 * @brief アプリと OS の更新(USB メモリ・ネット)。設定 > システム > アップデート が使う。
 *
 * 更新ファイル(.ocapp)は scripts/make-app-update.sh が作る。中身は tar で、manifest.json(ビルド番号・版・
 * payload の sha256・変更内容)と payload.tar.gz(usr/bin/opencruise と usr/share/opencruise)。
 *
 * 入れ方: payload の sha256 を確かめてから、アプリの更新の置き場所(既定 /home/opencruise/app)の
 * versions/<ビルド番号>/ に展開し、current のリンクをそこへ切り替える。反映はアプリの再起動(restartApp)で、
 * 起動するときに /usr/bin/opencruise-launch が current の版を選ぶ。新しい版が 30 秒動いたら good に書く
 * (good にならないまま 3 回起動したら、opencruise-launch が前の版へ戻して bad に書く)。
 * どの処理もアプリのユーザーの権限だけで行う(/home/opencruise/app はアプリのユーザーのもの)。
 *
 * OS の更新(A/B。x86 実機で scripts/build-os.sh が作った OS のときだけ。カーネルのコマンドラインに rauc.slot= がある):
 *   更新ファイル opencruise-os-<ビルド番号>.raucb(scripts/build-os.sh --os-update が作る RAUC のバンドル。署名つき)を
 *   rauc install で、動いていない方の面(A / B)へ書く。署名と中身の確かめは RAUC が行う(ネットのときは、その前に sha256 も見る)。
 *   書き終えたら再起動(rebootSystem)で新しい面から起動する。アプリ(どの版でも)が 30 秒動いたら
 *   rauc status mark-good で「起動できた」印を付ける。印が付かないまま 3 回起動すると、GRUB が前の面へ戻す。
 *   今の OS の版は /usr/share/opencruise/os-build-id(opencruise-image が書く)。
 *   アプリのユーザーが RAUC を使えるのは、D-Bus の許可(opencruise-ab の opencruise-rauc.conf)による。
 *
 * 探す場所:
 *   USB  /run/opencruise-usb/<デバイス>/(opencruise-usb-mount がつなぐ)の直下と opencruise-update/
 *        (アプリは *.ocapp、OS は opencruise-os-*.raucb。隣の同じ名前の .json に変更内容のメモがあれば読む)
 *   ネット kServerUrl/index.json(開発 PC の scripts/update-server.sh。"app" と "os")。環境変数 OPENCRUISE_UPDATE_URL で変えられる
 * 置き場所は環境変数 OPENCRUISE_APP_DIR / OPENCRUISE_USB_DIR で変えられる(開発 PC での確認用)。
 */
#pragma once

#include <QByteArray>
#include <QFileSystemWatcher>
#include <QHash>
#include <QList>
#include <QNetworkAccessManager>
#include <QObject>
#include <QPointer>
#include <QString>
#include <QStringList>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>

#include <functional>

class QFile;
class QProcess;

class QNetworkReply;
class QThread;

namespace opencruise {

class UpdateManager : public QObject {
    Q_OBJECT
    /// ネット経由の更新元(アプリの定数。環境変数 OPENCRUISE_UPDATE_URL があればそちら)
    Q_PROPERTY(QString serverUrl READ serverUrl CONSTANT)
    /// 今動いているアプリのビルド番号(YYYYMMDDhhmmss。分からなければ "dev")
    Q_PROPERTY(QString currentBuild READ currentBuild CONSTANT)
    /// OS に入っている版のビルド番号(/usr/share/opencruise/build-id)
    Q_PROPERTY(QString builtinBuild READ builtinBuild CONSTANT)
    /// 更新で入れた版で動いているか(false なら OS に入っている版)
    Q_PROPERTY(bool runningUpdate READ runningUpdate CONSTANT)
    /// 起動できずに戻された版(opencruise-launch が書く bad。無ければ空)
    Q_PROPERTY(QString rolledBackFrom READ rolledBackFrom NOTIFY stateChanged)
    /// "idle" / "checking" / "downloading" / "installing" / "ready"(入れ終わった。再起動で反映) / "error"
    Q_PROPERTY(QString state READ state NOTIFY stateChanged)
    Q_PROPERTY(QString message READ message NOTIFY stateChanged)
    /// 今どの段階か: 0=なし / 1=ダウンロード / 2=確認 / 3=展開 / 4=切り替え(downloading・installing のときだけ 0 以外)
    Q_PROPERTY(int stage READ stage NOTIFY stateChanged)
    /// やめられるか(最後の「切り替え」の途中だけ false。切り替えは途中で止めると半端になるため)
    Q_PROPERTY(bool canCancel READ canCancel NOTIFY stateChanged)
    /// 入れ終わって再起動を待っている版(無ければ空)
    Q_PROPERTY(QString pendingBuild READ pendingBuild NOTIFY stateChanged)
    /// ダウンロード・展開の進み具合(0〜1。分からなければ -1)
    Q_PROPERTY(double progress READ progress NOTIFY progressChanged)
    /// USB メモリにある更新ファイル: [{ path, file, device, build, version, notes, size, newer }](新しい順)
    Q_PROPERTY(QVariantList usbUpdates READ usbUpdates NOTIFY usbUpdatesChanged)
    /// USB メモリがつながっているか
    Q_PROPERTY(bool usbPresent READ usbPresent NOTIFY usbUpdatesChanged)
    /// ネットで見つけた更新: { build, version, file, size, sha256, notes, newer }(未確認・見つからなければ空)
    Q_PROPERTY(QVariantMap netUpdate READ netUpdate NOTIFY netUpdateChanged)
    /// ネットの確認の結果の文(「確認していません」「最新です」など)
    Q_PROPERTY(QString netStatus READ netStatus NOTIFY netUpdateChanged)
    /// 前の版(good か OS の版)に戻せるか
    Q_PROPERTY(bool canRollback READ canRollback NOTIFY stateChanged)
    Q_PROPERTY(QString rollbackTarget READ rollbackTarget NOTIFY stateChanged)
    /// 今の作業(または最後の作業)が何の更新か: "app" / "os"
    Q_PROPERTY(QString job READ job NOTIFY stateChanged)
    /// OS の更新を入れ終わって、本体の再起動を待っているか
    Q_PROPERTY(bool rebootRequired READ rebootRequired NOTIFY stateChanged)
    /// OS の A/B 更新に対応した OS で動いているか(rauc があり、GRUB が面を選んで起動している)
    Q_PROPERTY(bool osSupported READ osSupported CONSTANT)
    /// 今の OS のビルド番号(/usr/share/opencruise/os-build-id。分からなければ空)
    Q_PROPERTY(QString osBuild READ osBuild CONSTANT)
    /// 今動いている OS の面("A" / "B"。A/B に対応していなければ空)
    Q_PROPERTY(QString osSlot READ osSlot CONSTANT)
    /// USB メモリにある OS の更新ファイル: [{ path, file, device, build, buildText, notes, size, newer, current }](新しい順)
    Q_PROPERTY(QVariantList osUsbUpdates READ osUsbUpdates NOTIFY usbUpdatesChanged)
    /// ネットで見つけた OS の更新: { build, file, size, sha256, notes, newer, current }(見つからなければ空)
    Q_PROPERTY(QVariantMap netOsUpdate READ netOsUpdate NOTIFY netUpdateChanged)

public:
    /// 既定の更新元(開発 PC の scripts/update-server.sh)
    static constexpr const char *kServerUrl = "http://opencruise-dev.local:8765";

    explicit UpdateManager(QObject *parent = nullptr);
    ~UpdateManager() override;

    QString serverUrl() const { return serverUrl_; }
    QString currentBuild() const { return currentBuild_; }
    QString builtinBuild() const { return builtinBuild_; }
    bool runningUpdate() const { return runningUpdate_; }
    QString rolledBackFrom() const;
    QString state() const { return state_; }
    QString message() const { return message_; }
    int stage() const { return stage_; }
    bool canCancel() const { return !finalizing_; }
    QString pendingBuild() const { return pendingBuild_; }
    double progress() const { return progress_; }
    QVariantList usbUpdates() const { return usbUpdates_; }
    bool usbPresent() const { return usbPresent_; }
    QVariantMap netUpdate() const { return netUpdate_; }
    QString netStatus() const { return netStatus_; }
    bool canRollback() const;
    QString rollbackTarget() const;
    QString job() const { return job_; }
    bool rebootRequired() const { return rebootRequired_; }
    bool osSupported() const { return osSupported_; }
    QString osBuild() const { return osBuild_; }
    QString osSlot() const { return osSlot_; }
    QVariantList osUsbUpdates() const { return osUsbUpdates_; }
    QVariantMap netOsUpdate() const { return netOsUpdate_; }

    /// USB メモリの中を探し直す(挿した・抜いたときは自動で探す)
    Q_INVOKABLE void scanUsb();
    /// ネットの更新元に新しい版があるか確かめる
    Q_INVOKABLE void checkNetwork();
    /// 更新ファイルを入れる(USB の path)
    Q_INVOKABLE void installFile(const QString &path);
    /// ネットで見つけた版をダウンロードして入れる
    Q_INVOKABLE void installNetwork();
    /// ダウンロード・展開をやめる
    Q_INVOKABLE void cancel();
    /// 前の版(good か OS の版)へ戻す(再起動で反映)
    Q_INVOKABLE void rollback();
    /// 「戻しました」の表示を消す
    Q_INVOKABLE void clearRolledBack();
    /// アプリを再起動して反映する(systemd が起動し直す。終了コード 75)
    Q_INVOKABLE void restartApp();
    /// OS の更新ファイル(USB の path)を、動いていない方の面へ書く
    Q_INVOKABLE void installOsFile(const QString &path);
    /// ネットで見つけた OS の更新をダウンロードして書く
    Q_INVOKABLE void installOsNetwork();
    /// 本体を再起動する(OS の更新を反映する)
    Q_INVOKABLE void rebootSystem();

signals:
    void stateChanged();
    void progressChanged();
    void usbUpdatesChanged();
    void netUpdateChanged();

private:
    void setState(const QString &state, const QString &message = QString());
    void setProgress(double p);
    void fail(const QString &message);
    bool newer(const QString &build) const;
    bool newerOs(const QString &build) const;
    void startDownload(const QVariantMap &entry, bool os);
    void markOsGood();
    QString appPath(const QString &rel) const;
    QString linkTarget(const QString &rel) const;
    bool pointCurrentTo(const QString &target);
    QVariantMap readManifest(const QString &ocapp) const;
    void runTar(const QStringList &args, std::function<void(bool, const QString &)> done);
    void hashFile(const QString &path, std::function<void(const QByteArray &)> done);
    /// 止まりうる処理(大きなファイルの読み取り・sync・フォルダ削除)を別スレッドで行う。work は画面(QObject)に触らないこと。
    /// done は終わったあと、画面のスレッドで呼ぶ
    void runWorker(std::function<void()> work, std::function<void()> done);
    void continueInstall(const QString &tmpDir);
    void finishInstall(const QString &build, const QString &newDir);
    /// 展開した版を置き、current を切り替え、古い版を消す(別スレッド用。失敗の理由を返す。成功は空)
    QString switchVersion(const QString &build, const QString &newDir);
    void cleanupVersions();
    void markGood();
    void finishDownload();

    QString serverUrl_;
    QString appDir_;
    QString usbDir_;
    QString currentBuild_ = QStringLiteral("dev");
    QString builtinBuild_;
    bool runningUpdate_ = false;
    QString state_ = QStringLiteral("idle");
    QString message_;
    QString pendingBuild_;
    int stage_ = 0;
    bool finalizing_ = false;   // 切り替えの最中(やめられない)
    QString exeVersion_;        // 今動いている版のフォルダ名(versions/<これ>)。起動時に決めて、別スレッドからも読む
    QList<QThread *> workers_;  // 動いている別スレッド(cancel() で止める・終了時に待つ)
    double progress_ = -1;
    QVariantList usbUpdates_;
    bool usbPresent_ = false;
    QVariantMap netUpdate_;
    QString netStatus_ = QStringLiteral("確認していません");
    QHash<QString, QVariantMap> manifestCache_;   // path + 更新時刻 → manifest

    QString job_ = QStringLiteral("app");
    bool rebootRequired_ = false;
    bool osSupported_ = false;
    QString osBuild_;
    QString osSlot_;
    QVariantList osUsbUpdates_;
    QVariantMap netOsUpdate_;
    bool downloadOs_ = false;   // ダウンロード中のものが OS の更新か
    QTimer osGoodTimer_;

    QFileSystemWatcher usbWatcher_;
    QTimer usbRescan_;
    QTimer goodTimer_;
    QNetworkAccessManager net_;
    QProcess *rauc_ = nullptr;   // rauc install(OS の書き込み)
    QPointer<QNetworkReply> reply_;
    QFile *download_ = nullptr;
    QString downloadPath_;
    QByteArray expectSha_;
    bool cancelled_ = false;
    int serial_ = 0;   // cancel() で、途中の処理の続きを捨てる
};

} // namespace opencruise
