/**
 * @file CameraWorker.cpp
 * @brief バックカメラの映像を別スレッドで動かす作業役の実装。
 */
#include "CameraWorker.h"

namespace opencruise {

CameraWorker::CameraWorker(QObject *parent) : QObject(parent) {}

CameraWorker::~CameraWorker() { stop(); }

void CameraWorker::setGuiSink(QVideoSink *sink) { guiSink_ = sink; }

void CameraWorker::start(const QCameraDevice &device, const QCameraFormat &format, int generation) {
    stop();   // 前のカメラが残っていたら片付ける
    generation_ = generation;
    gotFirstFrame_ = false;

    if (session_ == nullptr) {
        session_ = new QMediaCaptureSession(this);
        sink_ = new QVideoSink(this);
        session_->setVideoSink(sink_);
        connect(sink_, &QVideoSink::videoFrameChanged, this, &CameraWorker::onFrame);
    }

    camera_ = new QCamera(device, this);
    if (!format.isNull()) camera_->setCameraFormat(format);
    const int gen = generation;
    connect(camera_, &QCamera::activeChanged, this, [this, gen](bool active) {
        emit stateChanged(gen, active ? QStringLiteral("active") : QStringLiteral("off"), QString());
    });
    connect(camera_, &QCamera::errorOccurred, this, [this, gen](QCamera::Error error, const QString &text) {
        if (error == QCamera::NoError) return;
        emit stateChanged(gen, QStringLiteral("error"), text);
    });
    session_->setCamera(camera_);
    camera_->start();
}

void CameraWorker::stop() {
    if (camera_ == nullptr) return;
    QCamera *cam = camera_;
    camera_ = nullptr;
    cam->disconnect(this);
    cam->stop();
    if (session_ != nullptr) session_->setCamera(nullptr);
    delete cam;   // このスレッドで作ったものは、このスレッドで消す
}

void CameraWorker::onFrame(const QVideoFrame &frame) {
    if (camera_ == nullptr || !frame.isValid()) return;
    if (guiSink_) guiSink_->setVideoFrame(frame);
    if (!gotFirstFrame_) {
        gotFirstFrame_ = true;
        emit firstFrame(generation_);
    }
}

} // namespace opencruise
