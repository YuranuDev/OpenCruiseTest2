/**
 * @file StudioRecorder.h
 * @brief カメラ画面のシーンを 1 枚の映像に合成し、H.264 / MP4 で録画する作業役(専用スレッドで動かす)。
 *
 * Qt Multimedia の GStreamer 版には、自分で作ったフレームを録画へ渡す仕組み(QVideoFrameInput)が無いので、
 * GStreamer の appsrc へ直接渡す:
 *   appsrc(BGRx。QPainter で合成)→ queue → videoconvert → H.264 エンコーダー → h264parse → mp4mux → filesink
 *  - 音(録音がオンのとき): マイク(alsa::SharedCapture。16 kHz / 1 ch)→ appsrc → AAC(無ければ Opus)→ 同じ mp4mux。
 *    マイクが途中で切れても映像が止まらないよう、足りない分は無音で埋める
 *  - エンコーダーは使えるものを順に探す: vah264enc(VA-API)/ vaapih264enc / openh264enc / x264enc
 *  - mp4mux は fragment-duration=1000(1 秒ごとに区切って書く)。途中で電源が切れても、そこまでは再生できる
 *  - segmentSeconds > 0 なら、その秒数ごとに次のファイルへ切り替える(ドライブレコーダー向け)
 *  - 書き込みの失敗(USB メモリを抜いた・いっぱい)は GStreamer のエラーとして受け、録画を止めて failed を出す
 * GStreamer なしでビルドした(OPENCRUISE_WITH_GST が無い)ときは、start() はすぐ failed("unavailable") を出す。
 * start() / stop() は必ず queued で呼ぶ(CameraStudio が行う)。
 */
#pragma once

#include <QElapsedTimer>
#include <QImage>
#include <QMutex>
#include <QObject>
#include <QString>
#include <QTimer>
#include <QVariantMap>

#include <memory>

#include "StudioOverlay.h"

namespace opencruise {

class StudioShared;
namespace alsa { class SharedCapture; }

class StudioRecorder : public QObject {
    Q_OBJECT
public:
    explicit StudioRecorder(StudioShared *shared, QObject *parent = nullptr);
    ~StudioRecorder() override;

    /** @brief 使える H.264 エンコーダーの名前(無ければ空)。どのスレッドからでもよい。 */
    static QString findEncoder();
    /** @brief 使える音のエンコーダーの名前(無ければ空 = 録音できない)。 */
    static QString findAudioEncoder();
    /** @brief GStreamer つきでビルドしたか。 */
    static bool built();

public slots:
    /**
     * @brief 録画を始める。params: dir(保存先のフォルダ)/ width / height / fps / bitrate(kbps)/ segmentSeconds
     *        / audio(録音するか)/ micDevice(ALSA の機器名)
     */
    void start(const QVariantMap &params);
    /** @brief 録画を止める(書きかけのファイルを閉じる)。 */
    void stop();
    /** @brief 今のシーンを 1 枚の写真(JPEG)にする。録画中でもよい。params: dir / width / height */
    void snapshot(const QVariantMap &params);

signals:
    void started(const QString &file, const QString &encoder);
    /** @brief 1 本のファイルを書き終えた(区切りで次へ移ったとき・止めたとき)。 */
    void fileFinished(const QString &file);
    void stopped();
    /** @brief code: "unavailable" / "noencoder" / "pipeline" / "write" / "folder" */
    void failed(const QString &code, const QString &detail);
    void progress(double seconds, qint64 frames, qint64 dropped);
    /** @brief 録音の状態。"on" / "off" / "nomic"(マイクを開けない・切れた)/ "noencoder" */
    void audioState(const QString &state);
    /** @brief 写真を保存した(失敗したら file は空)。 */
    void photoSaved(const QString &file);

private:
    bool openFile();
    void closeFile();
    void tick();
    void compose(QImage &image);
    void openMic(const QString &device);
    void closeMic();
    void pushAudio();
    void finishWithError(const QString &code, const QString &detail);

    StudioShared *shared_;
    QTimer timer_;
    QElapsedTimer clock_;        // 録画を始めてから(全体)
    QElapsedTimer fileClock_;    // 今のファイルを始めてから
    QImage canvas_;
    QString dir_;
    QString file_;
    QString encoder_;
    int width_ = 1280;
    int height_ = 720;
    int fps_ = 30;
    int bitrate_ = 4000;
    int segmentSeconds_ = 0;
    qint64 frames_ = 0;
    qint64 dropped_ = 0;
    qint64 fileFrames_ = 0;
    bool running_ = false;
    void *pipeline_ = nullptr;   // GstElement*(ヘッダーに GStreamer を出さない)
    void *appsrc_ = nullptr;     // GstElement*
    void *audiosrc_ = nullptr;   // GstElement*(録音しないときは nullptr)
    OverlayPainter overlay_;
    // 録音
    bool audio_ = false;
    QString audioEncoder_;
    std::unique_ptr<alsa::SharedCapture> mic_;
    QMutex micMutex_;            // micData_ を守る(マイクのスレッドが足し、録画のスレッドが取り出す)
    QByteArray micData_;
    qint64 audioSamples_ = 0;    // 今のファイルに入れた音の長さ [サンプル]
};

} // namespace opencruise
