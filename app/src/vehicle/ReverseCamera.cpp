/**
 * @file ReverseCamera.cpp
 * @brief バックカメラ(バック信号での切り替えと、UVC カメラの映像)の実装。
 */
#include "ReverseCamera.h"

#include "CameraWorker.h"
#include "core/Log.h"

#include <QCameraFormat>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSettings>
#include <QVariant>
#include <QVideoFrame>
#include <QVideoSink>

#include <algorithm>
#include <cmath>

namespace opencruise {

namespace {
QSettings openStore() {
    return QSettings(QSettings::IniFormat, QSettings::UserScope, QStringLiteral("OpenCruise"), QStringLiteral("OpenCruise"));
}

QString idOf(const QCameraDevice &device) { return QString::fromUtf8(device.id()); }

QString formatText(const QCameraFormat &f) {
    if (f.isNull()) return QStringLiteral("default format");
    return QStringLiteral("%1x%2 %3fps").arg(f.resolution().width()).arg(f.resolution().height()).arg(f.maxFrameRate(), 0, 'f', 0);
}

// 1280x720 以下でいちばん画素数の多い形式。同じならフレームレートの高いもの(30fps を超える分は区別しない)。
// 1280x720 以下が無ければ、いちばん小さいもの
QCameraFormat chooseFormat(const QCameraDevice &device) {
    const QList<QCameraFormat> formats = device.videoFormats();
    QCameraFormat best;
    auto score = [](const QCameraFormat &f) {
        const QSize s = f.resolution();
        return qint64(s.width()) * s.height() * 100 + qint64(std::min(30.f, f.maxFrameRate()));
    };
    for (const QCameraFormat &f : formats) {
        const QSize s = f.resolution();
        if (s.width() > 1280 || s.height() > 720) continue;
        if (best.isNull() || score(f) > score(best)) best = f;
    }
    if (best.isNull()) {
        for (const QCameraFormat &f : formats) {
            if (best.isNull() || qint64(f.resolution().width()) * f.resolution().height()
                                     < qint64(best.resolution().width()) * best.resolution().height())
                best = f;
        }
    }
    return best;
}

// アシスト線の標準の形(手前 0.5 m・奥 2.5 m に、車幅と同じ幅の目印があるとした見え方)
QVariantMap defaultGuide(int depth = 50, int width = 100, int length = 100) {
    const double yNear = 0.97;
    const double yFar = std::max(0.12, yNear - 0.55 * length / 100.0);
    const double halfNear = 0.33 * width / 100.0;
    const double halfFar = std::max(0.03, halfNear - 0.34 * depth / 100.0);
    return {{QStringLiteral("quad"), QVariantList{0.5 - halfNear, yNear, 0.5 + halfNear, yNear, 0.5 + halfFar, yFar, 0.5 - halfFar, yFar}},
            {QStringLiteral("markWidth"), 1.5}, {QStringLiteral("near"), 0.5}, {QStringLiteral("far"), 2.5},
            {QStringLiteral("carWidth"), 1.5}, {QStringLiteral("maxDist"), 2.5}, {QStringLiteral("overhang"), 0.5},
            {QStringLiteral("adjusted"), false}};
}

struct GuideRange { const char *key; double min, max; };
constexpr GuideRange kGuideRanges[] = {{"markWidth", 0.3, 4.0}, {"near", 0.0, 5.0}, {"far", 0.3, 10.0},
                                       {"carWidth", 1.0, 2.6}, {"maxDist", 1.0, 6.0}, {"overhang", 0.0, 2.0}};

// 読み込んだ値の確認。無い・おかしいものは fallback の値にする
QVariantMap sanitizeGuide(const QVariantMap &in, const QVariantMap &fallback) {
    QVariantMap out = fallback;
    const QVariantList quad = in.value(QStringLiteral("quad")).toList();
    bool good = quad.size() == 8;
    QVariantList clean;
    for (const QVariant &v : quad) {
        bool ok = false;
        const double d = v.toDouble(&ok);
        good = good && ok && std::isfinite(d);
        clean << std::clamp(d, -0.5, 1.5);   // 映像の少し外まで置ける
    }
    if (!good) return out;
    out.insert(QStringLiteral("quad"), clean);
    for (const GuideRange &r : kGuideRanges) {
        const QString key = QLatin1String(r.key);
        bool ok = false;
        const double d = in.value(key).toDouble(&ok);
        if (ok && std::isfinite(d)) out.insert(key, std::clamp(d, r.min, r.max));
    }
    if (out.value(QStringLiteral("far")).toDouble() < out.value(QStringLiteral("near")).toDouble() + 0.3)
        out.insert(QStringLiteral("far"), out.value(QStringLiteral("near")).toDouble() + 0.3);
    out.insert(QStringLiteral("adjusted"), in.value(QStringLiteral("adjusted"), true).toBool());
    return out;
}
} // namespace

ReverseCamera::ReverseCamera(QObject *parent) : QObject(parent) {
    const QSettings store = openStore();
    signalSource_ = std::clamp(store.value(QStringLiteral("camera/signalSource"), 0).toInt(), 0, 1);
    autoSwitch_ = store.value(QStringLiteral("camera/autoSwitch"), true).toBool();
    returnDelay_ = std::clamp(store.value(QStringLiteral("camera/returnDelay"), 2).toInt(), 0, 10);
    deviceId_ = store.value(QStringLiteral("camera/deviceId")).toString();
    deviceName_ = store.value(QStringLiteral("camera/deviceName")).toString();
    mirror_ = store.value(QStringLiteral("camera/mirror"), false).toBool();
    guides_ = store.value(QStringLiteral("camera/guides"), true).toBool();
    // 以前の設定(奥行き感・幅・長さ)があれば、その見た目に近い形から始める
    guide_ = sanitizeGuide(QJsonDocument::fromJson(store.value(QStringLiteral("camera/guide")).toString().toUtf8()).object().toVariantMap(),
                           defaultGuide(std::clamp(store.value(QStringLiteral("camera/guideDepth"), 50).toInt(), 0, 100),
                                        std::clamp(store.value(QStringLiteral("camera/guideWidth"), 100).toInt(), 50, 150),
                                        std::clamp(store.value(QStringLiteral("camera/guideLength"), 100).toInt(), 50, 150)));
    guideSteer_ = store.value(QStringLiteral("camera/guideSteer"), true).toBool();
    fill_ = store.value(QStringLiteral("camera/fill"), false).toBool();
    keepWarm_ = store.value(QStringLiteral("camera/keepWarm"), false).toBool();

    holdTimer_.setSingleShot(true);
    connect(&holdTimer_, &QTimer::timeout, this, [this]() {
        holding_ = false;
        updateShown();
    });
    // カメラは専用スレッドで動かす(開く・起動・停止が GUI スレッドを止めないように)
    worker_ = new CameraWorker;   // 親は付けない(スレッドへ移すため)。終了時に deleteLater
    worker_->moveToThread(&workerThread_);
    connect(&workerThread_, &QThread::finished, worker_, &QObject::deleteLater);
    connect(worker_, &CameraWorker::stateChanged, this, &ReverseCamera::onWorkerState);
    connect(worker_, &CameraWorker::firstFrame, this, [this](int generation) {
        if (generation == generation_ && cameraOpen_) setReceiving(true);
    });
    workerThread_.start();

    // 起動の予約は次のイベントループへ回す(画面の切り替えの処理と同じ呼び出しの中で始めない)。
    // 停止は少し遅らせる(切り返しですぐ再びバックに入れたら、開き直さずにそのまま映す)
    startTimer_.setSingleShot(true);
    connect(&startTimer_, &QTimer::timeout, this, [this]() { applyCamera(); });
    stopTimer_.setSingleShot(true);
    connect(&stopTimer_, &QTimer::timeout, this, [this]() {
        if (!(shown_ || keepWarm_)) stopCamera();
    });
    connect(&mediaDevices_, &QMediaDevices::videoInputsChanged, this, [this]() { refreshDevices(); });

    devices_ = QMediaDevices::videoInputs();
    QStringList names;
    for (const QCameraDevice &d : devices_) names << QStringLiteral("%1 (%2)").arg(d.description(), idOf(d));
    log::info("CAMERA", QStringLiteral("video inputs: %1 / selected: %2 / signal source: %3")
                            .arg(names.isEmpty() ? QStringLiteral("none") : names.join(QStringLiteral(", ")),
                                 deviceId_.isEmpty() ? QStringLiteral("auto") : deviceId_,
                                 signalSource_ == 0 ? QStringLiteral("mock (Ctrl+Shift+R)") : QStringLiteral("external")));
    updateCamera();   // keepWarm なら起動時から動かしておく
}

ReverseCamera::~ReverseCamera() {
    stopCamera();
    // 止める指示が終わってからスレッドを閉じる(作業役はスレッドの終了で消える)
    QMetaObject::invokeMethod(worker_, [w = worker_]() { w->stop(); }, Qt::BlockingQueuedConnection);
    workerThread_.quit();
    workerThread_.wait();
}

void ReverseCamera::save(const QString &key, const QVariant &value) {
    openStore().setValue(key, value);
    emit settingsChanged();
}

// ---------------------------------------------------------------- バック信号
void ReverseCamera::setSignalSource(int source) {
    source = std::clamp(source, 0, 1);
    if (source == signalSource_) return;
    signalSource_ = source;
    log::info("CAMERA", QStringLiteral("signal source: %1").arg(source == 0 ? QStringLiteral("mock") : QStringLiteral("external")));
    save(QStringLiteral("camera/signalSource"), signalSource_);
    updateReverse();
}

void ReverseCamera::setMockReverse(bool on) {
    if (on == mockReverse_) return;
    mockReverse_ = on;
    emit reverseChanged();
    updateReverse();
}

void ReverseCamera::setExternalReverse(bool on) {
    if (on == externalReverse_) return;
    externalReverse_ = on;
    updateReverse();
}

void ReverseCamera::updateReverse() {
    const bool now = signalSource_ == 0 ? mockReverse_ : externalReverse_;
    if (now == reverse_) return;
    reverse_ = now;
    log::info("CAMERA", QStringLiteral("reverse signal: %1 (%2)")
                            .arg(now ? QStringLiteral("ON") : QStringLiteral("OFF"),
                                 signalSource_ == 0 ? QStringLiteral("mock") : QStringLiteral("external")));
    if (now) {
        dismissed_ = false;        // バックに入れ直したら、閉じたものもまた出す
        holding_ = false;
        holdTimer_.stop();
    } else if (shown_ && !previewing_) {
        // 切れても、少しの間はそのまま映す(切り返しで何度も切り替わらないように)
        holding_ = returnDelay_ > 0;
        if (holding_) holdTimer_.start(returnDelay_ * 1000);
    }
    emit reverseChanged();
    updateShown();
}

// ---------------------------------------------------------------- 表示の切り替え
void ReverseCamera::setAutoSwitch(bool on) {
    if (on == autoSwitch_) return;
    autoSwitch_ = on;
    save(QStringLiteral("camera/autoSwitch"), autoSwitch_);
    updateShown();
}

void ReverseCamera::setReturnDelay(int seconds) {
    seconds = std::clamp(seconds, 0, 10);
    if (seconds == returnDelay_) return;
    returnDelay_ = seconds;
    save(QStringLiteral("camera/returnDelay"), returnDelay_);
}

void ReverseCamera::setPreview(bool on) {
    if (on == previewing_) return;
    previewing_ = on;
    log::info("CAMERA", QStringLiteral("preview: %1").arg(on ? QStringLiteral("on") : QStringLiteral("off")));
    updateShown();
}

void ReverseCamera::dismiss() {
    if (previewing_) {
        setPreview(false);
        return;
    }
    if (!shown_) return;
    log::info("CAMERA", QStringLiteral("dismissed by the user"));
    dismissed_ = true;
    holding_ = false;
    holdTimer_.stop();
    updateShown();
}

void ReverseCamera::updateShown() {
    const bool want = previewing_ || (autoSwitch_ && !dismissed_ && (reverse_ || holding_));
    if (want != shown_) {
        shown_ = want;
        log::info("CAMERA", QStringLiteral("camera view %1").arg(want ? QStringLiteral("shown") : QStringLiteral("hidden")));
        emit shownChanged();
    } else {
        emit shownChanged();   // previewing の変化を知らせる(shown は同じでも)
    }
    updateCamera();
}

// ---------------------------------------------------------------- カメラの選択
void ReverseCamera::refreshDevices() {
    const QList<QCameraDevice> list = QMediaDevices::videoInputs();
    bool same = list.size() == devices_.size();
    for (int i = 0; same && i < list.size(); ++i) same = list[i].id() == devices_[i].id();
    if (same) return;
    devices_ = list;
    QStringList names;
    for (const QCameraDevice &d : devices_) names << d.description();
    log::info("CAMERA", QStringLiteral("video inputs changed: %1").arg(names.isEmpty() ? QStringLiteral("none") : names.join(QStringLiteral(", "))));
    emit devicesChanged();
    // 動かしているカメラが抜けたら止める。選んでいたカメラが戻ったら動かす
    if (cameraOpen_) {
        const bool stillThere = std::any_of(devices_.begin(), devices_.end(), [this](const QCameraDevice &d) { return d.id() == cameraId_; });
        if (!stillThere) {
            log::warn("CAMERA", QStringLiteral("the active camera was disconnected"));
            stopCamera();
        }
    }
    updateCamera();
}

QStringList ReverseCamera::deviceNames() const {
    QStringList names{QStringLiteral("自動")};
    for (const QCameraDevice &d : devices_) names << d.description();
    return names;
}

int ReverseCamera::deviceIndex() const {
    if (deviceId_.isEmpty()) return 0;
    for (int i = 0; i < devices_.size(); ++i) {
        if (idOf(devices_[i]) == deviceId_) return i + 1;
    }
    return 0;   // 見つからない(missingDevice に名前を出す)
}

void ReverseCamera::setDeviceIndex(int index) {
    QString id, name;
    if (index >= 1 && index <= devices_.size()) {
        id = idOf(devices_[index - 1]);
        name = devices_[index - 1].description();
    }
    if (id == deviceId_) return;
    deviceId_ = id;
    deviceName_ = name;
    log::info("CAMERA", QStringLiteral("camera selected: %1").arg(id.isEmpty() ? QStringLiteral("auto") : QStringLiteral("%1 (%2)").arg(name, id)));
    QSettings store = openStore();
    store.setValue(QStringLiteral("camera/deviceId"), deviceId_);
    store.setValue(QStringLiteral("camera/deviceName"), deviceName_);
    emit devicesChanged();
    stopCamera();      // 別の機器に替える
    updateCamera();
}

QString ReverseCamera::missingDevice() const {
    if (deviceId_.isEmpty() || deviceIndex() > 0) return QString();
    return deviceName_.isEmpty() ? deviceId_ : deviceName_;
}

QCameraDevice ReverseCamera::selectedDevice() const {
    if (!deviceId_.isEmpty()) {
        for (const QCameraDevice &d : devices_) {
            if (idOf(d) == deviceId_) return d;
        }
        return QCameraDevice();   // 選んだ機器が無いときは、ほかのカメラに替えない(別のカメラが映ると紛らわしい)
    }
    const QCameraDevice def = QMediaDevices::defaultVideoInput();
    if (!def.isNull()) return def;
    return devices_.isEmpty() ? QCameraDevice() : devices_.first();
}

// ---------------------------------------------------------------- 見た目の設定
void ReverseCamera::setMirror(bool on) {
    if (on == mirror_) return;
    mirror_ = on;
    save(QStringLiteral("camera/mirror"), mirror_);
}
void ReverseCamera::setGuides(bool on) {
    if (on == guides_) return;
    guides_ = on;
    save(QStringLiteral("camera/guides"), guides_);
}
// ---------------------------------------------------------------- アシスト線
void ReverseCamera::saveGuide() {
    openStore().setValue(QStringLiteral("camera/guide"),
                         QString::fromUtf8(QJsonDocument(QJsonObject::fromVariantMap(guide_)).toJson(QJsonDocument::Compact)));
}
void ReverseCamera::setGuideValue(const QString &key, double value) {
    if (key == QLatin1String("quad") || !guide_.contains(key)) return;
    QVariantMap next = guide_;
    next.insert(key, value);
    next = sanitizeGuide(next, guide_);
    if (next == guide_) return;
    guide_ = next;
    saveGuide();
    emit guideChanged();
}
void ReverseCamera::setGuideQuad(const QVariantList &quad, bool store) {
    QVariantMap next = guide_;
    next.insert(QStringLiteral("quad"), quad);
    next.insert(QStringLiteral("adjusted"), true);
    guide_ = sanitizeGuide(next, guide_);
    if (store) saveGuide();
    emit guideChanged();
}
void ReverseCamera::restoreGuide(const QVariantMap &guide) {
    guide_ = sanitizeGuide(guide, defaultGuide());
    saveGuide();
    emit guideChanged();
}
void ReverseCamera::setGuideSteer(bool on) {
    if (on == guideSteer_) return;
    guideSteer_ = on;
    save(QStringLiteral("camera/guideSteer"), guideSteer_);
}
void ReverseCamera::resetGuide() {
    guide_ = defaultGuide();
    saveGuide();
    log::info("CAMERA", QStringLiteral("assist lines reset to the default shape"));
    emit guideChanged();
}
void ReverseCamera::setFill(bool on) {
    if (on == fill_) return;
    fill_ = on;
    save(QStringLiteral("camera/fill"), fill_);
}
void ReverseCamera::setKeepWarm(bool on) {
    if (on == keepWarm_) return;
    keepWarm_ = on;
    save(QStringLiteral("camera/keepWarm"), keepWarm_);
    updateCamera();
}

// ---------------------------------------------------------------- カメラの動かし方
void ReverseCamera::setVideoOutput(QObject *output) {
    output_ = output;
    // 映像は、作業役のスレッドから QML の VideoOutput が持つ受け口(videoSink)へ渡す
    QVideoSink *sink = output ? output->property("videoSink").value<QVideoSink *>() : nullptr;
    guiSink_ = sink;
    if (sink == nullptr) log::warn("CAMERA", QStringLiteral("no video sink on the output; the camera video cannot be shown"));
    QMetaObject::invokeMethod(worker_, [w = worker_, sink]() { w->setGuiSink(sink); }, Qt::QueuedConnection);
}

void ReverseCamera::setReceiving(bool on) {
    if (on == receiving_) return;
    receiving_ = on;
    if (on) log::info("CAMERA", QStringLiteral("first video frame received"));
    emit receivingChanged();
}

void ReverseCamera::setCameraState(const QString &state, const QString &error) {
    if (state == cameraState_ && error == cameraError_) return;
    cameraState_ = state;
    cameraError_ = error;
    emit cameraStateChanged();
}

void ReverseCamera::updateCamera() {
    if (shown_ || keepWarm_) {
        stopTimer_.stop();
        if (!startTimer_.isActive()) startTimer_.start(0);
        return;
    }
    startTimer_.stop();
    if (!cameraOpen_) {
        stopCamera();   // 動かしていないので、状態を整えるだけ(重くない)
        return;
    }
    if (!stopTimer_.isActive()) stopTimer_.start(600);
}

void ReverseCamera::applyCamera() {
    if (!(shown_ || keepWarm_)) return;   // 待っている間に、いらなくなった
    const QCameraDevice device = selectedDevice();
    if (device.isNull()) {
        stopCamera();
        setCameraState(QStringLiteral("none"));
        return;
    }
    if (cameraOpen_ && cameraId_ == device.id()) return;   // もう動かしている
    stopCamera();
    startCamera(device);
}

void ReverseCamera::startCamera(const QCameraDevice &device) {
    cameraOpen_ = true;
    cameraId_ = device.id();
    const int generation = ++generation_;
    const QCameraFormat format = chooseFormat(device);
    activeDescription_ = QStringLiteral("%1: %2").arg(device.description(), formatText(format));
    setReceiving(false);
    setCameraState(QStringLiteral("starting"));
    log::info("CAMERA", QStringLiteral("starting camera: %1 (%2)").arg(activeDescription_, idOf(device)));
    // 開く・起動は作業役のスレッドで行う(ここでは待たない)
    QMetaObject::invokeMethod(worker_, [w = worker_, device, format, generation]() { w->start(device, format, generation); },
                              Qt::QueuedConnection);
}

void ReverseCamera::onWorkerState(int generation, const QString &state, const QString &text) {
    if (generation != generation_ || !cameraOpen_) return;   // 止めた・替えたあとの古い知らせ
    if (state == QStringLiteral("active")) {
        log::info("CAMERA", QStringLiteral("camera started: %1").arg(activeDescription_));
        setCameraState(QStringLiteral("active"));
    } else if (state == QStringLiteral("error")) {
        log::warn("CAMERA", QStringLiteral("camera error: %1").arg(text));
        setCameraState(QStringLiteral("error"), text);
    } else if (cameraState_ != QStringLiteral("error")) {
        setCameraState(QStringLiteral("off"));
    }
}

void ReverseCamera::stopCamera() {
    if (!cameraOpen_) {
        if (cameraState_ != QStringLiteral("none")) setCameraState(QStringLiteral("off"));
        return;
    }
    cameraOpen_ = false;
    cameraId_.clear();
    ++generation_;   // これ以降に届く古い知らせは捨てる
    QMetaObject::invokeMethod(worker_, [w = worker_]() { w->stop(); }, Qt::QueuedConnection);
    setReceiving(false);
    log::info("CAMERA", QStringLiteral("camera stopped"));
    setCameraState(QStringLiteral("off"));
}

} // namespace opencruise
