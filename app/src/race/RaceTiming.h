/**
 * @file RaceTiming.h
 * @brief レースモードの計測の計算(ラップ・区間・ベストとの差・ゴースト、速度の区間の計測、試験用の仮想コース)。
 *
 * 画面や設定には触らない(値を入れると結果が出るだけ)。保存・QML とのやり取りは RaceMode が行う。
 *
 * 座標: スタート地点を原点にした、東(x)・北(y)の m。時刻は秒(増え続ける時計。原点は問わない)。
 *
 * ラップの決め方: 線(スタートライン・区間の境目)を「進む向きに」横切ったときに区切る。測位は 1 秒に数回しか来ないので、
 * 横切る前後の 2 点を結んで、横切った時刻を求める(線の上で測位したときだけを数えると、最大で測位の間隔だけずれるため)。
 *  - 線の幅は左右 kLineHalfWidth m。止まっている間の測位の揺れで数えないよう、kMinCrossMs より遅いときは数えない
 *  - 周の長さが kMinLapS 秒 / kMinLapM m に満たないものは数えない(同じ所を行ったり来たり)
 *  - 測位が kMaxGapS 秒より長く途切れた周と、区間の境目を通っていない周(近道)は、参考にしてベストに使わない
 * 区間の境目は、コースで最初に走りきった周を 3 等分した所に、自動で決める。
 * ベストとの差: ベストの周の線の上で、今いる所にいちばん近い点を探し、そこを通ったときの時間と比べる(負 = 速い)。
 */
#pragma once

#include <QList>
#include <QString>
#include <QVariantMap>
#include <QtNumeric>

#include <array>
#include <vector>

namespace opencruise::race {

constexpr int kSectors = 3;

struct Fix { double t = 0, x = 0, y = 0, v = 0; };                       ///< 測位 1 回分(v は m/s。分からなければ NaN)
struct Line { double x = 0, y = 0, hx = 0, hy = 1; bool set = false; };  ///< 通る線。(hx, hy) は進む向き(長さ 1)
struct Sample { double t = 0, x = 0, y = 0, d = 0, v = 0; };             ///< 周の中の 1 点(t, d は周の始まりから)

struct Lap {
    int number = 0;
    double time = 0;                                    ///< [秒]
    std::array<double, kSectors> sectors{qQNaN(), qQNaN(), qQNaN()};
    bool valid = true;
    double topSpeed = 0;                                ///< [m/s]
    std::vector<Sample> samples;
    bool hasSectors() const { return qIsFinite(sectors[0]) && qIsFinite(sectors[1]) && qIsFinite(sectors[2]); }
};

class LapTimer {
public:
    static constexpr double kLineHalfWidth = 15.0, kMinCrossMs = 2.0, kMinLapS = 10.0, kMinLapM = 100.0, kMaxGapS = 2.0;
    enum class Event { None, Start, Sector, Lap };

    /** @brief コースを決める(計測はやり直し)。best は samples が空なら無し。 */
    void setCourse(const Line &start, const std::array<Line, kSectors - 1> &splits, const Lap &best);
    void reset();                                       ///< 計測をやり直す(最初の通過を待つ)
    Event feed(const Fix &f);

    bool running() const { return running_; }
    int number() const { return cur_.number; }
    double lapStart() const { return startT_; }         ///< 今の周を始めた時刻
    const Lap &current() const { return cur_; }         ///< 今の周(通った区間まで入っている)
    int sector() const { return sector_; }              ///< 今の区間(0〜2)
    const QList<Lap> &laps() const { return laps_; }    ///< 走りきった周(古い順。samples は最新とベストの分だけ残す)
    const Lap &best() const { return best_; }
    bool hasBest() const { return !best_.samples.empty(); }
    bool lastWasBest() const { return lastWasBest_; }
    const std::array<Line, kSectors - 1> &splits() const { return splits_; }
    bool splitsSet() const { return splits_[0].set && splits_[1].set; }
    /** @brief ベストとの差 [秒](負 = 速い。分からなければ NaN) */
    double delta() const { return delta_; }
    /** @brief ベストの周で、始まりから t 秒のときにいた所(終わった後は無し)。 */
    bool ghost(double t, double &x, double &y) const;

private:
    static bool cross(const Line &l, const Fix &a, const Fix &b, double &u);
    void beginLap(const Fix &at, int number);
    void finishLap(const Fix &at);
    void addSample(const Fix &f);
    void makeSplits(const Lap &lap);
    void updateDelta(const Fix &f);

