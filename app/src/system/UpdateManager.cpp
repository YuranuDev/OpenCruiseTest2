/**
 * @file UpdateManager.cpp
 * @brief アプリの更新(USB メモリ・ネット)の実装。流れは UpdateManager.h を参照。
 */
#include "UpdateManager.h"

#include "UpdateSignature.h"
#include "core/Log.h"
#include "notification/NotificationManager.h"

#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QProcess>
#include <QMetaObject>
#include <QRegularExpression>
#include <QSettings>
#include <QSslSocket>
#include <QStandardPaths>
#include <QStorageInfo>
#include <QThread>
#include <QTime>
#include <QUrl>

#include <algorithm>
#include <cstdio>
#include <memory>
#include <unistd.h>
#ifdef Q_OS_LINUX
#include <sys/resource.h>
#include <sys/syscall.h>
#endif

namespace opencruise {

namespace {
QString readTrimmed(const QString &path) {
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly)) return QString();
    return QString::fromUtf8(f.readAll()).trimmed();
}
bool writeText(const QString &path, const QString &text) {
    QFile f(path);
    if (!f.open(QIODevice::WriteOnly | QIODevice::Truncate)) return false;
    f.write(text.toUtf8());
    f.write("\n");
    return true;
}
bool validBuild(const QString &b) {
    static const QRegularExpression re(QStringLiteral("^[0-9]{8,20}$"));
    return re.match(b).hasMatch();
}
// a が b より新しいビルド番号か(b が分からなければ新しいとみなす)
bool newerBuild(const QString &a, const QString &b) {
    if (!validBuild(a)) return false;
    if (!validBuild(b)) return true;
    if (a.size() != b.size()) return a.size() > b.size();
    return a > b;
}
// OS の更新ファイルの名前からビルド番号を取り出す(opencruise-os-20261216120000.raucb → 20261216120000)
QString osBundleBuild(const QString &fileName) {
    static const QRegularExpression re(QStringLiteral("^opencruise-os-([0-9]{8,20})\\.raucb$"));
    const QRegularExpressionMatch m = re.match(fileName);
    return m.hasMatch() ? m.captured(1) : QString();
}
// ビルド番号を人が読める形に(20261124120000 → 2026-11-24 12:00)
QString prettyBuild(const QString &b) {
    if (b.size() < 12 || !validBuild(b)) return b;
    return QStringLiteral("%1-%2-%3 %4:%5").arg(b.mid(0, 4), b.mid(4, 2), b.mid(6, 2), b.mid(8, 2), b.mid(10, 2));
}

constexpr int kFirstCheckMs = 45 * 1000;             // 起動してから、最初の自動の確認まで(起動直後の忙しい間と、Wi-Fi がつながるまでを避ける)
constexpr int kRetryCheckMs = 5 * 60 * 1000;         // 更新元に届かなかったとき、次に確かめるまで
constexpr int kNextCheckMs = 6 * 60 * 60 * 1000;     // 届いたとき、次に確かめるまで
constexpr int kDownloadTries = 6;                    // 1 バイトも進まない失敗が、これだけ続いたらあきらめる

const QString kLanKey = QStringLiteral("update/lanUrl");
const QString kOutsideKey = QStringLiteral("update/outsideUrl");
const QString kCarKey = QStringLiteral("update/key");
const QString kAutoKey = QStringLiteral("update/autoCheck");

QSettings openStore() {
    return QSettings(QSettings::IniFormat, QSettings::UserScope, QStringLiteral("OpenCruise"), QStringLiteral("OpenCruise"));
}

// 入力されたアドレスを「https://名前:ポート」の形にする(scheme は、書かれていないときに足すもの)。使えなければ空
QString normalizeUrl(const QString &text, const QString &scheme) {
    QString t = text.trimmed();
    if (t.isEmpty()) return QString();
    if (!t.contains(QStringLiteral("://"))) t.prepend(scheme + QStringLiteral("://"));
    const QUrl url(t, QUrl::StrictMode);
    if (!url.isValid() || url.host().isEmpty() || !url.userInfo().isEmpty()) return QString();
    if (url.scheme() != QStringLiteral("http") && url.scheme() != QStringLiteral("https")) return QString();
    QString out = url.toString(QUrl::RemoveQuery | QUrl::RemoveFragment);
    while (out.endsWith(QLatin1Char('/'))) out.chop(1);
    return out;
}

// 通信の失敗を、画面に出す短い文にする
QString problemText(QNetworkReply *r) {
    switch (r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt()) {
    case 401: return QStringLiteral("合言葉が違うか、止められています");
    case 404: return QStringLiteral("ファイルがありません");
    case 429: return QStringLiteral("失敗が続いたので止められています。数分待ってください");
    default: break;
    }
    switch (r->error()) {
    case QNetworkReply::HostNotFoundError: return QStringLiteral("名前が見つかりません");
    case QNetworkReply::RemoteHostClosedError: return QStringLiteral("途中で切れました");
    case QNetworkReply::ConnectionRefusedError: return QStringLiteral("サーバーが動いていません");
    case QNetworkReply::OperationCanceledError:   // 時間切れ(setTransferTimeout)
    case QNetworkReply::TimeoutError: return QStringLiteral("応答がありません");
    case QNetworkReply::SslHandshakeFailedError: return QStringLiteral("相手の証明書を確かめられません。車の時計が合っているか見てください");
    default: return r->errorString();
    }
}
} // namespace

