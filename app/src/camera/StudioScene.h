/**
 * @file StudioScene.h
 * @brief カメラ画面(CameraStudio)の「シーン」= 録画する 1 枚の画面に置いた物の一覧と、スレッド間で共有するデータ。
 *
 * シーンの物(StudioItem)は、画面全体を 0..1 とした位置・大きさ(x, y, w, h)を持ち、並び順が重なり順(後ろほど手前)。
 *  - camera   : カメラの映像(deviceId のカメラ。fill = はみ出しを切って埋める / mirror = 左右反転)
 *  - datetime : 日時(format は QDateTime の書式)
 *  - vehicle  : 車の値(metric。文字は QML の CameraStudioFeeder が作って setOverlayText で渡す)
 *  - text     : 自由な文字
 *  - gauge    : 録画用のゲージ(shape = "dial" 針 / "arc" 弧 / "hbar" 横バー / "vbar" 縦バー / "number" 数字)
 *  - graph    : 値の移り変わり(span 秒分)
 *  - gmeter   : 前後・左右の G(上 = 加速、右 = 右カーブ。max が外側の円の G)
 *  - timer    : 録画の経過時間(shape = "elapsed")/ ラップ(shape = "lap")
 *  - track    : 走った軌跡の小さな図(span = 最近の何 m か。0 なら録画を始めてから全部)
 *   gauge〜track は StudioOverlay の OverlayPainter が、録画と画面のプレビューの両方で同じように描く。
 *   ゲージ・グラフの値は、QML の CameraStudioFeeder が setOverlayValue で渡す(約 10 回/秒。間はなめらかにつなぐ)
 * StudioShared は、GUI スレッド(シーンの変更・文字の更新)、カメラの作業役(最新のフレーム)、録画の作業役(合成)が
 * 同時に触るので、すべて mutex で守る。
 */
#pragma once

#include <QColor>
#include <QElapsedTimer>
#include <QHash>
#include <QList>
#include <QMutex>
#include <QMutexLocker>
#include <QPointF>
#include <QRectF>
#include <QString>
#include <QVariantMap>
#include <QVideoFrame>
#include <QtNumeric>

namespace opencruise {

struct StudioItem {
    QString id;
    QString kind;            // "camera" / "datetime" / "vehicle" / "text" / "gauge" / "graph" / "gmeter" / "timer" / "track"
    QRectF rect;             // 画面全体を 0..1 とした位置・大きさ
    // camera
    QString deviceId;        // 空なら最初に見つかったカメラ
    bool fill = true;
    bool mirror = false;
    // 文字(datetime / vehicle / text)
    QString text;            // text の中身 / datetime の書式 / vehicle の項目 id
    QColor color = QColor(QStringLiteral("#ffffff"));
    bool background = true;  // 文字の後ろに半透明の黒を敷く
    int align = 0;           // 0 = 左 / 1 = 中央 / 2 = 右
    // gauge / graph / gmeter / timer / track
    QString shape;
    QColor accent = QColor(QStringLiteral("#ff8a00"));   // 差し色(針・帯・線)
    QString title;
    QString unit;
    int decimals = 0;
    double min = 0;
    double max = 100;
    double warn = qQNaN();   // これ以上(warnBelow なら以下)を赤にする。NaN なら無し
    bool warnBelow = false;
    double span = 0;

    bool painted() const {   // OverlayPainter が描く物か
        return kind == QLatin1String("gauge") || kind == QLatin1String("graph") || kind == QLatin1String("gmeter")
               || kind == QLatin1String("timer") || kind == QLatin1String("track");
    }

