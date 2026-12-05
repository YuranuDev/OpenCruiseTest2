/**
 * @file CameraWorker.h
 * @brief バックカメラの映像を、GUI スレッドとは別のスレッドで動かすための作業役。
 *
 * カメラを開く・形式を決めて起動する・止める処理(QCamera / QMediaCaptureSession)は、機器によっては数百 ms かかり、
 * GUI スレッドで行うと画面が固まる。そこで、これらはすべてこのクラス(専用スレッドに置く)で行う。
 *  - 作ったあとで moveToThread() し、start() / stop() / setGuiSink() は、必ず queued で呼ぶ(ReverseCamera が行う)
 *  - カメラ・セッション・受け口の QVideoSink は、このスレッドの中で作る(スレッドをまたいだ親子にしない)
 *  - 届いたフレームは、QML の VideoOutput が持つ QVideoSink(GUI 側)へ setVideoFrame() で渡す
 *  - 状態の変化・最初のフレームは、世代番号(start のたびに増える)つきのシグナルで GUI スレッドへ知らせる。
 *    止めたあとに届く古い知らせは、世代が違うので GUI 側で捨てる
 */
#pragma once

#include <QCamera>
#include <QCameraDevice>
#include <QCameraFormat>
#include <QMediaCaptureSession>
#include <QObject>
#include <QPointer>
#include <QString>
#include <QVideoFrame>
#include <QVideoSink>

namespace opencruise {

class CameraWorker : public QObject {
    Q_OBJECT
public:
    explicit CameraWorker(QObject *parent = nullptr);
    ~CameraWorker() override;

public slots:
    /** @brief フレームの渡し先(QML 側の QVideoSink)を登録する。 */
    void setGuiSink(QVideoSink *sink);
    /** @brief カメラを開いて動かす。generation はこの起動の世代番号。 */
    void start(const QCameraDevice &device, const QCameraFormat &format, int generation);
    /** @brief カメラを止めて片付ける。 */
    void stop();

signals:
    /** @brief state は "active" / "off" / "error"。error のときは text に内容(英語)。 */
    void stateChanged(int generation, const QString &state, const QString &text);
    /** @brief 最初のフレームが届いた。 */
    void firstFrame(int generation);

private:
    void onFrame(const QVideoFrame &frame);

    QPointer<QVideoSink> guiSink_;
    QMediaCaptureSession *session_ = nullptr;   // このスレッドで作る
    QVideoSink *sink_ = nullptr;                // 同上(カメラのフレームの受け口)
    QCamera *camera_ = nullptr;                 // 同上
    int generation_ = 0;
    bool gotFirstFrame_ = false;
};

} // namespace opencruise