    Line start_;
    std::array<Line, kSectors - 1> splits_;
    Lap best_, cur_;
    QList<Lap> laps_;
    Fix prev_;
    bool hasPrev_ = false, running_ = false, lastWasBest_ = false;
    double startT_ = 0, sectorT_ = 0, delta_ = qQNaN();
    int sector_ = 0;
    std::size_t ref_ = 0;                               ///< ベストの周の、今いる辺りの番号
};

/**
 * @brief 速度の区間の計測(加速計測)の 1 つの条件。
 *  speed    : from → to [km/h]。from < to なら加速、from > to なら減速(ブレーキ)の時間
 *  distance : 止まった所から to [m] まで進む時間
 */
struct RangeSpec {
    QString id;
    bool distance = false;
    double from = 0, to = 100;
    bool braking() const { return !distance && from > to; }
    bool ok() const { return distance ? to >= 10 : from != to && from >= 0 && to >= 0; }
};

struct RangeResult { double time = 0, distance = 0, peakG = 0, endKmh = 0; };

/** @brief 計測の間の速さの移り変わり(加速グラフ・通過タイム・最速との差に使う)。t は始まりから [秒]、v は [m/s]、d は [m]。 */
struct RangePoint { double t = 0, v = 0, d = 0; };
using RangeTrace = std::vector<RangePoint>;
/**
 * @brief 記録 trace で、条件の「進み具合」が level に初めて届いた時刻 [秒](届いていなければ NaN)。
 * level は、速度の条件なら速さ [km/h]、距離の条件なら距離 [m]。
 */
double rangeTimeAt(const RangeSpec &spec, const RangeTrace &trace, double level);
/** @brief 通過タイムを出す区切り(終わりを含む。0 → 100 なら 20, 40, 60, 80, 100)。 */
std::vector<double> rangeLevels(const RangeSpec &spec);

class RangeTimer {
public:
    enum class State { Idle, Ready, Running };          ///< 条件の速度の外 / いつでも始められる / 計測中
    explicit RangeTimer(const RangeSpec &spec = {}) : spec_(spec) {}
    const RangeSpec &spec() const { return spec_; }
    void reset() { state_ = State::Idle; hasPrev_ = false; }
    /** @brief 車速 [m/s] が来るたびに呼ぶ。計り終えたら true(結果は result())。 */
    bool feed(double t, double v);
    State state() const { return state_; }
    double startTime() const { return t0_; }
    const RangeResult &result() const { return result_; }
    double distance() const { return dist_; }
    /** @brief 今の計測(計っていなければ、最後に計り終えたもの)の移り変わり。途中でやめたものは残さない。 */
    const RangeTrace &trace() const { return state_ == State::Running ? running_ : finished_; }

private:
    void begin(double t, double v);
    RangeSpec spec_;
    RangeResult result_;
    RangeTrace running_, finished_;
    State state_ = State::Idle;
    bool hasPrev_ = false;
    double pt_ = 0, pv_ = 0, t0_ = 0, dist_ = 0, extreme_ = 0, peakG_ = 0, stillT_ = 0;
};

/** @brief 試験用の仮想コース(実在しない)。GPS が無くても画面と計測を確かめられるよう、ダミーの車にこの上を走らせる。 */
class DemoCircuit {
public:
    DemoCircuit();
    struct Pose { double x = 0, y = 0, heading = 0, curvature = 0; };   ///< heading は北 = 0 の時計回り [rad]、曲率は右が正
    double length() const { return double(pts_.size()) * step_; }
    Pose at(double s) const;
    /** @brief s の所で出してよい速さ [m/s](pace は速さの倍率。周ごとに少し変えて、同じタイムにならないようにする)。 */
    double targetSpeed(double s, double v, double pace) const;

private:
    struct P { double x, y, h, k, v; };
    std::vector<P> pts_;
    double step_ = 1.0;
};

} // namespace opencruise::race