UpdateManager::UpdateManager(QObject *parent) : QObject(parent) {
    envUrl_ = normalizeUrl(qEnvironmentVariable("OPENCRUISE_UPDATE_URL"), QStringLiteral("http"));
    {
        const QSettings store = openStore();
        lanUrl_ = normalizeUrl(store.value(kLanKey).toString(), QStringLiteral("http"));
        if (lanUrl_.isEmpty()) lanUrl_ = QString::fromLatin1(kServerUrl);
        outsideUrl_ = normalizeUrl(store.value(kOutsideKey).toString(), QStringLiteral("https"));
        if (!outsideUrl_.startsWith(QStringLiteral("https://"))) outsideUrl_.clear();
        carKey_ = store.value(kCarKey).toString();
        autoCheck_ = store.value(kAutoKey, true).toBool();
    }

    // 置き場所: 車では /home/opencruise/app(tmpfiles.d が作る)。無くて作れなければ(開発 PC など)、ユーザーのデータの場所
    appDir_ = qEnvironmentVariable("OPENCRUISE_APP_DIR", QStringLiteral("/home/opencruise/app"));
    if (!QDir().mkpath(appDir_) || !QFileInfo(appDir_).isWritable())
        appDir_ = QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation) + QStringLiteral("/app");
    QDir().mkpath(appDir_ + QStringLiteral("/versions"));
    usbDir_ = qEnvironmentVariable("OPENCRUISE_USB_DIR", QStringLiteral("/run/opencruise-usb"));

    // 今動いている版: 実行ファイルの隣の ../share/opencruise/build-id(make-app-update.sh と opencruise のレシピが書く)
    const QString exeDir = QCoreApplication::applicationDirPath();
    const QString b = readTrimmed(exeDir + QStringLiteral("/../share/opencruise/build-id"));
    if (validBuild(b)) currentBuild_ = b;
    builtinBuild_ = readTrimmed(QStringLiteral("/usr/share/opencruise/build-id"));
    const QString versions = QDir(appDir_ + QStringLiteral("/versions")).canonicalPath();
    runningUpdate_ = !versions.isEmpty() && QDir(exeDir).canonicalPath().startsWith(versions + QLatin1Char('/'));
    // 動いている版のフォルダ名(versions/<これ>)。別スレッドの cleanupVersions からも読むので、ここで一度だけ決める
    exeVersion_ = QFileInfo(QDir(exeDir + QStringLiteral("/../..")).canonicalPath()).fileName();
    log::info("UPDATE", QStringLiteral("running build %1 (%2), app dir %3, server %4")
                            .arg(currentBuild_, runningUpdate_ ? QStringLiteral("update") : QStringLiteral("builtin"),
                                 appDir_, envUrl_.isEmpty() ? lanUrl_ + (outsideUrl_.isEmpty() ? QString() : QStringLiteral(" / ") + outsideUrl_)
                                                           : envUrl_));
    publicKeyPath_ = exeDir + QStringLiteral("/../share/opencruise/app-update.pub.pem");
    if (!QFileInfo::exists(publicKeyPath_)) log::warn("UPDATE", QStringLiteral("no app-update.pub.pem: update signatures are not checked"));
    if (!outsideUrl_.isEmpty() && !QSslSocket::supportsSsl()) log::warn("UPDATE", QStringLiteral("this Qt has no TLS support: https is unavailable"));
    const QString bad = rolledBackFrom();
    if (!bad.isEmpty()) log::warn("UPDATE", QStringLiteral("%1 was rolled back by opencruise-launch").arg(bad));

    // OS の A/B 更新: GRUB が面を選んで起動した(rauc.slot=A / B)OS で、rauc があるときだけ
    osBuild_ = readTrimmed(QStringLiteral("/usr/share/opencruise/os-build-id"));
    if (!validBuild(osBuild_)) osBuild_.clear();
    {
        static const QRegularExpression slotRe(QStringLiteral("(?:^|\\s)rauc\\.slot=([A-Za-z0-9_]+)"));
        const QRegularExpressionMatch m = slotRe.match(readTrimmed(QStringLiteral("/proc/cmdline")));
        if (m.hasMatch()) osSlot_ = m.captured(1);
    }
    osSupported_ = !osSlot_.isEmpty() && !QStandardPaths::findExecutable(QStringLiteral("rauc")).isEmpty();
    log::info("UPDATE", osSupported_ ? QStringLiteral("OS build %1, slot %2 (A/B updates available)").arg(osBuild_, osSlot_)
                                     : QStringLiteral("OS build %1 (no A/B updates)").arg(osBuild_.isEmpty() ? QStringLiteral("unknown") : osBuild_));

    // USB: つなぐ場所のフォルダが増えた・減ったら(マウントが終わるのを少し待って)探し直す
    usbRescan_.setSingleShot(true);
    usbRescan_.setInterval(1500);
    connect(&usbRescan_, &QTimer::timeout, this, &UpdateManager::scanUsb);
    if (QFileInfo::exists(usbDir_)) usbWatcher_.addPath(usbDir_);
    connect(&usbWatcher_, &QFileSystemWatcher::directoryChanged, this, [this]() {
        usbRescan_.start();
        QTimer::singleShot(5000, this, &UpdateManager::scanUsb);   // マウントが遅い USB メモリ向けにもう一度
    });
    QTimer::singleShot(0, this, &UpdateManager::scanUsb);

    // 更新で入れた版が 30 秒動いたら「起動できた」印を付ける(opencruise-launch が前の版へ戻さないように)
    goodTimer_.setSingleShot(true);
    goodTimer_.setInterval(30000);
    connect(&goodTimer_, &QTimer::timeout, this, &UpdateManager::markGood);
    if (runningUpdate_) goodTimer_.start();

    // OS: アプリ(どの版でも)が 30 秒動いたら、この面に「起動できた」印を付ける(付かないまま 3 回起動すると GRUB が前の面へ戻す)
    osGoodTimer_.setSingleShot(true);
    osGoodTimer_.setInterval(30000);
    connect(&osGoodTimer_, &QTimer::timeout, this, &UpdateManager::markOsGood);
    if (osSupported_) osGoodTimer_.start();

    // 新しい版があるかを自動で確かめて、あれば知らせる(入れるのは設定画面で押したときだけ)
    autoTimer_.setSingleShot(true);
    connect(&autoTimer_, &QTimer::timeout, this, [this]() { startCheck(true); });
    if (autoCheck_) autoTimer_.start(kFirstCheckMs);
}

UpdateManager::~UpdateManager() {
    // 動いている別スレッドを止めて待つ(QThread を動いたまま壊さない)
    for (QThread *t : std::as_const(workers_)) t->requestInterruption();
    for (QThread *t : std::as_const(workers_)) {
        t->wait();
        delete t;   // finished の後始末(deleteLater)はもう届かないので、ここで消す
    }
    workers_.clear();
}

QString UpdateManager::appPath(const QString &rel) const { return appDir_ + QLatin1Char('/') + rel; }

QString UpdateManager::linkTarget(const QString &rel) const {
    char buf[1024];
    const QByteArray p = QFile::encodeName(appPath(rel));
    const ssize_t n = ::readlink(p.constData(), buf, sizeof(buf) - 1);
    if (n <= 0) return QString();
    return QFile::decodeName(QByteArray(buf, int(n)));
}

// current を target(versions/<ビルド番号>)へ向け直す。作ってから名前を変えるので、途中で電源が切れても壊れない
bool UpdateManager::pointCurrentTo(const QString &target) {
    const QByteArray tmp = QFile::encodeName(appPath(QStringLiteral("current.new")));
    const QByteArray cur = QFile::encodeName(appPath(QStringLiteral("current")));
    ::unlink(tmp.constData());
    if (::symlink(QFile::encodeName(target).constData(), tmp.constData()) != 0) return false;
    if (::rename(tmp.constData(), cur.constData()) != 0) return false;
    ::sync();
    return true;
}

QString UpdateManager::rolledBackFrom() const {
    const QString bad = readTrimmed(appPath(QStringLiteral("bad")));
    return bad.section(QLatin1Char('/'), -1);
}

void UpdateManager::clearRolledBack() {
    QFile::remove(appPath(QStringLiteral("bad")));
    emit stateChanged();
}

bool UpdateManager::canRollback() const {
    return !linkTarget(QStringLiteral("current")).isEmpty();
}

QString UpdateManager::rollbackTarget() const {
    const QString cur = linkTarget(QStringLiteral("current"));
    const QString good = readTrimmed(appPath(QStringLiteral("good")));
    if (!good.isEmpty() && good != cur && QFileInfo(appPath(good) + QStringLiteral("/usr/bin/opencruise")).isExecutable())
        return prettyBuild(good.section(QLatin1Char('/'), -1));
    return QStringLiteral("OS に入っている版");
}

void UpdateManager::setState(const QString &state, const QString &message) {
    state_ = state;
    message_ = message;
    if (state != QStringLiteral("downloading") && state != QStringLiteral("installing")) stage_ = 0;
    emit stateChanged();
}

void UpdateManager::setProgress(double p) {
    if (qFuzzyCompare(p + 2, progress_ + 2)) return;
    progress_ = p;
    emit progressChanged();
}