    static StudioItem fromVariant(const QVariantMap &m);
    QVariantMap toVariant() const;
};

/** @brief 時刻つきの値(ms は StudioShared の時計)。 */
struct StudioSample {
    qint64 ms = 0;
    double value = qQNaN();
};

/** @brief 1 つの物を描くときに使う、その時の値(StudioShared::live() で写し取る)。 */
struct StudioLive {
    qint64 nowMs = 0;
    double value = qQNaN();            // 表示する値(間をつないだもの)
    QList<StudioSample> history;       // グラフ用(古い順)
    bool gOk = false;
    double longG = 0, latG = 0;
    QList<QPointF> gTrail;             // x = 左右、y = 前後(古い順)
    qint64 elapsedMs = -1;             // 録画の経過(録画していなければ -1)
    int lapNumber = 0;                 // 今のラップの番号(計っていなければ 0)
    qint64 lapMs = 0, lastLapMs = -1, bestLapMs = -1;
    double lapDelta = qQNaN();         // ベストの周との差 [秒](レースモードで計っている間だけ。負 = 速い)
    bool posOk = false;
    double heading = 0;
    QList<QPointF> track;              // 出発点からの東・北 [m](古い順)
};

class StudioShared {
public:
    StudioShared() { clock_.start(); }
    qint64 nowMs() const { return clock_.elapsed(); }
    void setItems(const QList<StudioItem> &items) {
        QMutexLocker lock(&mutex_);
        items_ = items;
    }
    QList<StudioItem> items() const {
        QMutexLocker lock(&mutex_);
        return items_;
    }
    void setOverlayText(const QString &itemId, const QString &text) {
        QMutexLocker lock(&mutex_);
        overlay_.insert(itemId, text);
    }
    QString overlayText(const QString &itemId) const {
        QMutexLocker lock(&mutex_);
        return overlay_.value(itemId);
    }
    // ---- ゲージ・グラフの値 ----
    void setOverlayValue(const QString &itemId, double value) {
        QMutexLocker lock(&mutex_);
        Series &s = series_[itemId];
        const qint64 now = clock_.elapsed();
        s.history.append({now, value});
        while (s.history.size() > 2 && now - s.history.first().ms > kHistoryMs) s.history.removeFirst();
    }
    /** @brief 値の履歴を消す(シーンを切り替えた・計測値を変えたとき)。 */
    void clearOverlay() {
        QMutexLocker lock(&mutex_);
        series_.clear();
        overlay_.clear();
    }
    void clearOverlay(const QString &itemId) {
        QMutexLocker lock(&mutex_);
        series_.remove(itemId);
        overlay_.remove(itemId);
    }
    // ---- 車の動き(G・位置)とタイマー。CameraStudio が入れる ----
    void setMotion(bool gOk, double longG, double latG, bool posOk, double heading) {
        QMutexLocker lock(&mutex_);
        motion_.gOk = gOk;
        motion_.longG = longG;
        motion_.latG = latG;
        motion_.posOk = posOk;
        motion_.heading = heading;
        motion_.gTrail.append(QPointF(latG, longG));
        while (motion_.gTrail.size() > 15) motion_.gTrail.removeFirst();   // 1.5 秒分
    }
    void setTrack(const QList<QPointF> &track) {
        QMutexLocker lock(&mutex_);
        motion_.track = track;
    }
    /** @brief 時刻は nowMs() の値。始まっていなければ -1。 */
    void setTimers(qint64 recordStart, int lapNumber, qint64 lapStart, qint64 lastLap, qint64 bestLap) {
        QMutexLocker lock(&mutex_);
        recordStart_ = recordStart;
        lapStart_ = lapStart;
        motion_.lapNumber = lapNumber;
        motion_.lastLapMs = lastLap;
        motion_.bestLapMs = bestLap;
    }
    void setLapDelta(double seconds) {
        QMutexLocker lock(&mutex_);
        motion_.lapDelta = seconds;
    }
    StudioLive live(const QString &itemId) const {
        QMutexLocker lock(&mutex_);
        StudioLive l = motion_;
        l.nowMs = clock_.elapsed();
        l.elapsedMs = recordStart_ >= 0 ? l.nowMs - recordStart_ : -1;
        l.lapMs = lapStart_ >= 0 ? l.nowMs - lapStart_ : 0;
        const auto it = series_.constFind(itemId);
        if (it != series_.constEnd() && !it->history.isEmpty()) {
            l.history = it->history;
            const StudioSample &b = it->history.last();
            l.value = l.nowMs - b.ms > 3000 ? qQNaN() : b.value;   // 値が来なくなったら「--」
            if (it->history.size() > 1 && qIsFinite(l.value)) {
                // 値は約 0.1 秒ごとに来るので、1 つ前の値からなめらかに動かす
                const StudioSample &a = it->history.at(it->history.size() - 2);
                const double step = double(b.ms - a.ms);
                if (qIsFinite(a.value) && step > 0 && step < 500)
                    l.value = a.value + (b.value - a.value) * qBound(0.0, double(l.nowMs - b.ms) / step, 1.0);
            }
        }
        return l;
    }
    /** @brief カメラの最新のフレームを置く(カメラの作業役から呼ぶ)。 */
    void putFrame(const QString &deviceId, const QVideoFrame &frame) {
        QMutexLocker lock(&mutex_);
        frames_.insert(deviceId, frame);
    }
    void clearFrame(const QString &deviceId) {
        QMutexLocker lock(&mutex_);
        frames_.remove(deviceId);
    }
    QVideoFrame frame(const QString &deviceId) const {
        QMutexLocker lock(&mutex_);
        return frames_.value(deviceId);
    }

private:
    static constexpr qint64 kHistoryMs = 125000;   // グラフは最長 2 分
    struct Series { QList<StudioSample> history; };
    mutable QMutex mutex_;
    QElapsedTimer clock_;
    QHash<QString, Series> series_;
    StudioLive motion_;
    qint64 recordStart_ = -1;
    qint64 lapStart_ = -1;
    QList<StudioItem> items_;
    QHash<QString, QString> overlay_;
    QHash<QString, QVideoFrame> frames_;
};

} // namespace opencruise
