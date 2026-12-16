/**
 * @file StudioCameraWorker.cpp
 * @brief カメラ画面のカメラ 1 台分の作業役の実装。
 */
#include "StudioCameraWorker.h"

#include "StudioScene.h"

#include <QMutexLocker>

namespace opencruise {

StudioCameraWorker::StudioCameraWorker(StudioShared *shared, const QString &key, QObject *parent)
    : QObject(parent), shared_(shared), key_(key) {}

StudioCameraWorker::~StudioCameraWorker() { stop(); }

void StudioCameraWorker::addSink(QVideoSink *sink) {
    QMutexLocker lock(&sinkMutex_);
    for (const auto &s : sinks_)
        if (s == sink) return;
    sinks_.append(sink);
}

void StudioCameraWorker::removeSink(QVideoSink *sink) {
    QMutexLocker lock(&sinkMutex_);
    sinks_.removeIf([sink](const QPointer<QVideoSink> &s) { return s.isNull() || s == sink; });
}

void StudioCameraWorker::start(const QCameraDevice &device, const QCameraFormat &format) {
    stop();
    gotFrame_ = false;
    if (session_ == nullptr) {
        session_ = new QMediaCaptureSession(this);
        sink_ = new QVideoSink(this);
        session_->setVideoSink(sink_);
        connect(sink_, &QVideoSink::videoFrameChanged, this, &StudioCameraWorker::onFrame);
    }
    camera_ = new QCamera(device, this);
    if (!format.isNull()) camera_->setCameraFormat(format);
    connect(camera_, &QCamera::activeChanged, this, [this](bool active) {
        if (!active) emit stateChanged(key_, QStringLiteral("off"), QString());
    });
    connect(camera_, &QCamera::errorOccurred, this, [this](QCamera::Error error, const QString &text) {
        if (error == QCamera::NoError) return;
        emit stateChanged(key_, QStringLiteral("error"), text);
    });
    session_->setCamera(camera_);
    emit stateChanged(key_, QStringLiteral("starting"), QString());
    camera_->start();
}

void StudioCameraWorker::stop() {
    if (camera_ == nullptr) return;
    QCamera *cam = camera_;
    camera_ = nullptr;
    cam->disconnect(this);
    cam->stop();
    if (session_ != nullptr) session_->setCamera(nullptr);
    delete cam;
    if (shared_ != nullptr) shared_->clearFrame(key_);
    emit stateChanged(key_, QStringLiteral("off"), QString());
}

void StudioCameraWorker::onFrame(const QVideoFrame &frame) {
    if (camera_ == nullptr || !frame.isValid()) return;
    if (shared_ != nullptr) shared_->putFrame(key_, frame);
    {
        QMutexLocker lock(&sinkMutex_);
        for (const auto &s : sinks_)
            if (s) s->setVideoFrame(frame);
    }
    if (!gotFrame_) {
        gotFrame_ = true;
        emit stateChanged(key_, QStringLiteral("active"), QString());
    }
}

} // namespace opencruise