void UpdateManager::fail(const QString &message) {
    log::warn("UPDATE", message);
    setProgress(-1);
    QDir(appPath(QStringLiteral("tmp"))).removeRecursively();
    setState(QStringLiteral("error"), message);
}

bool UpdateManager::newer(const QString &build) const { return newerBuild(build, currentBuild_); }

bool UpdateManager::newerOs(const QString &build) const { return newerBuild(build, osBuild_); }

// ---------------------------------------------------------------- USB
QVariantMap UpdateManager::readManifest(const QString &ocapp) const {
    const QFileInfo fi(ocapp);
    const QString key = ocapp + QLatin1Char('@') + QString::number(fi.lastModified().toMSecsSinceEpoch());
    auto it = manifestCache_.constFind(key);
    if (it != manifestCache_.constEnd()) return it.value();
    QProcess p;
    p.start(QStringLiteral("tar"), { QStringLiteral("-xOf"), ocapp, QStringLiteral("manifest.json") });
    QVariantMap m;
    if (p.waitForFinished(5000) && p.exitStatus() == QProcess::NormalExit && p.exitCode() == 0) {
        const QJsonDocument doc = QJsonDocument::fromJson(p.readAllStandardOutput());
        if (doc.isObject()) m = doc.object().toVariantMap();
    }
    const_cast<UpdateManager *>(this)->manifestCache_.insert(key, m);
    return m;
}

void UpdateManager::scanUsb() {
    if (QFileInfo::exists(usbDir_) && !usbWatcher_.directories().contains(usbDir_)) usbWatcher_.addPath(usbDir_);
    QVariantList list;
    QVariantList osList;
    bool present = false;
    const QDir root(usbDir_);
    for (const QString &dev : root.entryList(QDir::Dirs | QDir::NoDotAndDotDot)) {
        present = true;
        for (const QString &sub : { QString(), QStringLiteral("/opencruise-update") }) {
            const QDir d(root.filePath(dev) + sub);
            for (const QFileInfo &f : d.entryInfoList({ QStringLiteral("*.ocapp") }, QDir::Files)) {
                const QVariantMap m = readManifest(f.absoluteFilePath());
                const QString build = m.value(QStringLiteral("build")).toString();
                if (!validBuild(build)) continue;
                list.append(QVariantMap{
                    { QStringLiteral("path"), f.absoluteFilePath() }, { QStringLiteral("file"), f.fileName() },
                    { QStringLiteral("device"), dev }, { QStringLiteral("build"), build },
                    { QStringLiteral("buildText"), prettyBuild(build) },
                    { QStringLiteral("version"), m.value(QStringLiteral("version")).toString() },
                    { QStringLiteral("notes"), m.value(QStringLiteral("notes")).toString() },
                    { QStringLiteral("size"), f.size() }, { QStringLiteral("newer"), newer(build) },
                    { QStringLiteral("current"), build == currentBuild_ } });
            }
            // OS の更新ファイル(ビルド番号は名前から。変更内容のメモは隣の .json)
            for (const QFileInfo &f : d.entryInfoList({ QStringLiteral("opencruise-os-*.raucb") }, QDir::Files)) {
                const QString build = osBundleBuild(f.fileName());
                if (!validBuild(build)) continue;
                QString notes;
                QFile side(f.absolutePath() + QLatin1Char('/') + f.completeBaseName() + QStringLiteral(".json"));
                if (side.size() < 65536 && side.open(QIODevice::ReadOnly))
                    notes = QJsonDocument::fromJson(side.readAll()).object().value(QStringLiteral("notes")).toString();
                osList.append(QVariantMap{
                    { QStringLiteral("path"), f.absoluteFilePath() }, { QStringLiteral("file"), f.fileName() },
                    { QStringLiteral("device"), dev }, { QStringLiteral("build"), build },
                    { QStringLiteral("buildText"), prettyBuild(build) }, { QStringLiteral("notes"), notes },
                    { QStringLiteral("size"), f.size() }, { QStringLiteral("newer"), newerOs(build) },
                    { QStringLiteral("current"), build == osBuild_ } });
            }
        }
    }
    const auto byBuild = [](const QVariant &a, const QVariant &b) {
        return a.toMap().value(QStringLiteral("build")).toString() > b.toMap().value(QStringLiteral("build")).toString();
    };
    std::sort(list.begin(), list.end(), byBuild);
    std::sort(osList.begin(), osList.end(), byBuild);
    if (list != usbUpdates_ || osList != osUsbUpdates_ || present != usbPresent_) {
        usbUpdates_ = list;
        osUsbUpdates_ = osList;
        usbPresent_ = present;
        if (!list.isEmpty() || !osList.isEmpty())
            log::info("UPDATE", QStringLiteral("found %1 app / %2 OS update file(s) on USB").arg(list.size()).arg(osList.size()));
        emit usbUpdatesChanged();
    }
}

// ---------------------------------------------------------------- ネットの更新元
QString UpdateManager::setLanUrl(const QString &url) {
    const bool reset = url.trimmed().isEmpty();
    const QString u = reset ? QString::fromLatin1(kServerUrl) : normalizeUrl(url, QStringLiteral("http"));
    if (u.isEmpty()) return QStringLiteral("アドレスの形が正しくありません(例: 192.168.1.10:8765)");
    if (u == lanUrl_) return QString();
    lanUrl_ = u;
    QSettings store = openStore();
    if (reset) store.remove(kLanKey);
    else store.setValue(kLanKey, u);
    log::info("UPDATE", QStringLiteral("LAN server: %1").arg(u));
    emit sourceChanged();
    return QString();
}

QString UpdateManager::setOutsideUrl(const QString &url) {
    const QString u = normalizeUrl(url, QStringLiteral("https"));
    if (u.isEmpty() && !url.trimmed().isEmpty()) return QStringLiteral("アドレスの形が正しくありません(例: update.example.com)");
    // 合言葉を平文で流さないため、https だけにする
    if (!u.isEmpty() && !u.startsWith(QStringLiteral("https://"))) return QStringLiteral("外からのアドレスは https:// だけ使えます");
    if (u == outsideUrl_) return QString();
    outsideUrl_ = u;
    openStore().setValue(kOutsideKey, u);
    log::info("UPDATE", QStringLiteral("outside server: %1").arg(u.isEmpty() ? QStringLiteral("(none)") : u));
    emit sourceChanged();
    return QString();
}

QString UpdateManager::setCarKey(const QString &key) {
    QString k;
    for (const QChar c : key.toUpper())
        if ((c >= QLatin1Char('A') && c <= QLatin1Char('Z')) || (c >= QLatin1Char('0') && c <= QLatin1Char('9'))) k += c;
    if (!k.isEmpty() && k.size() != 16) return QStringLiteral("合言葉は 16 文字です(今は %1 文字)").arg(k.size());
    if (k == carKey_) return QString();
    carKey_ = k;
    openStore().setValue(kCarKey, k);
    log::info("UPDATE", k.isEmpty() ? QStringLiteral("car key removed") : QStringLiteral("car key set"));
    emit sourceChanged();
    return QString();
}

void UpdateManager::setAutoCheck(bool on) {
    if (on == autoCheck_) return;
    autoCheck_ = on;
    openStore().setValue(kAutoKey, on);
    if (on) autoTimer_.start(kFirstCheckMs);
    else autoTimer_.stop();
    emit sourceChanged();
}

