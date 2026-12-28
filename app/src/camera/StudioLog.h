/**
 * @file StudioLog.h
 * @brief 録画と一緒に残す記録(軌跡の GPX と、車のデータの CSV)、ラップの計測。
 *
 *  - <動画の名前>.gpx : 位置が分かる間、1 秒に 1 点。地図アプリで軌跡として開ける
 *  - <動画の名前>.csv : 1 秒に 5 行。時刻・動画の中の秒数・車速など・G・舵角・位置。表計算ソフトで開ける(UTF-8。見出しは日本語)
 * 動画と同じく途中で電源が切れても読めるように、GPX は 1 点ごとに終わりのタグまで書き直す。
 */
#pragma once

#include <QElapsedTimer>
#include <QFile>
#include <QList>
#include <QPointF>
#include <QString>
#include <QVariantMap>

namespace opencruise {

class MotionData;

class StudioLog {
public:
    ~StudioLog() { close(); }
    /** @brief 動画 videoFile の記録を始める(前の記録は閉じる)。 */
    void open(const QString &videoFile);
    void close();
    bool isOpen() const { return !base_.isEmpty(); }
    /** @brief 車のデータを 1 行足す。values は kColumns の id → 値(無ければ空欄)。 */
    void addRow(const QVariantMap &values, const MotionData &motion);

    /** @brief CSV を読む(再生画面用)。{ t, speed, rpm, … } の一覧(古い順)。 */
    static QVariantList load(const QString &videoFile);
    /** @brief 動画・写真と一緒に扱うファイル(ある物だけ)。 */
    static QStringList siblings(const QString &file);

private:
    void addPoint(const MotionData &motion);
    QString base_;
    QElapsedTimer clock_;
    QFile csv_;
    QFile gpx_;
    qint64 lastPointMs_ = -10000;
};

/** @brief 決めた地点を通ったかの判定(位置で自動のラップ)。 */
class LapGate {
public:
    void reset() { armed_ = false; inside_ = false; }
    /**
     * @brief 地点までの距離が来るたびに呼ぶ。通り過ぎたら、いちばん近かった時刻 [ms] を返す(それ以外は -1)。
     * 一度 60 m 以上離れてから 30 m 以内に入ったときだけ数える(止まっている・行ったり来たりで何度も数えないように)
     */
    qint64 update(double distanceM, qint64 nowMs);

private:
    bool armed_ = false;
    bool inside_ = false;
    double best_ = 0;
    qint64 bestMs_ = 0;
};

} // namespace opencruise
