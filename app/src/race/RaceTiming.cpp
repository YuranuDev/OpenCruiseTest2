/**
 * @file RaceTiming.cpp
 * @brief レースモードの計測の計算の実装。
 */
#include "RaceTiming.h"

#include <algorithm>
#include <cmath>

namespace opencruise::race {

namespace {
constexpr double kPi = 3.14159265358979323846;
constexpr double kG = 9.80665;
constexpr double kStillMs = 0.15;      ///< これより遅ければ止まっているとみなす [m/s]
double lerp(double a, double b, double u) { return a + (b - a) * u; }
Fix between(const Fix &a, const Fix &b, double u) { return {lerp(a.t, b.t, u), lerp(a.x, b.x, u), lerp(a.y, b.y, u), lerp(a.v, b.v, u)}; }
} // namespace

// ---------------------------------------------------------------- ラップ
void LapTimer::setCourse(const Line &start, const std::array<Line, kSectors - 1> &splits, const Lap &best) {
    start_ = start;
    splits_ = splits;
    best_ = best;
    reset();
}

void LapTimer::reset() {
    laps_.clear();
    cur_ = Lap();
    hasPrev_ = running_ = lastWasBest_ = false;
    delta_ = qQNaN();
    sector_ = 0;
    ref_ = 0;
}

bool LapTimer::cross(const Line &l, const Fix &a, const Fix &b, double &u) {
    if (!l.set) return false;
    const double da = (a.x - l.x) * l.hx + (a.y - l.y) * l.hy;
    const double db = (b.x - l.x) * l.hx + (b.y - l.y) * l.hy;
    if (!(da < 0 && db >= 0)) return false;             // 進む向きに越えたときだけ
    u = -da / (db - da);
    const double x = lerp(a.x, b.x, u) - l.x, y = lerp(a.y, b.y, u) - l.y;
    return std::abs(x * l.hy - y * l.hx) <= kLineHalfWidth;
}

void LapTimer::addSample(const Fix &f) {
    Sample s{f.t - startT_, f.x, f.y, 0, f.v};
    if (!cur_.samples.empty()) {
        const Sample &p = cur_.samples.back();
        s.d = p.d + std::hypot(f.x - p.x, f.y - p.y);
    }
    cur_.samples.push_back(s);
    cur_.topSpeed = std::max(cur_.topSpeed, f.v);
}

void LapTimer::beginLap(const Fix &at, int number) {
    cur_ = Lap();
    cur_.number = number;
    startT_ = sectorT_ = at.t;
    sector_ = 0;
    ref_ = 0;
    running_ = true;
    addSample(at);
}

// 走りきった周を 3 等分した所に、区間の境目を置く
void LapTimer::makeSplits(const Lap &lap) {
    const double total = lap.samples.back().d;
    for (int i = 0; i < kSectors - 1; ++i) {
        const double want = total * (i + 1) / kSectors;
        std::size_t k = 1;
        while (k + 1 < lap.samples.size() && lap.samples[k].d < want) ++k;
        const Sample &a = lap.samples[k - 1], &b = lap.samples[k];
        const double u = b.d > a.d ? (want - a.d) / (b.d - a.d) : 0.0;
        // 向きは、少し離れた前後の点で決める(近い 2 点だと測位の揺れで曲がる)
        std::size_t i0 = k - 1, i1 = k;
        while (i0 > 0 && want - lap.samples[i0].d < 8) --i0;
        while (i1 + 1 < lap.samples.size() && lap.samples[i1].d - want < 8) ++i1;
        const double dx = lap.samples[i1].x - lap.samples[i0].x, dy = lap.samples[i1].y - lap.samples[i0].y;
        const double n = std::max(1e-6, std::hypot(dx, dy));
        splits_[i] = {lerp(a.x, b.x, u), lerp(a.y, b.y, u), dx / n, dy / n, true};
    }
}

void LapTimer::finishLap(const Fix &at) {
    addSample(at);
    cur_.time = at.t - startT_;
    if (splitsSet()) {
        if (sector_ == kSectors - 1) cur_.sectors[sector_] = at.t - sectorT_;
        else cur_.valid = false;                        // 境目を通っていない(近道など)
    } else if (cur_.valid) {
        makeSplits(cur_);
        // この周の区間タイムは、残しておいた点から求める
        double from = 0;
        int k = 0;
        for (std::size_t i = 1; i < cur_.samples.size() && k < kSectors - 1; ++i) {
            const Sample &a = cur_.samples[i - 1], &b = cur_.samples[i];
            double u = 0;
            if (!cross(splits_[k], {a.t, a.x, a.y, a.v}, {b.t, b.x, b.y, b.v}, u)) continue;
            const double t = lerp(a.t, b.t, u);
            cur_.sectors[k++] = t - from;
            from = t;
        }
        if (k == kSectors - 1) cur_.sectors[k] = cur_.time - from;
    }
    lastWasBest_ = cur_.valid && (!hasBest() || cur_.time < best_.time);
    if (lastWasBest_) best_ = cur_;
    if (!laps_.isEmpty()) laps_.last().samples.clear(); // 長く走っても増え続けないように
    laps_ << cur_;
}

LapTimer::Event LapTimer::feed(const Fix &in) {
    Fix f = in;
    Event ev = Event::None;
    if (!start_.set) return ev;
    if (!hasPrev_) {
        if (!qIsFinite(f.v)) f.v = 0;
        prev_ = f;
        hasPrev_ = true;
        return ev;
    }
    const double dt = f.t - prev_.t;
    if (dt <= 0) return ev;
    const double moved = std::hypot(f.x - prev_.x, f.y - prev_.y);
    if (!qIsFinite(f.v)) f.v = moved / dt;
    const bool gap = dt > kMaxGapS;
    if (running_ && gap) cur_.valid = false;
    const bool fast = (qIsFinite(in.v) ? in.v : moved / dt) >= kMinCrossMs;   // 止まっている間の測位の揺れは数えない

    double u = 0;
    if (running_ && fast && splitsSet() && sector_ < kSectors - 1 && cross(splits_[sector_], prev_, f, u)) {
        const double t = lerp(prev_.t, f.t, u);
        cur_.sectors[sector_++] = t - sectorT_;
        sectorT_ = t;
        ev = Event::Sector;
    }
    if (fast && cross(start_, prev_, f, u)) {
        const Fix at = between(prev_, f, u);
        if (!running_) {
            beginLap(at, 1);
            ev = Event::Start;
        } else if (at.t - startT_ >= kMinLapS && cur_.samples.back().d >= kMinLapM) {
            finishLap(at);
            beginLap(at, laps_.last().number + 1);
            ev = Event::Lap;
        }
    }
    if (running_) {
        addSample(f);
        updateDelta(f);
    }
    prev_ = f;
    return ev;
}

void LapTimer::updateDelta(const Fix &f) {
    delta_ = qQNaN();
    if (!hasBest() || best_.samples.size() < 2) return;
    const auto &s = best_.samples;
    // 今いる辺りの少し手前から、150 m 先までで、いちばん近い所を探す(コースが隣り合っていても、飛び移らないように)
    std::size_t i = ref_;
    while (i > 0 && s[ref_].d - s[i].d < 25) --i;
    double nearest = 1e18, time = 0;
    std::size_t found = ref_;
    for (; i + 1 < s.size() && s[i].d - s[ref_].d < 150; ++i) {
        const double ex = s[i + 1].x - s[i].x, ey = s[i + 1].y - s[i].y, len2 = ex * ex + ey * ey;
        const double u = len2 > 0 ? std::clamp(((f.x - s[i].x) * ex + (f.y - s[i].y) * ey) / len2, 0.0, 1.0) : 0.0;
        const double d = std::hypot(f.x - (s[i].x + ex * u), f.y - (s[i].y + ey * u));
        if (d < nearest) { nearest = d; found = i; time = lerp(s[i].t, s[i + 1].t, u); }
    }
    if (nearest > 40) return;                           // コースから外れている
    ref_ = found;
    delta_ = (f.t - startT_) - time;
}

bool LapTimer::ghost(double t, double &x, double &y) const {
    const auto &s = best_.samples;
    if (s.size() < 2 || t < 0 || t > s.back().t) return false;
    const auto it = std::lower_bound(s.begin() + 1, s.end() - 1, t, [](const Sample &a, double v) { return a.t < v; });
    const Sample &b = *it, &a = *(it - 1);
    const double u = b.t > a.t ? std::clamp((t - a.t) / (b.t - a.t), 0.0, 1.0) : 0.0;
    x = lerp(a.x, b.x, u);
    y = lerp(a.y, b.y, u);
    return true;
}

// ---------------------------------------------------------------- 速度の区間
double rangeTimeAt(const RangeSpec &spec, const RangeTrace &trace, double level) {
    const double sign = spec.braking() ? -1.0 : 1.0;
    const auto at = [&](const RangePoint &p) { return spec.distance ? p.d : p.v * 3.6; };
    for (std::size_t i = 0; i < trace.size(); ++i) {
        const double b = at(trace[i]);
        if ((b - level) * sign < -1e-6) continue;
        if (i == 0) return trace[0].t;
        const double a = at(trace[i - 1]);
        return std::abs(b - a) > 1e-9 ? lerp(trace[i - 1].t, trace[i].t, std::clamp((level - a) / (b - a), 0.0, 1.0)) : trace[i].t;
    }
    return qQNaN();
}

std::vector<double> rangeLevels(const RangeSpec &spec) {
    const double from = spec.distance ? 0.0 : spec.from, span = std::abs(spec.to - from), sign = spec.to >= from ? 1.0 : -1.0;
    double step = 10;
    const std::vector<double> steps = spec.distance ? std::vector<double>{25, 50, 100, 200, 250, 500} : std::vector<double>{5, 10, 20, 25, 50};
    for (const double s : steps) {
        step = s;
        if (span / s <= 6.01) break;                    // 6 つまでに収まる、いちばん細かい区切り
    }
    std::vector<double> out;
    for (double x = sign > 0 ? std::floor(from / step + 1e-9) * step + step : std::ceil(from / step - 1e-9) * step - step;
         (spec.to - x) * sign > 1e-6; x += step * sign) out.push_back(x);
    out.push_back(spec.to);
    return out;
}

void RangeTimer::begin(double t, double v) {
    state_ = State::Running;
    t0_ = t;
    dist_ = peakG_ = 0;
    running_ = {{0, v, 0}};
}

bool RangeTimer::feed(double t, double v) {
    if (!qIsFinite(v) || !spec_.ok()) { reset(); return false; }
    if (!hasPrev_ || t <= pt_ || t - pt_ > 1.0 || std::abs(v - pv_) / (t - pt_) > 100) {   // 最初・値が途切れた・ありえない飛び(約 10 G): 計り直し
        state_ = State::Idle;
        pt_ = t; pv_ = v; stillT_ = v < kStillMs ? t : -1; hasPrev_ = true;
        return false;
    }
    const double from = spec_.distance ? 0.0 : spec_.from / 3.6, to = spec_.to / 3.6, dt = t - pt_;
    const bool down = spec_.braking(), fromStill = !down && from < kStillMs;
    const auto when = [&](double level) { return pt_ + dt * std::clamp((level - pv_) / (v - pv_), 0.0, 1.0); };
    bool done = false;
    double segStart = pt_, segV = pv_;                  // この区切りのうち、計測に入る部分

    if (state_ != State::Running) {
        bool start = false;
        double at = pt_;
        if (fromStill) {                                // 止まった所から: 動き出したとき(その直前まで止まっていた時刻)
            start = pv_ < kStillMs && v >= kStillMs;
        } else if (down ? (pv_ >= from && v < from) : (pv_ <= from && v > from)) {
            start = true;
            at = when(from);
        }
        if (start) {
            segStart = at;
            segV = fromStill ? pv_ : from;
            begin(at, segV);
            extreme_ = v;
        } else {
            state_ = (fromStill ? v < kStillMs : down ? v >= from : v <= from) ? State::Ready : State::Idle;
        }
    }
    if (state_ == State::Running) {
        const double segDist = (segV + v) / 2 * (t - segStart);
        peakG_ = std::max(peakG_, std::abs(v - pv_) / dt / kG);
        double end = t;
        if (spec_.distance) {
            if (dist_ + segDist >= spec_.to) {
                end = segStart + (t - segStart) * (spec_.to - dist_) / segDist;
                done = true;
            }
        } else if (down ? v <= std::max(to, kStillMs) : v >= to) {
            const double level = down ? std::max(to, kStillMs) : to;
            end = std::max(segStart, when(level));
            done = true;
        }
        if (done) {
            const double part = t > segStart ? (end - segStart) / (t - segStart) : 0.0, ve = lerp(segV, v, part);
            result_ = {end - t0_, spec_.distance ? spec_.to : dist_ + (segV + ve) / 2 * (end - segStart), peakG_, ve * 3.6};
            running_.push_back({end - t0_, spec_.distance ? ve : to, result_.distance});
            finished_ = std::move(running_);
            running_.clear();
            state_ = State::Idle;
        } else {
            dist_ += segDist;
            running_.push_back({t - t0_, v, dist_});
            // 途中でやめた: 逆向きに 8 km/h より大きく変わった(変速の間の落ち込みでは、やめない)
            extreme_ = down ? std::min(extreme_, v) : std::max(extreme_, v);
            if (std::abs(v - extreme_) > 8 / 3.6 || (!down && v < kStillMs)) state_ = State::Idle;
        }
    }
    pt_ = t;
    pv_ = v;
    return done;
}

// ---------------------------------------------------------------- 試験用の仮想コース
DemoCircuit::DemoCircuit() {
    // 通る点(m)。Catmull-Rom でなめらかにつなぐ。長い直線・ヘアピン・切り返しのある、およそ 1.9 km の右回り
    static const double c[][2] = {{0, 0}, {0, 130}, {0, 260}, {6, 380}, {52, 452}, {130, 448}, {178, 392}, {172, 318}, {206, 258},
                                  {280, 246}, {338, 206}, {330, 138}, {268, 112}, {214, 76}, {226, 6}, {290, -46}, {296, -116},
                                  {238, -160}, {150, -166}, {60, -156}, {8, -104}};
    const int n = int(std::size(c));
    std::vector<P> raw;
    for (int i = 0; i < n; ++i) {
        const double *p0 = c[(i + n - 1) % n], *p1 = c[i], *p2 = c[(i + 1) % n], *p3 = c[(i + 2) % n];
        for (int k = 0; k < 200; ++k) {
            const double u = k / 200.0, u2 = u * u, u3 = u2 * u;
            const auto f = [&](int a) {
                return 0.5 * (2 * p1[a] + (p2[a] - p0[a]) * u + (2 * p0[a] - 5 * p1[a] + 4 * p2[a] - p3[a]) * u2
                              + (3 * p1[a] - p0[a] - 3 * p2[a] + p3[a]) * u3);
            };
            raw.push_back({f(0), f(1), 0, 0, 0});
        }
    }
    // 1 m ごとの点に並べ直す
    double total = 0;
    std::vector<double> d(raw.size() + 1, 0);
    for (std::size_t i = 0; i < raw.size(); ++i) {
        const P &a = raw[i], &b = raw[(i + 1) % raw.size()];
        total += std::hypot(b.x - a.x, b.y - a.y);
        d[i + 1] = total;
    }
    const int m = int(total);
    step_ = total / m;
    std::size_t j = 0;
    for (int i = 0; i < m; ++i) {
        const double s = i * step_;
        while (d[j + 1] < s) ++j;
        const P &a = raw[j], &b = raw[(j + 1) % raw.size()];
        const double u = (s - d[j]) / std::max(1e-9, d[j + 1] - d[j]);
        pts_.push_back({lerp(a.x, b.x, u), lerp(a.y, b.y, u), 0, 0, 0});
    }
    const auto at = [&](int i) -> P & { return pts_[std::size_t(((i % m) + m) % m)]; };
    for (int i = 0; i < m; ++i) at(i).h = std::atan2(at(i + 4).x - at(i - 4).x, at(i + 4).y - at(i - 4).y);
    for (int i = 0; i < m; ++i) at(i).k = std::remainder(at(i + 6).h - at(i - 6).h, 2 * kPi) / (12 * step_);
    // 曲がり具合で出せる速さ(横 0.75 G)と、その手前からのブレーキ(0.5 G)
    for (P &p : pts_) p.v = std::min(150 / 3.6, std::sqrt(0.75 * kG / std::max(1e-4, std::abs(p.k))));
    for (int i = 2 * m; i > 0; --i) at(i - 1).v = std::min(at(i - 1).v, std::sqrt(at(i).v * at(i).v + 2 * 0.5 * kG * step_));
}

DemoCircuit::Pose DemoCircuit::at(double s) const {
    const double q = std::fmod(std::fmod(s, length()) + length(), length()) / step_;
    const std::size_t i = std::size_t(q) % pts_.size(), j = (i + 1) % pts_.size();
    const double u = q - std::floor(q);
    const P &a = pts_[i], &b = pts_[j];
    return {lerp(a.x, b.x, u), lerp(a.y, b.y, u), a.h + std::remainder(b.h - a.h, 2 * kPi) * u, lerp(a.k, b.k, u)};
}

double DemoCircuit::targetSpeed(double s, double v, double pace) const {
    const double q = std::fmod(std::fmod(s + v * 0.35, length()) + length(), length()) / step_;   // 反応の遅れの分、少し先を見る
    return pts_[std::size_t(q) % pts_.size()].v * pace;
}

} // namespace opencruise::race