// 試す順。家の中 → 外から(合言葉が無ければ、必ず断られるので試さない)
QList<UpdateManager::Source> UpdateManager::sources() const {
    if (!envUrl_.isEmpty()) return { { envUrl_, QStringLiteral("OPENCRUISE_UPDATE_URL"), envUrl_.startsWith(QStringLiteral("https://")) } };
    QList<Source> list = { { lanUrl_, QStringLiteral("家の中"), false } };
    if (!outsideUrl_.isEmpty() && !carKey_.isEmpty()) list.append({ outsideUrl_, QStringLiteral("外から"), true });
    return list;
}

QNetworkRequest UpdateManager::requestFor(const Source &source, const QString &file) const {
    QNetworkRequest req(QUrl(source.url + QLatin1Char('/') + QString::fromUtf8(QUrl::toPercentEncoding(file))));
    req.setAttribute(QNetworkRequest::CacheLoadControlAttribute, QNetworkRequest::AlwaysNetwork);
    // 転送先(別のホスト)へ合言葉を送らない
    req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::SameOriginRedirectPolicy);
    // 圧縮すると、続きから取るときの位置がずれる
    req.setRawHeader("Accept-Encoding", "identity");
    if (source.outside && !carKey_.isEmpty() && source.url.startsWith(QStringLiteral("https://"))) req.setRawHeader("X-OpenCruise-Key", carKey_.toLatin1());
    return req;
}

// ---------------------------------------------------------------- ネットの確認
void UpdateManager::checkNetwork() { startCheck(false); }

void UpdateManager::startCheck(bool automatic) {
    // 更新の途中・入れ終わって再起動を待っているときは、自動では確かめない
    if (automatic && state_ != QStringLiteral("idle") && state_ != QStringLiteral("error")) { autoTimer_.start(kRetryCheckMs); return; }
    ++checkSerial_;
    if (check_) check_->abort();   // 前の確認(自動)の途中なら、やり直す
    netStatus_ = QStringLiteral("確認しています…");
    emit netUpdateChanged();
    checkSource(sources(), 0, automatic, QString());
}

void UpdateManager::checkSource(const QList<Source> &list, int index, bool automatic, const QString &problems) {
    const Source source = list.at(index);
    QNetworkRequest req = requestFor(source, QStringLiteral("index.json"));
    // 家の中は、外にいるときに待たされないよう短く
    req.setTransferTimeout(source.outside || list.size() == 1 ? 12000 : 4000);
    QNetworkReply *r = net_.get(req);
    check_ = r;
    const int serial = checkSerial_;
    connect(r, &QNetworkReply::finished, this, [this, r, list, index, automatic, problems, source, serial]() {
        r->deleteLater();
        if (serial != checkSerial_) return;   // やり直した
        check_ = nullptr;
        const QByteArray body = r->read(1 << 20);
        // 店の Wi-Fi のログイン画面など、別のものが返ることがあるので、JSON のときだけ届いたとみなす
        const bool json = r->error() == QNetworkReply::NoError && QJsonDocument::fromJson(body).isObject();
        if (json) {
            foundAt_ = index;
            applyIndex(body, source);
            notifyFound(automatic);
            finishCheck(true);
            return;
        }
        const QString problem = r->error() == QNetworkReply::NoError ? QStringLiteral("更新サーバーではないものが応答しました") : problemText(r);
        log::info("UPDATE", QStringLiteral("check %1 failed: %2").arg(source.url, r->error() == QNetworkReply::NoError ? QStringLiteral("not JSON") : r->errorString()));
        const QString all = (problems.isEmpty() ? QString() : problems + QStringLiteral(" / ")) + source.name + QStringLiteral(": ") + problem;
        if (index + 1 < list.size()) { checkSource(list, index + 1, automatic, all); return; }
        // 自動の確認で届かなかったときは、前に見つけた版の表示を残す(車で出かけただけで消さない)
        if (!automatic) {
            netUpdate_.clear();
            netOsUpdate_.clear();
        }
        QString text = QStringLiteral("更新元に届きません(%1)").arg(all);
        if (envUrl_.isEmpty() && !outsideUrl_.isEmpty() && carKey_.isEmpty()) text += QStringLiteral("。外から使うには合言葉を入れてください");
        netStatus_ = text;
        const int status = r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        // 合言葉が違うときに 5 分ごとに繰り返すと、サーバーに止められるので、届いたときと同じ間をあける
        finishCheck(status == 401 || status == 429);
    });
}

void UpdateManager::finishCheck(bool reached) {
    if (autoCheck_) autoTimer_.start(reached ? kNextCheckMs : kRetryCheckMs);
    emit netUpdateChanged();
}

void UpdateManager::applyIndex(const QByteArray &json, const Source &source) {
    const QJsonObject index = QJsonDocument::fromJson(json).object();
    const auto entryOf = [](const QJsonObject &o) {
        const QString build = o.value(QStringLiteral("build")).toString();
        const QString file = o.value(QStringLiteral("file")).toString();
        return validBuild(build) && !file.isEmpty() && !file.contains(QLatin1Char('/')) && !file.startsWith(QLatin1Char('.'))
                   ? o.toVariantMap() : QVariantMap();
    };
    netUpdate_ = entryOf(index.value(QStringLiteral("app")).toObject());
    // OS の更新は、A/B に対応した OS のときだけ出す
    netOsUpdate_ = osSupported_ ? entryOf(index.value(QStringLiteral("os")).toObject()) : QVariantMap();
    QStringList found;
    if (!netUpdate_.isEmpty()) {
        const QString build = netUpdate_.value(QStringLiteral("build")).toString();
        netUpdate_.insert(QStringLiteral("buildText"), prettyBuild(build));
        netUpdate_.insert(QStringLiteral("newer"), newer(build));
        netUpdate_.insert(QStringLiteral("current"), build == currentBuild_);
        if (newer(build)) found << QStringLiteral("アプリ");
    }
    if (!netOsUpdate_.isEmpty()) {
        const QString build = netOsUpdate_.value(QStringLiteral("build")).toString();
        netOsUpdate_.insert(QStringLiteral("buildText"), prettyBuild(build));
        netOsUpdate_.insert(QStringLiteral("newer"), newerOs(build));
        netOsUpdate_.insert(QStringLiteral("current"), build == osBuild_);
        if (newerOs(build)) found << QStringLiteral("OS");
    }
    if (netUpdate_.isEmpty() && netOsUpdate_.isEmpty()) netStatus_ = QStringLiteral("更新元に更新ファイルがありません");
    else if (found.isEmpty()) netStatus_ = QStringLiteral("最新です");
    else netStatus_ = QStringLiteral("新しい版があります(%1)").arg(found.join(QStringLiteral("・")));
    netStatus_ += QStringLiteral(" ・ %1 ・ %2").arg(source.name, QTime::currentTime().toString(QStringLiteral("H:mm")));
    log::info("UPDATE", QStringLiteral("server %1 has app %2 / OS %3")
                            .arg(source.url, netUpdate_.value(QStringLiteral("build")).toString(),
                                 netOsUpdate_.value(QStringLiteral("build")).toString()));
}

