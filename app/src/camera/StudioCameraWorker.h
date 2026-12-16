/**
 * @file StudioCameraWorker.h
 * @brief カメラ画面のカメラ 1 台分を、GUI スレッドとは別のスレッドで動かす作業役。
 *
 * バックカメラの CameraWorker と同じ考え方(開く・止めるが重いので専用スレッドで行う)。違いは、
 *  - 届いたフレームを StudioShared に置く(録画の合成で使う)
 *  - 表示先(QML の VideoOutput の QVideoSink)を複数持てる(同じカメラをシーンに 2 回置いたとき)
 * start() / stop() は必ず queued で呼ぶ(CameraStudio が行う)。表示先の追加・削除はどのスレッドからでもよい(mutex)。
 */
#pragma once

#include <QCamera>
#include <QCameraDevice>
#include <QCameraFormat>
#include <QList>
#include <QMediaCaptureSession>
#include <QMutex>
#include <QObject>
#include <QPointer>
#include <QString>
#include <QVideoFrame>
#include <QVideoSink>

namespace opencruise {

class StudioShared;

class StudioCameraWorker : public QObject {
    Q_OBJECT
public:
    StudioCameraWorker(StudioShared *shared, const QString &key, QObject *parent = nullptr);
    ~StudioCameraWorker() override;

    /** @brief 表示先を足す / 外す(どのスレッドからでもよい)。 */
    void addSink(QVideoSink *sink);
    void removeSink(QVideoSink *sink);

public slots:
    void start(const QCameraDevice &device, const QCameraFormat &format);
    void stop();

signals:
    /** @brief state は "starting" / "active" / "off" / "error"。error のときは text に内容(英語)。 */
    void stateChanged(const QString &key, const QString &state, const QString &text);

private:
    void onFrame(const QVideoFrame &frame);

    StudioShared *shared_;
    QString key_;
    QMutex sinkMutex_;
    QList<QPointer<QVideoSink>> sinks_;
    QMediaCaptureSession *session_ = nullptr;
    QVideoSink *sink_ = nullptr;
    QCamera *camera_ = nullptr;
    bool gotFrame_ = false;
};

} // namespace opencruise
