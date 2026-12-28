/**
 * @file StudioPlayer.h
 * @brief 録画した動画の再生(カメラ画面の「録画ファイル」から)と、一覧に出す小さな画像(サムネイル)作り。
 *
 * QML へは cameraStudio.player として渡す。Qt の QMediaPlayer を使わないのは、このアプリが音声の機器を占有して中で混ぜて
 * いるため(別の出口からは音を出せない)。GStreamer の playbin で開き、映像は appsink → VideoOutput、音は appsink →
 * alsa::Output(ALSA を使わないビルドでは autoaudiosink)へ流す。
 *  - コマ送りは、止めた状態で次のコマへ(step)/ 前のコマの時刻へ頭出し
 *  - 速さを変えている間(1 倍以外)は音を出さない
 * GStreamer なしのビルドでは open() が失敗する(state = "error")。
 */
#pragma once

#include <QObject>
#include <QPointer>
#include <QString>
#include <QTimer>
#include <QVariantMap>
#include <QVideoFrame>
#include <QVideoSink>

#include <functional>
#include <memory>
#include <mutex>

namespace opencruise {

namespace alsa { class QueueSource; }

class StudioPlayer : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString file READ file NOTIFY fileChanged)
    /** "stopped" / "playing" / "paused" / "ended" / "error" */
    Q_PROPERTY(QString state READ state NOTIFY stateChanged)
    Q_PROPERTY(double position READ position NOTIFY positionChanged)   ///< [秒]
    Q_PROPERTY(double duration READ duration NOTIFY positionChanged)   ///< [秒](分からなければ 0)
    Q_PROPERTY(double rate READ rate WRITE setRate NOTIFY rateChanged)
    /** 今の位置の車のデータ({ speed, rpm, … }。CSV が無ければ空) */
    Q_PROPERTY(QVariantMap values READ data NOTIFY dataChanged)
    Q_PROPERTY(bool hasData READ hasData NOTIFY fileChanged)
    /** 走った軌跡(CSV から。0..1 に収めた { x, y } の一覧。無ければ空) */
    Q_PROPERTY(QVariantList track READ track NOTIFY fileChanged)
    /** track の座標での今の位置 { x, y }(分からなければ空) */
    Q_PROPERTY(QVariantMap trackPoint READ trackPoint NOTIFY dataChanged)
public:
    explicit StudioPlayer(QObject *parent = nullptr);
    ~StudioPlayer() override;

    QString file() const { return file_; }
    QString state() const { return state_; }
    double position() const { return position_; }
    double duration() const { return duration_; }
    double rate() const { return rate_; }
    void setRate(double rate);
    QVariantMap data() const { return data_; }
    bool hasData() const { return !log_.isEmpty(); }
    QVariantList track() const { return track_; }
    QVariantMap trackPoint() const;
    /** @brief 音を出す機器と音量(0..1)の取り方を渡す。 */
    void setAudioOutput(std::function<QString()> device, std::function<double()> gain) { device_ = std::move(device); gain_ = std::move(gain); }

    Q_INVOKABLE void setVideoSink(QObject *sink);
    Q_INVOKABLE bool open(const QString &file);
    Q_INVOKABLE void play();
    Q_INVOKABLE void pause();
    Q_INVOKABLE void toggle() { if (state_ == QLatin1String("playing")) pause(); else play(); }
    Q_INVOKABLE void close();
    /** @brief 頭出し。exact が false なら近くの区切りへ(つまみを動かしている間の表示用。速い)。 */
    Q_INVOKABLE void seek(double seconds, bool exact);
    /** @brief コマ送り(dir: 1 = 次 / -1 = 前)。再生中なら止める。 */
    Q_INVOKABLE void step(int dir);

    /** @brief 動画・写真から幅 320 の JPEG を作る(別のスレッドから呼ぶ)。 */
    static bool makeThumbnail(const QString &file, const QString &jpeg);

    /** @brief 映像・音の受け口(GStreamer のスレッドから呼ばれる)。 */
    void deliverFrame(const QVideoFrame &frame, int generation);
    void deliverAudio(const QByteArray &pcm);

signals:
    void fileChanged();
    void stateChanged();
    void positionChanged();
    void rateChanged();
    void dataChanged();

private:
    void setState(const QString &state);
    void poll();
    void updateData();
    bool seekTo(double seconds, bool exact);
    void clearAudio();

    QString file_;
    QString state_ = QStringLiteral("stopped");
    double position_ = 0, duration_ = 0, rate_ = 1;
    double fps_ = 30;
    QVariantMap data_;
    QVariantList log_;
    QVariantList track_;
    double trackX_ = 0, trackY_ = 0, trackScale_ = 0;   // 軌跡の中心と大きさ(度)
    QPointer<QVideoSink> sink_;
    QVideoFrame lastFrame_;
    QTimer pollTimer_;
    void *pipeline_ = nullptr;       // GstElement*
    int generation_ = 0;             // 開くたびに増やす(前の動画の遅れて届いたコマを捨てる)
    std::function<QString()> device_;
    std::function<double()> gain_;
    std::mutex audioMutex_;
    std::shared_ptr<alsa::QueueSource> audio_;
    QString audioDevice_;
    std::atomic<bool> audible_{false};
};

} // namespace opencruise