// 新しい版が見つかったことを通知する(自動の確認のときだけ。同じ版は起動ごとに 1 回)
void UpdateManager::notifyFound(bool automatic) {
    QStringList what;
    const auto add = [&](const QVariantMap &entry, QString &notified, bool pending, const QString &name) {
        const QString build = entry.value(QStringLiteral("build")).toString();
        if (!entry.value(QStringLiteral("newer")).toBool() || build == notified || pending) return;
        notified = build;
        what << name + QLatin1Char(' ') + prettyBuild(build);
    };
    add(netUpdate_, notifiedApp_, job_ == QStringLiteral("app") && netUpdate_.value(QStringLiteral("build")).toString() == pendingBuild_, QStringLiteral("アプリ"));
    add(netOsUpdate_, notifiedOs_, rebootRequired_, QStringLiteral("OS"));
    if (!automatic || what.isEmpty()) return;   // 手で確かめたときは、設定画面に出ている
    log::info("UPDATE", QStringLiteral("notifying about a new version"));
    NotificationManager::notify(QStringLiteral("新しい版があります"),
                                what.join(QStringLiteral(" ・ ")) + QStringLiteral("(設定 > システム > アップデート で入れられます)"),
                                NotificationManager::Info, QStringLiteral("system_update"), 8000);
}

// ---------------------------------------------------------------- ネットからダウンロード
void UpdateManager::installNetwork() { startDownload(netUpdate_, false); }

void UpdateManager::installOsNetwork() {
    if (!osSupported_) return;
    startDownload(netOsUpdate_, true);
}

void UpdateManager::startDownload(const QVariantMap &entry, bool os) {
    if (state_ == QStringLiteral("downloading") || state_ == QStringLiteral("installing") || reply_) return;
    const QString file = entry.value(QStringLiteral("file")).toString();
    if (file.isEmpty()) return;
    cancelled_ = false;
    diskError_ = false;
    downloadRestarted_ = false;
    ++serial_;
    job_ = os ? QStringLiteral("os") : QStringLiteral("app");
    downloadOs_ = os;
    downloadFile_ = file;
    downloadSize_ = std::max<qint64>(0, entry.value(QStringLiteral("size")).toLongLong());
    downloadTries_ = 0;
    downloadSource_ = foundAt_;   // 確認で届いた更新元から始める
    expectSha_ = entry.value(QStringLiteral("sha256")).toString().toLatin1().toLower();
    const QString dirPath = appPath(QStringLiteral("download"));
    QDir().mkpath(dirPath);
    downloadPath_ = dirPath + QLatin1Char('/') + file;
    // 途中までのファイルの名前には sha256 の頭を入れる(同じ名前で中身の違うものの続きを、つなげてしまわないように)
    const QString partName = file + QLatin1Char('.') + QString::fromLatin1(expectSha_.left(12)) + QStringLiteral(".part");
    const QDir dir(dirPath);
    for (const QString &f : dir.entryList(QDir::Files | QDir::Hidden))
        if (f != partName || expectSha_.isEmpty()) QFile::remove(dir.filePath(f));   // 別の版の残りを消す
    // OS の更新ファイルは大きい(数百 MB)ので、置き場所に入るかを先に確かめる
    const qint64 have = QFileInfo(dir.filePath(partName)).size();
    const qint64 need = std::max<qint64>(0, downloadSize_ - have);
    const qint64 avail = QStorageInfo(dirPath).bytesAvailable();
    if (downloadSize_ > 0 && avail >= 0 && avail < need + 64LL * 1024 * 1024) {
        fail(QStringLiteral("空きが足りません(要るのは %1 MB、空きは %2 MB)")
                 .arg((need + 64LL * 1024 * 1024) / 1048576).arg(avail / 1048576));
        return;
    }
    delete download_;
    download_ = new QFile(dir.filePath(partName), this);
    if (!download_->open(QIODevice::ReadWrite)) {   // ReadWrite: 前の中身を残して開く
        const QString name = download_->fileName();
        closeDownload(false);
        fail(QStringLiteral("ダウンロード先に書けません: %1").arg(name));
        return;
    }
    if (downloadSize_ > 0 && download_->size() > downloadSize_) download_->resize(0);
    if (download_->size() > 0) log::info("UPDATE", QStringLiteral("resuming %1 at %2 bytes").arg(file).arg(download_->size()));
    setProgress(0);
    stage_ = 1;
    setState(QStringLiteral("downloading"), os ? QStringLiteral("OS をダウンロードしています") : QStringLiteral("ダウンロードしています"));
    requestDownload();
}

// 持っている分の続きを取る
void UpdateManager::requestDownload() {
    downloadHave_ = download_->size();
    download_->seek(downloadHave_);
    if (downloadSize_ > 0 && downloadHave_ == downloadSize_) { verifyDownload(); return; }   // もう全部ある
    const QList<Source> list = sources();
    const Source source = list.at(downloadSource_ % list.size());
    QNetworkRequest req = requestFor(source, downloadFile_);
    req.setTransferTimeout(20000);
    if (downloadHave_ > 0) req.setRawHeader("Range", "bytes=" + QByteArray::number(downloadHave_) + "-");
    log::info("UPDATE", QStringLiteral("downloading %1 from %2 (offset %3)").arg(downloadFile_, source.url).arg(downloadHave_));
    QNetworkReply *r = net_.get(req);
    reply_ = r;
    connect(r, &QNetworkReply::metaDataChanged, this, [this, r]() {
        // 続きからに対応していない相手は、最初から全部送ってくる(200)
        if (r == reply_ && download_ && downloadHave_ > 0 && r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt() == 200) {
            download_->resize(0);
            download_->seek(0);
            downloadHave_ = 0;
        }
    });
    connect(r, &QNetworkReply::readyRead, this, [this, r]() {
        if (r != reply_ || !download_) return;
        const int status = r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        if (status != 200 && status != 206) return;   // エラーのページは書かない
        const QByteArray data = r->readAll();
        if (data.isEmpty()) return;
        if (download_->write(data) != data.size()) { diskError_ = true; r->abort(); return; }
        downloadTries_ = 0;
        if (downloadSize_ > 0) setProgress(std::min(1.0, double(download_->pos()) / double(downloadSize_)));
    });
    connect(r, &QNetworkReply::finished, this, [this, r]() {
        if (r == reply_) downloadFinished();
        else r->deleteLater();
    });
}

void UpdateManager::downloadFinished() {
    QNetworkReply *r = reply_;
    reply_ = nullptr;
    r->deleteLater();
    if (cancelled_ || !download_) return;   // cancel() が片付ける
    const int status = r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    if (!diskError_ && (status == 200 || status == 206)) {
        const QByteArray rest = r->readAll();
        if (!rest.isEmpty() && download_->write(rest) != rest.size()) diskError_ = true;
    }
    if (!download_->flush()) diskError_ = true;
    if (diskError_) {
        closeDownload(true);
        fail(QStringLiteral("ダウンロードしたものを書き込めませんでした(空きを確かめてください)"));
        return;
    }
    if (status == 416) download_->resize(0);   // 続きの位置が合わない。最初から取り直す
    const bool complete = downloadSize_ <= 0 || download_->size() == downloadSize_;
    if (r->error() == QNetworkReply::NoError && complete) { verifyDownload(); return; }
    if (downloadSize_ > 0 && download_->size() > downloadSize_) download_->resize(0);   // 更新元のファイルが変わった
    retryDownload(r->error() == QNetworkReply::NoError ? QStringLiteral("途中で切れました") : problemText(r));
}

