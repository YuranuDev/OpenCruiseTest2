/**
 * @file CameraStudio.cpp
 * @brief カメラ画面(シーン・カメラ・録画・書き出し)の実装。
 */
#include "CameraStudio.h"

#include "StudioCameraWorker.h"
#include "StudioRecorder.h"
#include "core/Log.h"

#include <QCameraFormat>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QSettings>
#include <QStandardPaths>
#include <QStorageInfo>

#include <algorithm>
#include <cmath>
#include <unistd.h>

namespace opencruise {

namespace {
QSettings openStore() {
    return QSettings(QSettings::IniFormat, QSettings::UserScope, QStringLiteral("OpenCruise"), QStringLiteral("OpenCruise"));
}

struct Preset {
    const char *id;
    const char *label;
    int width, height, fps, bitrate;
};
// 動画のプリセット(id は保存されるので変えない)
constexpr Preset kPresets[] = {
    {"360p15", "省容量 640x360 15fps", 640, 360, 15, 1000},
    {"480p30", "標準画質 854x480 30fps", 854, 480, 30, 2000},
    {"720p30", "HD 1280x720 30fps", 1280, 720, 30, 4000},
    {"720p60", "HD なめらか 1280x720 60fps", 1280, 720, 60, 7000},
    {"1080p30", "フル HD 1920x1080 30fps", 1920, 1080, 30, 8000},
};
const Preset &presetOf(const QString &id) {
    for (const Preset &p : kPresets)
        if (id == QLatin1String(p.id)) return p;
    return kPresets[2];
}

constexpr qint64 kMinFreeBytes = 300LL * 1024 * 1024;

// 形式を選ぶ。width が 0 なら自動(1280x720 以下でいちばん大きく、その中で fps が高いもの)。
// 指定があれば、同じ解像度で fps がいちばん近いもの。同じ解像度が無ければ、画素数がいちばん近いもの
QCameraFormat chooseFormat(const QCameraDevice &device, int width, int height, int fps) {
    const QList<QCameraFormat> formats = device.videoFormats();
    QCameraFormat best;
    double bestScore = -1e18;
    for (const QCameraFormat &f : formats) {
        const QSize s = f.resolution();
        double score;
        if (width <= 0) {
            if (s.width() > 1280 || s.height() > 720) score = -1e12 - double(s.width()) * s.height();
            else score = double(s.width()) * s.height() * 100 + std::min(30.f, f.maxFrameRate());
        } else {
            const double pix = std::abs(double(s.width()) * s.height() - double(width) * height);
            const double fpsDiff = std::abs(double(f.maxFrameRate()) - (fps > 0 ? fps : 30));
            score = -(pix * 1000 + fpsDiff);
        }
        if (best.isNull() || score > bestScore) { best = f; bestScore = score; }
    }
    return best;
}

QString formatKeyOf(const QCameraFormat &f) {
    if (f.isNull()) return QStringLiteral("default");
    return QStringLiteral("%1x%2@%3/%4").arg(f.resolution().width()).arg(f.resolution().height())
        .arg(f.maxFrameRate(), 0, 'f', 0).arg(int(f.pixelFormat()));
}

QString uniquePath(const QString &dir, const QString &name) {
    QString path = QDir(dir).filePath(name);
    const QFileInfo info(name);
    for (int n = 2; QFileInfo::exists(path); ++n)
        path = QDir(dir).filePath(QStringLiteral("%1_%2.%3").arg(info.completeBaseName()).arg(n).arg(info.suffix()));
    return path;
}
} // namespace

// ---------------------------------------------------------------- StudioItem
StudioItem StudioItem::fromVariant(const QVariantMap &m) {
    StudioItem it;
    it.id = m.value(QStringLiteral("id")).toString();
    it.kind = m.value(QStringLiteral("kind")).toString();
    it.rect = QRectF(m.value(QStringLiteral("x")).toDouble(), m.value(QStringLiteral("y")).toDouble(),
                     m.value(QStringLiteral("w"), 0.3).toDouble(), m.value(QStringLiteral("h"), 0.1).toDouble());
    it.deviceId = m.value(QStringLiteral("deviceId")).toString();
    it.fill = m.value(QStringLiteral("fill"), true).toBool();
    it.mirror = m.value(QStringLiteral("mirror"), false).toBool();
    it.text = m.value(QStringLiteral("text")).toString();
    const QColor c(m.value(QStringLiteral("color"), QStringLiteral("#ffffff")).toString());
    it.color = c.isValid() ? c : QColor(Qt::white);
    it.background = m.value(QStringLiteral("background"), true).toBool();
    it.align = std::clamp(m.value(QStringLiteral("align"), 0).toInt(), 0, 2);
    return it;
}

QVariantMap StudioItem::toVariant() const {
    return {{QStringLiteral("id"), id}, {QStringLiteral("kind"), kind},
            {QStringLiteral("x"), rect.x()}, {QStringLiteral("y"), rect.y()},
            {QStringLiteral("w"), rect.width()}, {QStringLiteral("h"), rect.height()},
            {QStringLiteral("deviceId"), deviceId}, {QStringLiteral("fill"), fill}, {QStringLiteral("mirror"), mirror},
            {QStringLiteral("text"), text}, {QStringLiteral("color"), color.name()},
            {QStringLiteral("background"), background}, {QStringLiteral("align"), align}};
}

// ---------------------------------------------------------------- CameraStudio
CameraStudio::CameraStudio(QObject *parent) : QObject(parent), shared_(std::make_shared<StudioShared>()) {
    QSettings store = openStore();
    sceneJson_ = store.value(QStringLiteral("studio/scene")).toString();
    videoPreset_ = presetOf(store.value(QStringLiteral("studio/videoPreset"), videoPreset_).toString()).id;
    videoManual_ = store.value(QStringLiteral("studio/videoManual"), false).toBool();
    manualWidth_ = std::clamp(store.value(QStringLiteral("studio/manualWidth"), 1280).toInt(), 160, 3840);
    manualHeight_ = std::clamp(store.value(QStringLiteral("studio/manualHeight"), 720).toInt(), 120, 2160);
    manualFps_ = std::clamp(store.value(QStringLiteral("studio/manualFps"), 30).toInt(), 1, 60);
    manualBitrate_ = std::clamp(store.value(QStringLiteral("studio/manualBitrate"), 4000).toInt(), 200, 50000);
    storageMode_ = std::clamp(store.value(QStringLiteral("studio/storageMode"), 0).toInt(), 0, 1);
    segmentMinutes_ = std::clamp(store.value(QStringLiteral("studio/segmentMinutes"), 0).toInt(), 0, 120);
    deleteAfterExport_ = store.value(QStringLiteral("studio/deleteAfterExport"), false).toBool();

    internalDir_ = qEnvironmentVariable("OPENCRUISE_RECORD_DIR");
    if (internalDir_.isEmpty()) {
        QString movies = QStandardPaths::writableLocation(QStandardPaths::MoviesLocation);
        if (movies.isEmpty()) movies = QDir::home().filePath(QStringLiteral("Videos"));
        internalDir_ = QDir(movies).filePath(QStringLiteral("OpenCruise"));
    }
    usbDir_ = qEnvironmentVariable("OPENCRUISE_USB_DIR", QStringLiteral("/run/opencruise-usb"));

    encoderName_ = StudioRecorder::findEncoder();
    available_ = StudioRecorder::built() && !encoderName_.isEmpty();
    log::info("STUDIO", QStringLiteral("recorder: %1 / internal folder: %2")
                            .arg(available_ ? encoderName_ : QStringLiteral("unavailable"), internalDir_));

    recorder_ = new StudioRecorder(shared_.get());
    recorder_->moveToThread(&recorderThread_);
    connect(&recorderThread_, &QThread::finished, recorder_, &QObject::deleteLater);
    connect(recorder_, &StudioRecorder::started, this, [this](const QString &file, const QString &) {
        recordFile_ = file;
        emit recordingChanged();
    });
    connect(recorder_, &StudioRecorder::fileFinished, this, [this](const QString &) {
        if (storageMode_ == 0) refreshRecordings();
    });
    connect(recorder_, &StudioRecorder::progress, this, [this](double seconds, qint64, qint64) {
        recordSeconds_ = seconds;
        emit recordProgressChanged();
    });
    connect(recorder_, &StudioRecorder::stopped, this, [this]() {
        recording_ = false;
        spaceTimer_.stop();
        refreshRecordings();
        refreshUsb();
        emit recordingChanged();
        updateSources();

    });
    connect(recorder_, &StudioRecorder::failed, this, &CameraStudio::onRecorderFailed);
    recorderThread_.setObjectName(QStringLiteral("studio-recorder"));
    recorderThread_.start();

    spaceTimer_.setInterval(5000);
    connect(&spaceTimer_, &QTimer::timeout, this, &CameraStudio::checkFreeSpace);
    usbTimer_.setInterval(3000);
    connect(&usbTimer_, &QTimer::timeout, this, &CameraStudio::refreshUsb);

    connect(&mediaDevices_, &QMediaDevices::videoInputsChanged, this, &CameraStudio::refreshDevices);
    cameraDevices_ = QMediaDevices::videoInputs();
    applyScene();
    refreshRecordings();
    refreshUsb();
}

CameraStudio::~CameraStudio() {
    if (recording_) QMetaObject::invokeMethod(recorder_, [r = recorder_]() { r->stop(); }, Qt::BlockingQueuedConnection);

    recorderThread_.quit();
    recorderThread_.wait();
    const QStringList keys = sources_.keys();
    for (const QString &key : keys) stopSource(key);
    if (exportCancel_) exportCancel_->store(true);
    if (exportThread_ != nullptr) exportThread_->wait();
}

void CameraStudio::save(const QString &key, const QVariant &value) {
    QSettings store = openStore();
    store.setValue(key, value);
}

// ---------------------------------------------------------------- カメラ
QVariantList CameraStudio::devices() const {
    QVariantList list;
    for (const QCameraDevice &d : cameraDevices_) {
        QVariantList formats;
        QStringList seen;
        QList<QCameraFormat> fs = d.videoFormats();
        std::sort(fs.begin(), fs.end(), [](const QCameraFormat &a, const QCameraFormat &b) {
            const qint64 pa = qint64(a.resolution().width()) * a.resolution().height();
            const qint64 pb = qint64(b.resolution().width()) * b.resolution().height();
            return pa != pb ? pa > pb : a.maxFrameRate() > b.maxFrameRate();
        });
        for (const QCameraFormat &f : fs) {
            const int fps = int(std::lround(f.maxFrameRate()));
            const QString label = QStringLiteral("%1x%2 %3fps").arg(f.resolution().width()).arg(f.resolution().height()).arg(fps);
            if (seen.contains(label)) continue;   // 画素の形式違い(YUYV / MJPEG)は 1 つにまとめる
            seen << label;
            formats << QVariantMap{{QStringLiteral("width"), f.resolution().width()},
                                   {QStringLiteral("height"), f.resolution().height()},
                                   {QStringLiteral("fps"), fps}, {QStringLiteral("label"), label}};
        }
        list << QVariantMap{{QStringLiteral("id"), QString::fromUtf8(d.id())},
                            {QStringLiteral("name"), d.description()},
                            {QStringLiteral("formats"), formats}};
    }
    return list;
}

void CameraStudio::refreshDevices() {
    cameraDevices_ = QMediaDevices::videoInputs();
    log::info("STUDIO", QStringLiteral("video inputs: %1").arg(cameraDevices_.size()));
    emit devicesChanged();
    // 抜けたカメラは止め、挿したカメラは開く(形式が同じなら開き直さない)
    const QStringList keys = sources_.keys();
    for (const QString &key : keys) {
        const QCameraDevice d = resolveDevice(key);
        if (d.isNull() || d.id() != sources_.value(key).deviceId) stopSource(key);
    }
    updateSources();
}

QCameraDevice CameraStudio::resolveDevice(const QString &key) const {
    if (key.isEmpty()) return cameraDevices_.isEmpty() ? QCameraDevice() : cameraDevices_.first();
    for (const QCameraDevice &d : cameraDevices_)
        if (QString::fromUtf8(d.id()) == key) return d;
    return QCameraDevice();
}

void CameraStudio::setSceneJson(const QString &json) {
    if (sceneJson_ == json) return;
    sceneJson_ = json;
    save(QStringLiteral("studio/scene"), json);
    emit sceneJsonChanged();
    applyScene();
}

void CameraStudio::applyScene() {
    QList<StudioItem> items;
    const QJsonArray arr = QJsonDocument::fromJson(sceneJson_.toUtf8()).array();
    for (const QJsonValue &v : arr) {
        const StudioItem it = StudioItem::fromVariant(v.toObject().toVariantMap());
        if (!it.id.isEmpty() && !it.kind.isEmpty()) items << it;
    }
    items_ = items;
    shared_->setItems(items);
    // 表示先は、物の機器が変わったかもしれないので付け直す
    for (auto it = sources_.begin(); it != sources_.end(); ++it) {
        for (auto s = sinks_.begin(); s != sinks_.end(); ++s)
            for (const auto &sink : s.value())
                if (sink) it.value().worker->removeSink(sink);
    }
    updateSources();
}

void CameraStudio::setPreviewActive(bool on) {
    if (previewActive_ == on) return;
    previewActive_ = on;
    emit previewActiveChanged();
    if (on) {
        refreshDevices();
        refreshRecordings();
        refreshUsb();
        usbTimer_.start();
    } else if (!recording_ && exportState_ != QLatin1String("copying")) {
        usbTimer_.stop();
    }
    updateSources();
}

void CameraStudio::updateSources() {
    const bool active = previewActive_ || recording_;
    // 要るカメラ(機器 id → 形式)。同じ機器が 2 回あれば、先の物の形式
    QHash<QString, QCameraFormat> wanted;
    QHash<QString, QString> wantedKey;
    if (active) {
        const QJsonArray arr = QJsonDocument::fromJson(sceneJson_.toUtf8()).array();
        for (const QJsonValue &v : arr) {
            const QVariantMap m = v.toObject().toVariantMap();
            if (m.value(QStringLiteral("kind")).toString() != QLatin1String("camera")) continue;
            const QString key = m.value(QStringLiteral("deviceId")).toString();
            if (wanted.contains(key)) continue;
            const QCameraDevice device = resolveDevice(key);
            if (device.isNull()) { setCameraState(key, QStringLiteral("missing")); continue; }
            const QCameraFormat f = chooseFormat(device, m.value(QStringLiteral("camWidth")).toInt(),
                                                 m.value(QStringLiteral("camHeight")).toInt(), m.value(QStringLiteral("camFps")).toInt());
            wanted.insert(key, f);
            wantedKey.insert(key, formatKeyOf(f) + QLatin1Char('|') + QString::fromUtf8(device.id()));
        }
    }
    // 要らなくなった・形式が変わったカメラを止める
    const QStringList keys = sources_.keys();
    for (const QString &key : keys)
        if (!wanted.contains(key) || sources_.value(key).formatKey != wantedKey.value(key)) stopSource(key);
    // 新しく要るカメラを開く
    for (auto it = wanted.constBegin(); it != wanted.constEnd(); ++it) {
        const QString &key = it.key();
        if (!sources_.contains(key)) {
            const QCameraDevice device = resolveDevice(key);
            Source src;
            src.deviceId = device.id();
            src.formatKey = wantedKey.value(key);
            src.thread = new QThread(this);
            src.thread->setObjectName(QStringLiteral("studio-camera"));
            src.worker = new StudioCameraWorker(shared_.get(), key);
            src.worker->moveToThread(src.thread);
            connect(src.thread, &QThread::finished, src.worker, &QObject::deleteLater);
            connect(src.worker, &StudioCameraWorker::stateChanged, this, [this](const QString &k, const QString &state, const QString &text) {
                if (!sources_.contains(k) && state != QLatin1String("off")) return;   // 止めた後の古い知らせ
                if (state == QLatin1String("error")) log::warn("STUDIO", QStringLiteral("camera %1 error: %2").arg(k, text));
                setCameraState(k, state);
            });
            src.thread->start();
            log::info("STUDIO", QStringLiteral("open camera %1 (%2)").arg(device.description(), src.formatKey));
            QMetaObject::invokeMethod(src.worker, [w = src.worker, device, format = it.value()]() { w->start(device, format); },
                                      Qt::QueuedConnection);
            sources_.insert(key, src);
        }
    }
    // 表示先をつなぐ
    for (const StudioItem &item : std::as_const(items_)) {
        if (item.kind != QLatin1String("camera") || !sources_.contains(item.deviceId)) continue;
        for (const auto &sink : sinks_.value(item.id))
            if (sink) sources_.value(item.deviceId).worker->addSink(sink);
    }
}

void CameraStudio::stopSource(const QString &key) {
    if (!sources_.contains(key)) return;
    Source src = sources_.take(key);
    // 作業役のスレッドで止めてから、スレッドを終える(finished で作業役を消す)
    QMetaObject::invokeMethod(src.worker, [w = src.worker]() { w->stop(); }, Qt::BlockingQueuedConnection);
    src.thread->quit();
    src.thread->wait();
    src.thread->deleteLater();
    setCameraState(key, QStringLiteral("off"));
}

void CameraStudio::setCameraState(const QString &key, const QString &state) {
    if (cameraStates_.value(key).toString() == state) return;
    cameraStates_.insert(key, state);
    emit cameraStatesChanged();
}

void CameraStudio::attachPreview(const QString &itemId, QObject *sinkObject) {
    auto *sink = qobject_cast<QVideoSink *>(sinkObject);
    if (sink == nullptr) return;
    auto &list = sinks_[itemId];
    for (const auto &s : list)
        if (s == sink) return;
    list.append(sink);
    for (const StudioItem &item : std::as_const(items_))
        if (item.id == itemId && item.kind == QLatin1String("camera") && sources_.contains(item.deviceId))
            sources_.value(item.deviceId).worker->addSink(sink);
}

void CameraStudio::detachPreview(const QString &itemId, QObject *sinkObject) {
    auto *sink = qobject_cast<QVideoSink *>(sinkObject);
    if (sink == nullptr) return;
    sinks_[itemId].removeIf([sink](const QPointer<QVideoSink> &s) { return s.isNull() || s == sink; });
    for (auto it = sources_.begin(); it != sources_.end(); ++it) it.value().worker->removeSink(sink);
}

void CameraStudio::setOverlayText(const QString &itemId, const QString &text) { shared_->setOverlayText(itemId, text); }

// ---------------------------------------------------------------- 動画の形式
QVariantList CameraStudio::presets() const {
    QVariantList list;
    for (const Preset &p : kPresets)
        list << QVariantMap{{QStringLiteral("id"), QString::fromLatin1(p.id)}, {QStringLiteral("label"), QString::fromUtf8(p.label)},
                            {QStringLiteral("width"), p.width}, {QStringLiteral("height"), p.height},
                            {QStringLiteral("fps"), p.fps}, {QStringLiteral("bitrate"), p.bitrate}};
    return list;
}

void CameraStudio::setVideoPreset(const QString &id) {
    const QString v = QString::fromLatin1(presetOf(id).id);
    if (videoPreset_ == v) return;
    videoPreset_ = v;
    save(QStringLiteral("studio/videoPreset"), v);
    emit videoChanged();
}
void CameraStudio::setVideoManual(bool on) {
    if (videoManual_ == on) return;
    videoManual_ = on;
    save(QStringLiteral("studio/videoManual"), on);
    emit videoChanged();
}
void CameraStudio::setManualWidth(int v) {
    v = std::clamp(v, 160, 3840) & ~1;
    if (manualWidth_ == v) return;
    manualWidth_ = v;
    save(QStringLiteral("studio/manualWidth"), v);
    emit videoChanged();
}
void CameraStudio::setManualHeight(int v) {
    v = std::clamp(v, 120, 2160) & ~1;
    if (manualHeight_ == v) return;
    manualHeight_ = v;
    save(QStringLiteral("studio/manualHeight"), v);
    emit videoChanged();
}
void CameraStudio::setManualFps(int v) {
    v = std::clamp(v, 1, 60);
    if (manualFps_ == v) return;
    manualFps_ = v;
    save(QStringLiteral("studio/manualFps"), v);
    emit videoChanged();
}
void CameraStudio::setManualBitrate(int v) {
    v = std::clamp(v, 200, 50000);
    if (manualBitrate_ == v) return;
    manualBitrate_ = v;
    save(QStringLiteral("studio/manualBitrate"), v);
    emit videoChanged();
}
int CameraStudio::videoWidth() const { return videoManual_ ? manualWidth_ : presetOf(videoPreset_).width; }
int CameraStudio::videoHeight() const { return videoManual_ ? manualHeight_ : presetOf(videoPreset_).height; }
int CameraStudio::videoFps() const { return videoManual_ ? manualFps_ : presetOf(videoPreset_).fps; }
int CameraStudio::videoBitrate() const { return videoManual_ ? manualBitrate_ : presetOf(videoPreset_).bitrate; }

QString CameraStudio::videoSummary() const {
    return QStringLiteral("%1x%2 %3fps %4Mbps").arg(videoWidth()).arg(videoHeight()).arg(videoFps())
        .arg(videoBitrate() / 1000.0, 0, 'f', 1);
}

void CameraStudio::setStorageMode(int mode) {
    mode = std::clamp(mode, 0, 1);
    if (storageMode_ == mode) return;
    storageMode_ = mode;
    save(QStringLiteral("studio/storageMode"), mode);
    emit storageChanged();
}
void CameraStudio::setSegmentMinutes(int minutes) {
    minutes = std::clamp(minutes, 0, 120);
    if (segmentMinutes_ == minutes) return;
    segmentMinutes_ = minutes;
    save(QStringLiteral("studio/segmentMinutes"), minutes);
    emit storageChanged();
}
void CameraStudio::setDeleteAfterExport(bool on) {
    if (deleteAfterExport_ == on) return;
    deleteAfterExport_ = on;
    save(QStringLiteral("studio/deleteAfterExport"), on);
    emit storageChanged();
}

// ---------------------------------------------------------------- 録画
void CameraStudio::setRecordError(const QString &code) {
    recordError_ = code;
    emit recordingChanged();
}

void CameraStudio::startRecording() {
    if (recording_) return;
    if (!available_) { setRecordError(StudioRecorder::built() ? QStringLiteral("noencoder") : QStringLiteral("unavailable")); return; }
    QString dir;
    if (storageMode_ == 1) {
        refreshUsb();
        if (usbTargets_.isEmpty()) { setRecordError(QStringLiteral("nousb")); return; }
        dir = QDir(usbTargets_.first().toMap().value(QStringLiteral("path")).toString()).filePath(QStringLiteral("OpenCruise"));
    } else {
        dir = internalDir_;
    }
    QDir().mkpath(dir);
    if (QStorageInfo(dir).bytesAvailable() < kMinFreeBytes) { setRecordError(QStringLiteral("full")); return; }
    recordDir_ = dir;
    recordError_.clear();
    recording_ = true;
    recordSeconds_ = 0;
    recordFile_.clear();
    emit recordingChanged();
    emit recordProgressChanged();
    updateSources();   // 画面を閉じていてもカメラを動かす
    usbTimer_.start();
    spaceTimer_.start();
    const QVariantMap params{{QStringLiteral("dir"), dir}, {QStringLiteral("width"), videoWidth()},
                             {QStringLiteral("height"), videoHeight()}, {QStringLiteral("fps"), videoFps()},
                             {QStringLiteral("bitrate"), videoBitrate()}, {QStringLiteral("segmentSeconds"), segmentMinutes_ * 60}};
    log::info("STUDIO", QStringLiteral("start recording to %1 (%2)").arg(dir, videoSummary()));
    QMetaObject::invokeMethod(recorder_, [r = recorder_, params]() { r->start(params); }, Qt::QueuedConnection);
}

void CameraStudio::stopRecording() {
    if (!recording_) return;
    QMetaObject::invokeMethod(recorder_, [r = recorder_]() { r->stop(); }, Qt::QueuedConnection);
}

void CameraStudio::onRecorderFailed(const QString &code, const QString &detail) {
    log::warn("STUDIO", QStringLiteral("recorder failed: %1 (%2)").arg(code, detail));
    recordError_ = code;
    if (recording_) {
        // start() の段階で失敗したときは stopped が来ないので、ここで戻す
        recording_ = false;
        spaceTimer_.stop();
        updateSources();
    }
    emit recordingChanged();
}

void CameraStudio::checkFreeSpace() {
    if (!recording_) return;
    const QStorageInfo info(recordDir_);
    if (!info.isValid() || !info.isReady() || info.bytesAvailable() < kMinFreeBytes) {
        log::warn("STUDIO", QStringLiteral("not enough free space in %1, stopping").arg(recordDir_));
        recordError_ = QStringLiteral("full");
        stopRecording();
    }
}

// ---------------------------------------------------------------- 本体の録画・USB メモリ
void CameraStudio::refreshRecordings() {
    QVariantList list;
    QDir dir(internalDir_);
    const QFileInfoList files = dir.entryInfoList({QStringLiteral("*.mp4")}, QDir::Files, QDir::Time);
    for (const QFileInfo &f : files) {
        list << QVariantMap{{QStringLiteral("path"), f.absoluteFilePath()}, {QStringLiteral("file"), f.fileName()},
                            {QStringLiteral("size"), double(f.size())},
                            {QStringLiteral("date"), f.lastModified().toString(QStringLiteral("yyyy/MM/dd HH:mm"))},
                            {QStringLiteral("recording"), recording_ && f.absoluteFilePath() == recordFile_}};
    }
    recordings_ = list;
    QDir().mkpath(internalDir_);
    internalFree_ = double(QStorageInfo(internalDir_).bytesAvailable());
    emit recordingsChanged();
}

void CameraStudio::refreshUsb() {
    QVariantList list;
    const QFileInfoList dirs = QDir(usbDir_).entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
    for (const QFileInfo &d : dirs) {
        const QStorageInfo info(d.absoluteFilePath());
        // マウントされていて(ルートがこのフォルダ)、書き込めるものだけ
        if (!info.isValid() || !info.isReady() || info.isReadOnly()) continue;
        if (QDir(info.rootPath()) != QDir(d.absoluteFilePath())) continue;
        if (!d.isWritable()) continue;
        list << QVariantMap{{QStringLiteral("device"), d.fileName()}, {QStringLiteral("path"), d.absoluteFilePath()},
                            {QStringLiteral("name"), info.name()},
                            {QStringLiteral("free"), double(info.bytesAvailable())}, {QStringLiteral("total"), double(info.bytesTotal())}};
    }
    if (list != usbTargets_) {
        usbTargets_ = list;
        emit usbTargetsChanged();
    }
}

bool CameraStudio::deleteRecording(const QString &path) {
    const QFileInfo info(path);
    // 本体の保存先の中だけ。録画中のファイルは消さない
    if (QDir(info.absolutePath()) != QDir(internalDir_) || (recording_ && info.absoluteFilePath() == recordFile_)) return false;
    const bool ok = QFile::remove(path);
    log::info("STUDIO", QStringLiteral("delete %1: %2").arg(path, ok ? QStringLiteral("ok") : QStringLiteral("failed")));
    refreshRecordings();
    return ok;
}

void CameraStudio::exportRecordings(const QStringList &paths, const QString &usbPath) {
    if (exportState_ == QLatin1String("copying")) return;
    QStringList files;
    for (const QVariant &v : std::as_const(recordings_)) {
        const QVariantMap m = v.toMap();
        if (m.value(QStringLiteral("recording")).toBool()) continue;   // 録画中のファイルはまだ書き出さない
        const QString p = m.value(QStringLiteral("path")).toString();
        if (paths.isEmpty() || paths.contains(p)) files << p;
    }
    if (files.isEmpty()) { finishExport(QStringLiteral("error"), QStringLiteral("nothing")); return; }
    const QString dest = QDir(usbPath).filePath(QStringLiteral("OpenCruise"));
    if (!QDir().mkpath(dest)) { finishExport(QStringLiteral("error"), QStringLiteral("folder")); return; }
    qint64 total = 0;
    for (const QString &f : files) total += QFileInfo(f).size();
    if (QStorageInfo(dest).bytesAvailable() < total + 16 * 1024 * 1024) { finishExport(QStringLiteral("error"), QStringLiteral("full")); return; }

    exportState_ = QStringLiteral("copying");
    exportProgress_ = 0;
    exportDetail_.clear();
    emit exportChanged();
    usbTimer_.start();
    exportCancel_ = std::make_shared<std::atomic_bool>(false);
    auto cancel = exportCancel_;
    const bool removeAfter = deleteAfterExport_;
    log::info("STUDIO", QStringLiteral("export %1 files (%2 bytes) to %3").arg(files.size()).arg(total).arg(dest));
    exportThread_ = QThread::create([this, files, dest, total, cancel, removeAfter]() {
        qint64 done = 0;
        int count = 0;
        QString error;
        QByteArray buf(4 * 1024 * 1024, Qt::Uninitialized);
        for (const QString &path : files) {
            const QString name = QFileInfo(path).fileName();
            QMetaObject::invokeMethod(this, [this, name]() { exportDetail_ = name; emit exportChanged(); }, Qt::QueuedConnection);
            QFile in(path);
            const QString target = uniquePath(dest, name);
            QFile out(target + QStringLiteral(".part"));
            if (!in.open(QIODevice::ReadOnly) || !out.open(QIODevice::WriteOnly)) { error = QStringLiteral("open"); break; }
            while (!in.atEnd()) {
                if (cancel->load()) { error = QStringLiteral("canceled"); break; }
                const qint64 n = in.read(buf.data(), buf.size());
                if (n < 0 || out.write(buf.constData(), n) != n) { error = QStringLiteral("write"); break; }
                done += n;
                const double progress = total > 0 ? double(done) / total : 1.0;
                QMetaObject::invokeMethod(this, [this, progress]() { exportProgress_ = progress; emit exportChanged(); }, Qt::QueuedConnection);
            }
            if (error.isEmpty() && (!out.flush() || ::fsync(out.handle()) != 0)) error = QStringLiteral("write");
            out.close();
            if (!error.isEmpty()) { QFile::remove(out.fileName()); break; }
            if (!QFile::rename(out.fileName(), target)) { error = QStringLiteral("write"); QFile::remove(out.fileName()); break; }
            ++count;
            if (removeAfter) QFile::remove(path);
        }
        ::sync();
        const QString state = error.isEmpty() ? QStringLiteral("done") : (error == QLatin1String("canceled") ? QStringLiteral("canceled") : QStringLiteral("error"));
        const QString detail = error.isEmpty() ? QString::number(count) : error;
        QMetaObject::invokeMethod(this, [this, state, detail]() { finishExport(state, detail); }, Qt::QueuedConnection);
    });
    exportThread_->start();
}

void CameraStudio::finishExport(const QString &state, const QString &detail) {
    if (exportThread_ != nullptr) {
        exportThread_->wait();
        exportThread_->deleteLater();
        exportThread_ = nullptr;
    }
    log::info("STUDIO", QStringLiteral("export %1 (%2)").arg(state, detail));
    exportState_ = state;
    exportDetail_ = detail;
    if (state == QLatin1String("done")) exportProgress_ = 1;
    emit exportChanged();
    refreshRecordings();
    refreshUsb();
}

void CameraStudio::cancelExport() {
    if (exportCancel_) exportCancel_->store(true);
}

void CameraStudio::ejectUsb(const QString &device) {
    if (device.isEmpty() || device.contains(QLatin1Char('/'))) return;
    if (exportState_ == QLatin1String("copying")) return;
    if (recording_ && recordDir_.startsWith(QDir(usbDir_).filePath(device))) return;
    ::sync();
    log::info("STUDIO", QStringLiteral("eject %1").arg(device));
    QProcess::startDetached(QStringLiteral("systemctl"),
                            {QStringLiteral("stop"), QStringLiteral("--no-block"), QStringLiteral("opencruise-usb-mount@%1.service").arg(device)});
    QTimer::singleShot(1500, this, &CameraStudio::refreshUsb);
    QTimer::singleShot(4000, this, &CameraStudio::refreshUsb);
}

} // namespace opencruise