// 切れたら、少し待って続きから。家を出た・着いたときのために、更新元を交互に変える
void UpdateManager::retryDownload(const QString &reason) {
    ++downloadTries_;
    log::warn("UPDATE", QStringLiteral("download interrupted at %1 / %2 bytes (%3)").arg(download_->size()).arg(downloadSize_).arg(reason));
    if (downloadTries_ >= kDownloadTries) {
        const qint64 have = download_->size();
        closeDownload(expectSha_.isEmpty());
        fail(QStringLiteral("ダウンロードできませんでした(%1)%2").arg(reason, have > 0 && !expectSha_.isEmpty()
                 ? QStringLiteral("。%1 MB まで取ってあるので、もう一度押すと続きから始めます").arg(have / 1048576) : QString()));
        return;
    }
    ++downloadSource_;
    setState(QStringLiteral("downloading"), QStringLiteral("つなぎ直しています(%1)").arg(reason));
    const int serial = serial_;
    QTimer::singleShot(std::min(2000 * downloadTries_, 10000), this, [this, serial]() {
        if (serial != serial_ || !download_) return;
        setState(QStringLiteral("downloading"), downloadOs_ ? QStringLiteral("OS をダウンロードしています") : QStringLiteral("ダウンロードしています"));
        requestDownload();
    });
}

void UpdateManager::closeDownload(bool removeFile) {
    if (!download_) return;
    download_->close();
    if (removeFile) download_->remove();
    download_->deleteLater();
    download_ = nullptr;
}

void UpdateManager::verifyDownload() {
    const QString part = download_->fileName();
    download_->close();   // 壊れていたら、同じファイルをもう一度開いて最初から取り直す
    stage_ = 2;
    setState(QStringLiteral("downloading"), QStringLiteral("ダウンロードしたファイルを確かめています"));
    const int serial = serial_;
    const bool resumed = downloadHave_ > 0;
    hashFile(part, [this, part, serial, resumed](const QByteArray &sha) {
        if (serial != serial_) return;
        if (!expectSha_.isEmpty() && sha != expectSha_) {
            // 続きからつないだものなら、前の分が壊れていた(電源が切れたなど)かもしれないので、一度だけ最初から取り直す
            if (resumed && !downloadRestarted_ && download_->open(QIODevice::ReadWrite | QIODevice::Truncate)) {
                log::warn("UPDATE", QStringLiteral("resumed download is corrupted; starting over"));
                downloadRestarted_ = true;
                stage_ = 1;
                setProgress(0);
                setState(QStringLiteral("downloading"), QStringLiteral("最初からダウンロードし直しています"));
                requestDownload();
                return;
            }
            closeDownload(true);
            fail(QStringLiteral("ダウンロードしたファイルが壊れています(sha256 が合いません)"));
            return;
        }
        closeDownload(false);
        QFile::remove(downloadPath_);
        QFile::rename(part, downloadPath_);
        // installFile は idle のときだけ始まる。ここで setState(idle) を通知すると、画面の「作業中」の表示が一瞬消えて
        // 作り直されるので、通知せずに状態だけ戻す(すぐ installFile が installing を通知する)
        state_ = QStringLiteral("idle");
        if (downloadOs_) installOsFile(downloadPath_);
        else installFile(downloadPath_);
    });
}

void UpdateManager::cancel() {
    if (finalizing_) return;   // 版の切り替えは、途中で止めると半端になるので最後までやる(短い)
    cancelled_ = true;
    ++serial_;
    for (QThread *t : std::as_const(workers_)) t->requestInterruption();   // 確認(sha256)の途中なら読むのをやめる
    if (reply_) reply_->abort();
    closeDownload(true);
    QDir(appPath(QStringLiteral("tmp"))).removeRecursively();
    setProgress(-1);
    setState(QStringLiteral("idle"), QStringLiteral("やめました"));
}

// ---------------------------------------------------------------- 入れる
void UpdateManager::runTar(const QStringList &args, std::function<void(bool, const QString &)> done) {
    auto *p = new QProcess(this);
    const int serial = serial_;
    connect(p, &QProcess::finished, this, [this, p, done, serial](int code, QProcess::ExitStatus st) {
        const QString err = QString::fromUtf8(p->readAllStandardError()).trimmed();
        p->deleteLater();
        if (serial != serial_) return;   // やめた
        done(st == QProcess::NormalExit && code == 0, err);
    });
    connect(p, &QProcess::errorOccurred, this, [this, p, done, serial](QProcess::ProcessError e) {
        if (e != QProcess::FailedToStart) return;
        p->deleteLater();
        if (serial != serial_) return;
        done(false, QStringLiteral("tar を起動できません"));
    });
#ifdef Q_OS_LINUX
    // tar と gzip は CPU とディスクを使い切るので、画面・タッチ(同じ CPU・ディスクを使う)が止まらないよう後回しにする。
    // 子プロセスの exec 前に呼ばれる(async-signal-safe な呼び出しだけ)。ioprio は I/O スケジューラが対応していれば効く
    p->setChildProcessModifier([]() {
        ::setpriority(PRIO_PROCESS, 0, 19);
        ::syscall(SYS_ioprio_set, 1 /* IOPRIO_WHO_PROCESS */, 0, (2 << 13) | 7 /* ベストエフォートの最低 */);
    });
#endif
    p->start(QStringLiteral("tar"), args);
}

// 止まりうる処理を別スレッドで行い、終わったら画面のスレッドで done を呼ぶ(work の中で画面の QObject に触らない)
void UpdateManager::runWorker(std::function<void()> work, std::function<void()> done) {
    QThread *t = QThread::create(std::move(work));
    workers_.append(t);
    connect(t, &QThread::finished, this, [this, t, done = std::move(done)]() {
        workers_.removeOne(t);
        t->deleteLater();
        if (done) done();
    });
    t->start();
}

// 大きなファイルの sha256 を別スレッドで求める(USB・SD の読み取りで画面を止めない)。
// 読めなかった・やめたときは、空の QByteArray で done を呼ぶ
void UpdateManager::hashFile(const QString &path, std::function<void(const QByteArray &)> done) {
    auto result = std::make_shared<QByteArray>();
    const int serial = serial_;
    runWorker([this, path, result, serial]() {
        QFile file(path);
        if (!file.open(QIODevice::ReadOnly)) return;
        QCryptographicHash hash(QCryptographicHash::Sha256);
        const qint64 total = std::max<qint64>(1, file.size());
        QElapsedTimer sinceReport;
        sinceReport.start();
        while (!file.atEnd()) {
            if (QThread::currentThread()->isInterruptionRequested()) return;   // cancel()
            const QByteArray chunk = file.read(1 << 20);
            if (chunk.isEmpty()) return;   // 読み取りエラー
            hash.addData(chunk);
            if (sinceReport.elapsed() >= 100) {   // 進み具合は 0.1 秒ごとに知らせる(知らせすぎて画面を忙しくしない)
                sinceReport.restart();
                const double p = double(file.pos()) / double(total);
                QMetaObject::invokeMethod(this, [this, p, serial]() { if (serial == serial_) setProgress(p); },
                                          Qt::QueuedConnection);
            }
        }
        *result = hash.result().toHex();
    }, [result, done = std::move(done)]() { done(*result); });
}

void UpdateManager::installFile(const QString &path) {
    if (state_ == QStringLiteral("downloading") || state_ == QStringLiteral("installing")) return;
    if (!QFileInfo(path).isReadable()) { fail(QStringLiteral("更新ファイルが読めません: %1").arg(path)); return; }
    cancelled_ = false;
    ++serial_;
    job_ = QStringLiteral("app");
    log::info("UPDATE", QStringLiteral("installing %1").arg(path));
    const QString tmp = appPath(QStringLiteral("tmp"));
    QDir(tmp).removeRecursively();
    QDir().mkpath(tmp);
    setProgress(-1);
    stage_ = 2;
    setState(QStringLiteral("installing"), QStringLiteral("更新ファイルを開いています"));
    runTar({ QStringLiteral("-xf"), path, QStringLiteral("-C"), tmp, QStringLiteral("manifest.json"), QStringLiteral("payload.tar.gz") },
           [this, tmp, path](bool ok, const QString &err) {
               if (!ok) { fail(QStringLiteral("更新ファイルを開けません(%1)").arg(err)); return; }
               // 署名は無いこともあるので別に取り出す(無ければ失敗するだけ。無いことの扱いは continueInstall)
               runTar({ QStringLiteral("-xf"), path, QStringLiteral("-C"), tmp, QStringLiteral("manifest.sig") },
                      [this, tmp](bool, const QString &) { continueInstall(tmp); });
           });
}

void UpdateManager::continueInstall(const QString &tmpDir) {
    QFile mf(tmpDir + QStringLiteral("/manifest.json"));
    if (!mf.open(QIODevice::ReadOnly)) { fail(QStringLiteral("更新ファイルに manifest.json がありません")); return; }
    const QByteArray manifest = mf.readAll();
    QByteArray signature;
    QFile sf(tmpDir + QStringLiteral("/manifest.sig"));
    if (sf.open(QIODevice::ReadOnly)) signature = sf.read(4096);
    switch (verifyUpdateSignature(manifest, signature, publicKeyPath_)) {
    case SignatureResult::Valid: log::info("UPDATE", QStringLiteral("signature OK")); break;
    case SignatureResult::NoKey: log::warn("UPDATE", QStringLiteral("signature not checked (no app-update.pub.pem in this version)")); break;
    case SignatureResult::Missing:
        fail(QStringLiteral("署名が無い更新ファイルなので入れません。scripts/build-os.sh で作ったものを使ってください"));
        return;
    case SignatureResult::Invalid:
        fail(QStringLiteral("署名が合わない更新ファイルなので入れません(この車の版とは別の鍵で作られたか、書き換えられています)"));
        return;
    case SignatureResult::BadKey:
        fail(QStringLiteral("署名を確かめる鍵が読めないので入れません(app-update.pub.pem)"));
        return;
    }
    const QJsonObject m = QJsonDocument::fromJson(manifest).object();
    const QString build = m.value(QStringLiteral("build")).toString();
    if (m.value(QStringLiteral("format")).toInt() != 1 || !validBuild(build)) {
        fail(QStringLiteral("この更新ファイルの形式には対応していません"));
        return;
    }
    const QByteArray want = m.value(QStringLiteral("payloadSha256")).toString().toLatin1().toLower();
    stage_ = 2;
    setState(QStringLiteral("installing"), QStringLiteral("壊れていないか確かめています"));
    const int serial = serial_;
    hashFile(tmpDir + QStringLiteral("/payload.tar.gz"), [this, tmpDir, build, want, serial](const QByteArray &sha) {
        if (serial != serial_) return;
        if (sha.isEmpty() || sha != want) { fail(QStringLiteral("更新ファイルが壊れています(sha256 が合いません)")); return; }
        const QString newDir = appPath(QStringLiteral("versions/") + build + QStringLiteral(".new"));
        QDir(newDir).removeRecursively();
        QDir().mkpath(newDir);
        setProgress(-1);
        stage_ = 3;
        setState(QStringLiteral("installing"), QStringLiteral("展開しています"));
        runTar({ QStringLiteral("-xzf"), tmpDir + QStringLiteral("/payload.tar.gz"), QStringLiteral("-C"), newDir },
               [this, build, newDir](bool ok, const QString &err) {
                   if (!ok) { QDir(newDir).removeRecursively(); fail(QStringLiteral("展開できませんでした(%1)").arg(err)); return; }
                   finishInstall(build, newDir);
               });
    });
}

void UpdateManager::finishInstall(const QString &build, const QString &newDir) {
    // 版を置く・current を切り替える(sync)・古い版を消す は、ディスクが遅いと数秒かかる。画面のスレッドでやると
    // その間バーも操作も止まるので、別スレッドで行う。途中でやめると半端になるので、この間は cancel() を受けない
    finalizing_ = true;
    setProgress(-1);
    stage_ = 4;
    setState(QStringLiteral("installing"), QStringLiteral("起動する版を切り替えています"));
    auto err = std::make_shared<QString>();
    runWorker([this, build, newDir, err]() { *err = switchVersion(build, newDir); },
              [this, build, err]() {
                  finalizing_ = false;
                  if (!err->isEmpty()) { fail(*err); return; }
                  pendingBuild_ = build;
                  setProgress(-1);
                  log::info("UPDATE", QStringLiteral("installed build %1; restart to apply").arg(build));
                  setState(QStringLiteral("ready"), QStringLiteral("%1 の版を入れました。再起動すると反映されます").arg(prettyBuild(build)));
                  scanUsb();   // 「今の版」の印を付け直す(再起動まではまだ前の版)
              });
}

// finishInstall の中身(別スレッドで動く: 画面の QObject・メンバーの書き換えをしない。読むのは起動時に決まる値だけ)
QString UpdateManager::switchVersion(const QString &build, const QString &newDir) {
    if (!QFileInfo(newDir + QStringLiteral("/usr/bin/opencruise")).isExecutable()) {
        QDir(newDir).removeRecursively();
        return QStringLiteral("更新ファイルにアプリが入っていません");
    }
    const QString rel = QStringLiteral("versions/") + build;
    const QString finalDir = appPath(rel);
    // 同じ版を入れ直すとき: 前のものは名前を変えてから消す(動いている版でも、開いているファイルは消えない)
    if (QFileInfo::exists(finalDir)) {
        const QString old = finalDir + QStringLiteral(".old");
        QDir(old).removeRecursively();
        QDir().rename(finalDir, old);
    }
    if (!QDir().rename(newDir, finalDir)) return QStringLiteral("展開した版を置けませんでした");
    if (!pointCurrentTo(rel)) return QStringLiteral("起動する版を切り替えられませんでした");
    QFile::remove(appPath(QStringLiteral("tries")));
    QFile::remove(appPath(QStringLiteral("bad")));
    QDir(appPath(QStringLiteral("tmp"))).removeRecursively();
    cleanupVersions();
    return QString();
}

// 残す版: current・good・今動いている版。それ以外(古い版・途中で止まった .new / .old)は消す
void UpdateManager::cleanupVersions() {
    QStringList keep = { linkTarget(QStringLiteral("current")), readTrimmed(appPath(QStringLiteral("good"))) };
    if (runningUpdate_) keep << QStringLiteral("versions/") + exeVersion_;
    const QDir vdir(appPath(QStringLiteral("versions")));
    for (const QString &d : vdir.entryList(QDir::Dirs | QDir::NoDotAndDotDot)) {
        if (keep.contains(QStringLiteral("versions/") + d)) continue;
        QDir(vdir.filePath(d)).removeRecursively();
    }
    QDir(appPath(QStringLiteral("download"))).removeRecursively();
}

void UpdateManager::rollback() {
    if (state_ == QStringLiteral("downloading") || state_ == QStringLiteral("installing")) return;
    const QString cur = linkTarget(QStringLiteral("current"));
    const QString good = readTrimmed(appPath(QStringLiteral("good")));
    QString to;
    if (!good.isEmpty() && good != cur && QFileInfo(appPath(good) + QStringLiteral("/usr/bin/opencruise")).isExecutable()) {
        if (!pointCurrentTo(good)) { fail(QStringLiteral("前の版に切り替えられませんでした")); return; }
        to = good.section(QLatin1Char('/'), -1);
    } else {
        QFile::remove(appPath(QStringLiteral("current")));
        to = builtinBuild_;
    }
    QFile::remove(appPath(QStringLiteral("tries")));
    pendingBuild_ = to;
    log::info("UPDATE", QStringLiteral("rolled back to %1; restart to apply").arg(to.isEmpty() ? QStringLiteral("builtin") : to));
    setState(QStringLiteral("ready"), QStringLiteral("前の版(%1)に戻しました。再起動すると反映されます")
                                          .arg(to.isEmpty() ? QStringLiteral("OS に入っている版") : prettyBuild(to)));
}

void UpdateManager::markGood() {
    const QString cur = linkTarget(QStringLiteral("current"));
    if (cur.isEmpty() || cur != QStringLiteral("versions/") + exeVersion_) return;   // 切り替え済み・戻した後
    if (readTrimmed(appPath(QStringLiteral("good"))) == cur) return;
    writeText(appPath(QStringLiteral("good")), cur);
    QFile::remove(appPath(QStringLiteral("tries")));
    log::info("UPDATE", QStringLiteral("build %1 marked as good").arg(currentBuild_));
    cleanupVersions();
}

// ---------------------------------------------------------------- OS(RAUC)
void UpdateManager::installOsFile(const QString &path) {
    if (!osSupported_) { fail(QStringLiteral("この OS は OS の更新(A/B)に対応していません。一度 OS を書き込み直してください")); return; }
    if (state_ == QStringLiteral("downloading") || state_ == QStringLiteral("installing") || rauc_) return;
    if (!QFileInfo(path).isReadable()) { fail(QStringLiteral("OS の更新ファイルが読めません: %1").arg(path)); return; }
    cancelled_ = false;
    ++serial_;
    job_ = QStringLiteral("os");
    const QString build = osBundleBuild(QFileInfo(path).fileName());
    log::info("UPDATE", QStringLiteral("installing OS bundle %1 (running slot %2)").arg(path, osSlot_));
    // RAUC が署名と中身を確かめてから、動いていない方の面へ書く。途中ではやめられない(RAUC にやめる操作が無い)
    finalizing_ = true;
    setProgress(-1);
    stage_ = 3;
    setState(QStringLiteral("installing"), QStringLiteral("OS を確かめて書き込んでいます(数分かかります)"));
    rauc_ = new QProcess(this);
    rauc_->setProcessChannelMode(QProcess::MergedChannels);
    auto lastLine = std::make_shared<QString>();
    connect(rauc_, &QProcess::readyRead, this, [this, lastLine]() {
        static const QRegularExpression pct(QStringLiteral("^\\s*(\\d{1,3})%\\s*(.*)$"));
        while (rauc_ && rauc_->canReadLine()) {
            const QString line = QString::fromUtf8(rauc_->readLine()).trimmed();
            if (line.isEmpty()) continue;
            const QRegularExpressionMatch m = pct.match(line);
            if (m.hasMatch()) setProgress(std::clamp(m.captured(1).toInt(), 0, 100) / 100.0);
            *lastLine = line;
            log::info("UPDATE", QStringLiteral("rauc: %1").arg(line));
        }
    });
    connect(rauc_, &QProcess::finished, this, [this, build, lastLine](int code, QProcess::ExitStatus st) {
        const QString rest = QString::fromUtf8(rauc_->readAll()).trimmed();
        if (!rest.isEmpty()) { *lastLine = rest.section(QLatin1Char('\n'), -1); log::info("UPDATE", QStringLiteral("rauc: %1").arg(rest)); }
        rauc_->deleteLater();
        rauc_ = nullptr;
        finalizing_ = false;
        QDir(appPath(QStringLiteral("download"))).removeRecursively();   // ネットから取ったもの(USB のものは消さない)
        if (st != QProcess::NormalExit || code != 0) {
            fail(QStringLiteral("OS を書き込めませんでした(%1)").arg(lastLine->isEmpty() ? QStringLiteral("rauc install が失敗") : *lastLine));
            return;
        }
        rebootRequired_ = true;
        pendingBuild_ = build;
        setProgress(-1);
        log::info("UPDATE", QStringLiteral("OS bundle %1 installed; reboot to apply").arg(build));
        setState(QStringLiteral("ready"), QStringLiteral("OS%1 を入れました。本体を再起動すると、新しい OS で起動します")
                                              .arg(build.isEmpty() ? QString() : QStringLiteral("(%1)").arg(prettyBuild(build))));
    });
    connect(rauc_, &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) {
        if (e != QProcess::FailedToStart || !rauc_) return;
        rauc_->deleteLater();
        rauc_ = nullptr;
        finalizing_ = false;
        fail(QStringLiteral("rauc を起動できません"));
    });
    rauc_->start(QStringLiteral("rauc"), { QStringLiteral("install"), path });
}

void UpdateManager::markOsGood() {
    if (!osSupported_) return;
    auto *p = new QProcess(this);
    p->setProcessChannelMode(QProcess::MergedChannels);
    connect(p, &QProcess::finished, this, [p](int code, QProcess::ExitStatus st) {
        const QString out = QString::fromUtf8(p->readAll()).trimmed();
        if (st == QProcess::NormalExit && code == 0) log::info("UPDATE", QStringLiteral("OS slot marked as good"));
        else log::warn("UPDATE", QStringLiteral("rauc status mark-good failed: %1").arg(out));
        p->deleteLater();
    });
    connect(p, &QProcess::errorOccurred, this, [p](QProcess::ProcessError e) {
        if (e != QProcess::FailedToStart) return;
        log::warn("UPDATE", QStringLiteral("cannot start rauc to mark the OS slot as good"));
        p->deleteLater();
    });
    p->start(QStringLiteral("rauc"), { QStringLiteral("status"), QStringLiteral("mark-good") });
}

void UpdateManager::rebootSystem() {
    log::info("UPDATE", QStringLiteral("rebooting to apply OS build %1").arg(pendingBuild_));
    ::sync();
    // 電源オフ・再起動は polkit(50-opencruise.rules)で opencruise ユーザーに許可してある
    QProcess::startDetached(QStringLiteral("systemctl"), { QStringLiteral("reboot") });
}

void UpdateManager::restartApp() {

    log::info("UPDATE", QStringLiteral("restarting the app to apply build %1").arg(pendingBuild_));
    // systemd(opencruise.service の Restart=on-failure)が起動し直す。opencruise-launch が current の版を選ぶ
    QTimer::singleShot(300, qApp, []() { QCoreApplication::exit(75); });
}

} // namespace opencruise
