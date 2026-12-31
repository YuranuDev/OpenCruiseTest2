/**
 * @file RaceMode.cpp
 * @brief レースモード(試験的な機能)の実装。
 */
#include "RaceMode.h"

#include "core/Log.h"
#include "vehicle/MotionData.h"
#include "vehicle/VehicleDataManager.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QSettings>
#include <QStandardPaths>
#include <QUuid>

#include <algorithm>
#include <cmath>

namespace opencruise {

using race::Lap;
using race::Line;
using race::RangeSpec;
using race::RangeTimer;
using race::kSectors;

namespace {
constexpr double kPi = 3.14159265358979323846;
constexpr double kMetersPerDegLat = 111320.0;          // MotionData と同じ
constexpr int kMaxRecords = 30, kMaxSessions = 200;
constexpr double kDemoLat = 35.681236, kDemoLon = 139.767125;   // 仮想コースの原点(位置そのものに意味は無い)

QSettings openStore() {
    return QSettings(QSettings::IniFormat, QSettings::UserScope, QStringLiteral("OpenCruise"), QStringLiteral("OpenCruise"));
}
QString newId() { return QUuid::createUuid().toString(QUuid::Id128).left(12); }
double finiteOr(double v, double other) { return qIsFinite(v) ? v : other; }
double rounded(double v, double unit) { return std::round(v / unit) * unit; }
QVariantList sectorTimes(const std::array<double, kSectors> &s) {
    QVariantList l;
    for (double v : s) l << finiteOr(v, -1);
    return l;
}
std::array<double, kSectors> readSectors(const QJsonArray &a) {
    std::array<double, kSectors> s;
    for (int i = 0; i < kSectors; ++i) { const double v = a.at(i).toDouble(-1); s[i] = v > 0 ? v : qQNaN(); }
    return s;
}
QJsonArray writeLine(const Line &l) { return l.set ? QJsonArray{l.x, l.y, l.hx, l.hy} : QJsonArray{}; }
Line readLine(const QJsonArray &a) {
    if (a.size() != 4) return {};
    return {a[0].toDouble(), a[1].toDouble(), a[2].toDouble(), a[3].toDouble(), true};
}
bool writeJson(const QString &path, const QJsonDocument &doc) {
    QDir().mkpath(QFileInfo(path).absolutePath());
    QSaveFile f(path);                                 // 書いている途中で電源が切れても、前の内容が残る
    if (f.open(QIODevice::WriteOnly) && f.write(doc.toJson(QJsonDocument::Compact)) >= 0 && f.commit()) return true;
    log::warn("RACE", QStringLiteral("cannot write %1").arg(path));
    return false;
}
QJsonDocument readJson(const QString &path) {
    QFile f(path);
    return f.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(f.readAll()) : QJsonDocument();
}
} // namespace

QString RaceMode::folder() {
    return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + QStringLiteral("/OpenCruise/race");
}

RaceMode::RaceMode(MotionData *motion, VehicleDataManager *vehicle, QObject *parent)
    : QObject(parent), motion_(motion), vehicle_(vehicle), rng_(std::random_device{}()) {
    const QSettings store = openStore();
    enabled_ = store.value(QStringLiteral("race/enabled"), false).toBool();
    autoRecord_ = store.value(QStringLiteral("race/autoRecord"), true).toBool();
    shiftFrom_ = std::clamp(store.value(QStringLiteral("race/shiftFrom"), 4500).toInt(), 1000, 12000);
    shiftTo_ = std::clamp(store.value(QStringLiteral("race/shiftTo"), 6300).toInt(), shiftFrom_ + 100, 13000);
    loadFiles();
    connect(motion, &MotionData::positionFix, this, &RaceMode::onFix);
    connect(motion, &MotionData::changed, this, &RaceMode::onMotion);
    vehicle->setMockTarget([this]() { return demoTarget(); });
    motion->setMockPath([this](double meters, MotionData::MockPose &p) { return demoPath(meters, p.lat, p.lon, p.heading, p.curvature); });
}

double RaceMode::now() const { return motion_ ? motion_->nowMs() / 1000.0 : 0.0; }

// ---------------------------------------------------------------- 設定
void RaceMode::setEnabled(bool on) {
    if (on == enabled_) return;
    enabled_ = on;
    if (!on) { stop(); setRangeActive(false); setDemo(QString()); }
    openStore().setValue(QStringLiteral("race/enabled"), on);
    log::info("RACE", on ? QStringLiteral("race mode on") : QStringLiteral("race mode off"));
    emit settingsChanged();
}
void RaceMode::setAutoRecord(bool on) {
    if (on == autoRecord_) return;
    autoRecord_ = on;
    openStore().setValue(QStringLiteral("race/autoRecord"), on);
    emit settingsChanged();
}
void RaceMode::setShiftFrom(int rpm) {
    rpm = std::clamp(rpm, 1000, 12000);
    if (rpm == shiftFrom_) return;
    shiftFrom_ = rpm;
    openStore().setValue(QStringLiteral("race/shiftFrom"), rpm);
    if (shiftTo_ < rpm + 100) setShiftTo(rpm + 100);
    emit settingsChanged();
}
void RaceMode::setShiftTo(int rpm) {
    rpm = std::clamp(rpm, shiftFrom_ + 100, 13000);
    if (rpm == shiftTo_) return;
    shiftTo_ = rpm;
    openStore().setValue(QStringLiteral("race/shiftTo"), rpm);
    emit settingsChanged();
}

// ---------------------------------------------------------------- コース
QVariantList RaceMode::courses() const {
    QVariantList l;
    for (const Course &c : courses_)
        l << QVariantMap{{QStringLiteral("id"), c.id}, {QStringLiteral("name"), c.name}, {QStringLiteral("demo"), c.demo},
                         {QStringLiteral("length"), c.demo ? circuit_.length() : c.best.samples.empty() ? 0.0 : c.best.samples.back().d},
                         {QStringLiteral("best"), c.best.samples.empty() ? -1.0 : c.best.time}};
    return l;
}

QVariantList RaceMode::outline() const {
    QVariantList l;
    if (index_ < 0) return l;
    const Course &c = courses_[index_];
    const auto put = [&l](double x, double y) { l << rounded(x, 0.1) << rounded(y, 0.1); };
    if (c.demo) {
        const auto o = circuit_.at(0);
        for (double s = 0; s < circuit_.length(); s += 4) { const auto p = circuit_.at(s); put(p.x - o.x, p.y - o.y); }
    } else {
        double last = -100;
        for (const race::Sample &s : c.best.samples)
            if (s.d - last >= 3) { put(s.x, s.y); last = s.d; }
    }
    return l;
}

QVariantList RaceMode::splitPoints() const {
    QVariantList l;
    if (index_ < 0) return l;
    for (const Line &s : active_ ? timer_.splits() : courses_[index_].splits)
        if (s.set) l << s.x << s.y;
    return l;
}

void RaceMode::toXy(double lat, double lon, double &x, double &y) const {
    const Course &c = courses_[index_];
    y = (lat - c.lat) * kMetersPerDegLat;
    x = (lon - c.lon) * kMetersPerDegLat * std::cos(c.lat * kPi / 180.0);
}

void RaceMode::loadCourse(int index) {
    index_ = index >= 0 && index < courses_.size() ? index : -1;
    if (index_ >= 0) timer_.setCourse(courses_[index_].line, courses_[index_].splits, courses_[index_].best);
    else timer_.setCourse({}, {}, {});
    laps_.clear();
    marks_ = lastMarks_ = {};
    hasPos_ = hasGhost_ = false;
    if (index_ >= 0 && now() * 1000 - lastFixMs_ < 5000) { toXy(lastLat_, lastLon_, px_, py_); hasPos_ = true; }
    emit coursesChanged();
    emit lapChanged();
    emit live();
}

bool RaceMode::createCourseHere() {
    if (active_ || !motion_ || !motion_->positionAvailable() || demo_ == QLatin1String("circuit")) return false;
    Course c;
    c.id = newId();
    int n = 1;
    const auto used = [this](const QString &name) { return std::any_of(courses_.begin(), courses_.end(), [&](const Course &o) { return o.name == name; }); };
    while (used(QStringLiteral("コース %1").arg(n))) ++n;
    c.name = QStringLiteral("コース %1").arg(n);
    c.lat = motion_->latitude();
    c.lon = motion_->longitude();
    // 進む向きは、動いた 2 点から(止まっている間の GPS の向きは当てにならない)。まだ動いていなければ GPS の向き
    const double h = motion_->heading() * kPi / 180.0;
    c.line = {0, 0, hasDir_ ? dirX_ : std::sin(h), hasDir_ ? dirY_ : std::cos(h), true};
    courses_ << c;
    log::info("RACE", QStringLiteral("course created (%1)").arg(c.id));
    loadCourse(int(courses_.size()) - 1);
    if (!motion_->positionMock()) { saveCourses(); openStore().setValue(QStringLiteral("race/course"), c.id); }
    return true;
}

void RaceMode::selectCourse(int index) {
    if (active_ || index == index_ || index < 0 || index >= courses_.size() || demo_ == QLatin1String("circuit")) return;
    openStore().setValue(QStringLiteral("race/course"), courses_[index].id);
    loadCourse(index);
}
void RaceMode::renameCourse(int index, const QString &name) {
    const QString n = name.trimmed().left(20);
    if (index < 0 || index >= courses_.size() || courses_[index].demo || n.isEmpty() || n == courses_[index].name) return;
    courses_[index].name = n;
    saveCourses();
    emit coursesChanged();
}
void RaceMode::removeCourse(int index) {
    if (active_ || index < 0 || index >= courses_.size() || courses_[index].demo) return;
    courses_.removeAt(index);
    if (beforeDemo_ > index) --beforeDemo_;
    else if (beforeDemo_ == index) beforeDemo_ = -1;
    saveCourses();
    loadCourse(index_ == index ? std::min(index, int(courses_.size()) - 1) : index_ > index ? index_ - 1 : index_);
}
void RaceMode::clearBest(int index) {
    if (active_ || index < 0 || index >= courses_.size()) return;
    Course &c = courses_[index];
    c.best = Lap();
    c.splits = {};
    c.bestSectors = {qQNaN(), qQNaN(), qQNaN()};
    saveCourses();
    if (index == index_) loadCourse(index);
    else emit coursesChanged();
}

// ---------------------------------------------------------------- 計測
QString RaceMode::state() const {
    return !active_ ? QStringLiteral("idle") : timer_.running() ? QStringLiteral("running") : QStringLiteral("waiting");
}
double RaceMode::elapsed() const { return active_ && timer_.running() ? std::max(0.0, now() - timer_.lapStart()) : 0.0; }

QVariantList RaceMode::sectors() const {
    QVariantList l;
    for (int i = 0; i < kSectors; ++i)
        l << QVariantMap{{QStringLiteral("time"), finiteOr(timer_.current().sectors[i], -1)}, {QStringLiteral("mark"), marks_[i]}};
    return l;
}
double RaceMode::bestTime() const { return timer_.hasBest() ? timer_.best().time : -1.0; }
double RaceMode::idealTime() const {
    if (index_ < 0) return -1;
    const auto &s = courses_[index_].bestSectors;
    return finiteOr(s[0] + s[1] + s[2], -1);
}
QVariantList RaceMode::trail() const {
    QVariantList l;
    double last = -100;
    for (const race::Sample &s : timer_.current().samples)
        if (s.d - last >= 3) { l << s.x << s.y; last = s.d; }
    return l;
}

bool RaceMode::start() {
    if (active_ || index_ < 0 || !motion_) return false;
    loadCourse(index_);
    active_ = true;
    sessionMock_ = courses_[index_].demo;
    sessionId_ = QDateTime::currentDateTime().toString(QStringLiteral("yyyyMMdd-HHmmss"));
    sessionDate_ = QDateTime::currentDateTime().toString(QStringLiteral("yyyy/MM/dd HH:mm"));
    video_.clear();
    top_ = maxLat_ = maxAccel_ = maxBrake_ = 0;
    log::info("RACE", QStringLiteral("armed (course %1)").arg(courses_[index_].id));
    emit stateChanged();
    return true;
}

void RaceMode::stop() {
    if (!active_) return;
    saveSession();
    active_ = false;
    log::info("RACE", QStringLiteral("stopped (%1 laps)").arg(laps_.size()));
    const QVariantList keep = laps_;                    // 終わった後も、走った周の一覧は見えるように残す
    if (index_ >= 0) timer_.setCourse(courses_[index_].line, courses_[index_].splits, courses_[index_].best);
    laps_ = keep;
    marks_ = {};
    hasGhost_ = false;
    emit stateChanged();
    emit lapChanged();
    emit coursesChanged();
    emit live();
}

void RaceMode::setVideoFile(const QString &path) {
    if (active_ && video_.isEmpty() && !path.isEmpty()) video_ = path;
}

void RaceMode::onFix(double lat, double lon, qint64 ms) {
    // 進む向き(3 m 以上動くごとに)
    const double cosLat = std::cos(lat * kPi / 180.0);
    if (!hasHead_ || ms - lastFixMs_ > 5000) {
        hasHead_ = true;
        hasDir_ = false;
        headLat_ = lat;
        headLon_ = lon;
    } else {
        const double dx = (lon - headLon_) * kMetersPerDegLat * cosLat, dy = (lat - headLat_) * kMetersPerDegLat, d = std::hypot(dx, dy);
        if (d >= 3) { dirX_ = dx / d; dirY_ = dy / d; hasDir_ = true; headLat_ = lat; headLon_ = lon; }
    }
    lastLat_ = lat;
    lastLon_ = lon;
    lastFixMs_ = ms;
    if (index_ < 0) return;
    toXy(lat, lon, px_, py_);
    hasPos_ = true;
    if (active_) {
        if (motion_->positionMock()) sessionMock_ = true;
        const auto before = timer_.current().sectors;
        const auto ev = timer_.feed({ms / 1000.0, px_, py_, motion_->speedAvailable() ? motion_->speedKmh() / 3.6 : qQNaN()});
        if (ev == race::LapTimer::Event::Start) {
            log::info("RACE", QStringLiteral("lap 1 started"));
            emit stateChanged();
            emit lapChanged();
        } else if (ev == race::LapTimer::Event::Sector) {
            for (int i = 0; i < kSectors; ++i) {
                const double t = timer_.current().sectors[i];
                if (!qIsFinite(t) || qIsFinite(before[i])) continue;
                double &best = courses_[index_].bestSectors[i];
                const double prev = timer_.laps().isEmpty() ? qQNaN() : timer_.laps().last().sectors[i];
                marks_[i] = !qIsFinite(best) || t < best ? QStringLiteral("best") : qIsFinite(prev) && t < prev ? QStringLiteral("up") : QStringLiteral("down");
                if (!qIsFinite(best) || t < best) best = t;
            }
            emit lapChanged();
        } else if (ev == race::LapTimer::Event::Lap) {
            onLap();
        }
        hasGhost_ = timer_.running() && timer_.ghost(ms / 1000.0 - timer_.lapStart(), gx_, gy_);
    }
    emit live();
}

void RaceMode::onLap() {
    const Lap lap = timer_.laps().last();
    Course &c = courses_[index_];
    const bool firstShape = !c.splits[0].set && timer_.splitsSet();
    // 最後の区間の色と、区間ごとの最速(最初の周は、3 つともここで入る)
    for (int i = 0; i < kSectors; ++i) {
        const double t = lap.sectors[i];
        if (!qIsFinite(t)) continue;
        if (i == kSectors - 1 || firstShape) {
            const double prev = timer_.laps().size() > 1 ? timer_.laps()[timer_.laps().size() - 2].sectors[i] : qQNaN();
            const bool best = !qIsFinite(c.bestSectors[i]) || t < c.bestSectors[i];
            marks_[i] = best ? QStringLiteral("best") : qIsFinite(prev) && t < prev ? QStringLiteral("up") : QStringLiteral("down");
        }
        if (lap.valid && (!qIsFinite(c.bestSectors[i]) || t < c.bestSectors[i])) c.bestSectors[i] = t;
    }
    lastMarks_ = marks_;
    marks_ = {};
    c.splits = timer_.splits();
    c.best = timer_.best();
    log::info("RACE", QStringLiteral("lap %1: %2 s%3").arg(lap.number).arg(lap.time, 0, 'f', 3)
                          .arg(!lap.valid ? QStringLiteral(" (reference only)") : timer_.lastWasBest() ? QStringLiteral(" (best)") : QString()));
    for (QVariant &v : laps_) {
        if (!timer_.lastWasBest()) break;
        QVariantMap m = v.toMap();
        m[QStringLiteral("best")] = false;
        v = m;
    }
    QVariantList marks;
    for (const QString &m : lastMarks_) marks << m;
    laps_.prepend(QVariantMap{{QStringLiteral("number"), lap.number}, {QStringLiteral("time"), lap.time}, {QStringLiteral("sectors"), sectorTimes(lap.sectors)},
                              {QStringLiteral("marks"), marks}, {QStringLiteral("valid"), lap.valid}, {QStringLiteral("best"), timer_.lastWasBest()},
                              {QStringLiteral("top"), lap.topSpeed * 3.6}});
    if (!sessionMock_ && lap.valid) saveCourses();
    saveSession();                                      // 途中で電源が切れても残るよう、1 周ごとに書く
    emit lapChanged();
    if (timer_.lastWasBest() || firstShape) emit coursesChanged();
    emit lapFinished(lap.number, lap.time, timer_.lastWasBest(), lap.valid);
}

void RaceMode::onMotion() {
    if (active_ && timer_.running()) {
        top_ = std::max(top_, motion_->speedKmh());
        maxLat_ = std::max(maxLat_, std::abs(motion_->latG()));
        maxAccel_ = std::max(maxAccel_, motion_->longG());
        maxBrake_ = std::max(maxBrake_, -motion_->longG());
    }
    if (hasPos_ && motion_->nowMs() - lastFixMs_ > 5000) { hasPos_ = hasGhost_ = false; emit live(); }
    if (!rangeActive_) return;
    const double t = now(), v = motion_->speedAvailable() ? motion_->speedKmh() / 3.6 : qQNaN();
    bool changed = false;
    for (Range &r : ranges_) {
        const auto before = r.timer.state();
        if (r.timer.feed(t, v)) {
            const race::RangeResult &res = r.timer.result();
            QList<Record> &list = motion_->speedMock() ? r.mock : r.records;
            const bool best = std::none_of(list.begin(), list.end(), [&](const Record &o) { return o.time <= res.time; });
            list.prepend({res.time, res.distance, res.peakG, QDateTime::currentDateTime().toString(QStringLiteral("yyyy/MM/dd HH:mm"))});
            while (list.size() > kMaxRecords) {        // 最速の記録は残して、古いものから捨てる
                int drop = int(list.size()) - 1;
                const auto fastest = std::min_element(list.begin(), list.end(), [](const Record &a, const Record &b) { return a.time < b.time; });
                if (fastest - list.begin() == drop) --drop;
                list.removeAt(drop);
            }
            r.lastBest = best;
            if (best) (motion_->speedMock() ? r.mockBest : r.best) = r.timer.trace();
            if (r.timer.spec().id == focusId_) focusHoldMs_ = motion_->nowMs() + 4000;   // 計り終えた結果を、少しの間そのまま見せる
            if (!motion_->speedMock()) saveRanges();
            const RangeSpec &s = r.timer.spec();
            log::info("RACE", QStringLiteral("range %1-%2 %3: %4 s").arg(s.from).arg(s.to).arg(s.distance ? QStringLiteral("m") : QStringLiteral("km/h")).arg(res.time, 0, 'f', 2));
            emit rangeFinished(s.id, res.time, best);
            changed = true;
        }
        if (r.timer.state() != before) {
            changed = true;
            if (r.timer.state() == RangeTimer::State::Running) { r.compare = bestOf(r); r.lastBest = false; }
        }
    }
    const QString focus = focusId_;
    updateFocus();
    if (changed || focus != focusId_) emit rangesChanged();
    ++rangeTick_;
    emit rangeLive();
}

// ---------------------------------------------------------------- 加速計測
const QList<RaceMode::Record> &RaceMode::recordsOf(const Range &r) const { return motion_ && motion_->speedMock() ? r.mock : r.records; }

QVariantList RaceMode::ranges() const {
    QVariantList l;
    for (const Range &r : ranges_) {
        const RangeSpec &s = r.timer.spec();
        const QList<Record> &list = recordsOf(r);
        QVariantList records;
        double best = -1;
        for (const Record &o : list) {
            records << QVariantMap{{QStringLiteral("time"), o.time}, {QStringLiteral("distance"), o.distance}, {QStringLiteral("g"), o.g}, {QStringLiteral("date"), o.date}};
            if (best < 0 || o.time < best) best = o.time;
        }
        const auto st = r.timer.state();
        l << QVariantMap{{QStringLiteral("id"), s.id}, {QStringLiteral("distance"), s.distance}, {QStringLiteral("from"), s.from}, {QStringLiteral("to"), s.to},
                         {QStringLiteral("braking"), s.braking()},
                         {QStringLiteral("state"), !rangeActive_ ? QStringLiteral("idle") : st == RangeTimer::State::Running ? QStringLiteral("running")
                                                   : st == RangeTimer::State::Ready ? QStringLiteral("ready") : QStringLiteral("idle")},
                         {QStringLiteral("last"), list.isEmpty() ? -1.0 : list.first().time}, {QStringLiteral("best"), best},
                         {QStringLiteral("lastBest"), r.lastBest && !list.isEmpty()}, {QStringLiteral("records"), records}};
    }
    return l;
}
const RaceMode::Range *RaceMode::findRange(const QString &id) const {
    for (const Range &r : ranges_) if (r.timer.spec().id == id) return &r;
    return nullptr;
}
const race::RangeTrace &RaceMode::bestOf(const Range &r) const { return motion_ && motion_->speedMock() ? r.mockBest : r.best; }

// 大きく見せる条件: 選んだものを計っていればそれ。そうでなければ、計っているもの。どれも計っていなければ、選んだもの
void RaceMode::updateFocus() {
    const auto running = [this](const QString &id) { const Range *r = findRange(id); return r && r->timer.state() == RangeTimer::State::Running; };
    if (!findRange(selectedId_)) selectedId_ = ranges_.isEmpty() ? QString() : ranges_.first().timer.spec().id;
    if (running(selectedId_)) { focusId_ = selectedId_; return; }
    if (findRange(focusId_) && (running(focusId_) || (motion_ && motion_->nowMs() < focusHoldMs_))) return;
    focusId_ = selectedId_;
    for (const Range &r : ranges_)
        if (r.timer.state() == RangeTimer::State::Running) { focusId_ = r.timer.spec().id; break; }
}
void RaceMode::selectRange(const QString &id) {
    if (!findRange(id)) return;
    selectedId_ = focusId_ = id;
    focusHoldMs_ = motion_ ? motion_->nowMs() + 8000 : 0;   // ほかの条件を計っている間でも、押した条件をしばらく見せる
    openStore().setValue(QStringLiteral("race/range"), id);
    emit rangesChanged();
    ++rangeTick_;
    emit rangeLive();
}

QVariantMap RaceMode::rangeLiveData(const QString &id) const {
    const Range *r = findRange(id);
    if (!r) return {};
    const RangeSpec &s = r->timer.spec();
    const race::RangeTrace &tr = r->timer.trace();
    const bool running = r->timer.state() == RangeTimer::State::Running;
    const double from = s.distance ? 0.0 : s.from, kmh = motion_ && motion_->speedAvailable() ? motion_->speedKmh() : 0.0;
    double level = running ? (s.distance ? r->timer.distance() : kmh) : s.distance ? 0.0 : kmh;
    double delta = qQNaN();
    if (!tr.empty() && !r->compare.empty()) {
        const double at = running ? (s.distance ? tr.back().d : tr.back().v * 3.6) : s.to;
        const double best = race::rangeTimeAt(s, r->compare, at);
        // 計り終えた後は、画面に出ている 2 つの時間(1/100 秒、切り捨て)の差にそろえる
        const auto shown = [](double t) { return std::floor(std::round(t * 1000) / 10 + 1e-6) / 100; };
        delta = running || !qIsFinite(best) ? tr.back().t - best : shown(tr.back().t) - shown(best);
    }
    return {{QStringLiteral("running"), running}, {QStringLiteral("elapsed"), running ? std::max(0.0, now() - r->timer.startTime()) : tr.empty() ? -1.0 : tr.back().t},
            {QStringLiteral("progress"), std::clamp((level - from) / (s.to - from), 0.0, 1.0)}, {QStringLiteral("level"), level},
            {QStringLiteral("hasDelta"), qIsFinite(delta)}, {QStringLiteral("delta"), finiteOr(delta, 0)}};
}
QVariantList RaceMode::rangeTrace(const QString &id, bool best) const {
    QVariantList l;
    const Range *r = findRange(id);
    if (!r) return l;
    // 計っている間は、比べている相手(計り始めたときの最速)を出す。計り終えた後も、次に計り始めるまでは同じ
    const race::RangeTrace &tr = best ? (r->timer.trace().empty() ? bestOf(*r) : r->compare) : r->timer.trace();
    for (const race::RangePoint &p : tr) l << p.t << p.v * 3.6;
    return l;
}
QVariantList RaceMode::rangeSplits(const QString &id) const {
    QVariantList l;
    const Range *r = findRange(id);
    if (!r) return l;
    const RangeSpec &s = r->timer.spec();
    const race::RangeTrace &tr = r->timer.trace(), &cmp = tr.empty() ? bestOf(*r) : r->compare;
    for (const double x : race::rangeLevels(s))
        l << QVariantMap{{QStringLiteral("level"), x}, {QStringLiteral("time"), finiteOr(race::rangeTimeAt(s, tr, x), -1)},
                         {QStringLiteral("best"), finiteOr(race::rangeTimeAt(s, cmp, x), -1)}};
    return l;
}

void RaceMode::setRangeActive(bool on) {
    if (on == rangeActive_) return;
    rangeActive_ = on;
    for (Range &r : ranges_) r.timer.reset();
    updateFocus();
    emit rangesChanged();
}
void RaceMode::addRange(bool distance, double from, double to) {
    const RangeSpec s{newId(), distance, distance ? 0.0 : std::clamp(from, 0.0, 300.0), std::clamp(to, 0.0, distance ? 2000.0 : 300.0)};
    if (!s.ok() || ranges_.size() >= 24) return;
    Range r;
    r.timer = RangeTimer(s);
    ranges_ << r;
    saveRanges();
    selectRange(s.id);                                  // 足した条件を、大きく見せる
}
void RaceMode::editRange(const QString &id, bool distance, double from, double to) {
    const RangeSpec s{id, distance, distance ? 0.0 : std::clamp(from, 0.0, 300.0), std::clamp(to, 0.0, distance ? 2000.0 : 300.0)};
    if (!s.ok()) return;
    for (Range &r : ranges_) {
        const RangeSpec &o = r.timer.spec();
        if (o.id != id || (o.distance == distance && o.from == s.from && o.to == s.to)) continue;
        r = Range();                                   // 条件が変わったら、前の条件の記録は比べられないので消す
        r.timer = RangeTimer(s);
        saveRanges();
        emit rangesChanged();
        ++rangeTick_;
        emit rangeLive();
    }
}
void RaceMode::removeRange(const QString &id) {
    if (ranges_.removeIf([&](const Range &r) { return r.timer.spec().id == id; }) == 0) return;
    saveRanges();
    updateFocus();
    emit rangesChanged();
}
void RaceMode::clearRangeRecords(const QString &id) {
    for (Range &r : ranges_)
        if (r.timer.spec().id == id) {
            const bool mock = motion_ && motion_->speedMock();
            (mock ? r.mock : r.records).clear();
            (mock ? r.mockBest : r.best).clear();
            r.compare.clear();
            r.lastBest = false;
        }
    saveRanges();
    emit rangesChanged();
}
double RaceMode::rangeElapsed(const QString &id) const {
    for (const Range &r : ranges_)
        if (r.timer.spec().id == id && r.timer.state() == RangeTimer::State::Running) return std::max(0.0, now() - r.timer.startTime());
    return -1;
}

// ---------------------------------------------------------------- 試験用の走り
bool RaceMode::demoAvailable() const { return motion_ && motion_->speedMock() && !motion_->realPositionSeen(); }

void RaceMode::setDemo(const QString &kind) {
    const QString k = kind == QLatin1String("circuit") || kind == QLatin1String("accel") ? kind : QString();
    if (k == demo_ || (!k.isEmpty() && !demoAvailable())) return;
    if (active_) stop();
    const bool wasCircuit = demo_ == QLatin1String("circuit");
    demo_ = k;
    demoStage_ = 0;
    demoSince_ = motion_->nowMs();
    demoS_ = circuit_.length() - 70;                    // スタートラインの少し手前で止まった所から走り出す
    demoPace_ = 0.96;
    if (k == QLatin1String("circuit")) {
        const auto o = circuit_.at(0);
        Course c;
        c.id = QStringLiteral("demo");
        c.name = QStringLiteral("試験用コース");
        c.demo = true;
        c.lat = kDemoLat;
        c.lon = kDemoLon;
        c.line = {0, 0, std::sin(o.heading), std::cos(o.heading), true};
        beforeDemo_ = index_;
        courses_ << c;
        hasHead_ = false;
        loadCourse(int(courses_.size()) - 1);
    } else if (wasCircuit) {
        courses_.removeIf([](const Course &c) { return c.demo; });
        hasHead_ = false;
        lastFixMs_ = -100000;
        loadCourse(beforeDemo_);
    }
    log::info("RACE", QStringLiteral("test drive: %1").arg(k.isEmpty() ? QStringLiteral("off") : k));
    emit demoChanged();
    emit live();
}

double RaceMode::demoTarget() {
    if (demo_.isEmpty() || !motion_) return qQNaN();
    const qint64 t = motion_->nowMs();
    const double v = motion_->speedKmh() / 3.6;
    if (demoStage_ == 0) {                              // まず止まる
        if (v > 0.1) demoSince_ = t;
        if (t - demoSince_ < 2000) return 0;
        demoStage_ = 1;
        demoSince_ = t;
    }
    if (demo_ == QLatin1String("circuit")) return circuit_.targetSpeed(demoS_, v, demoPace_);
    // 全開で 145 km/h まで加速 → 止まる、を繰り返す
    if (v >= 145 / 3.6 || t - demoSince_ > 60000) { demoStage_ = 0; demoSince_ = t; return 0; }
    return 170 / 3.6;
}

bool RaceMode::demoPath(double meters, double &lat, double &lon, double &heading, double &curvature) {
    if (demo_ != QLatin1String("circuit")) return false;
    if (demoStage_ == 1) demoS_ += meters;
    if (demoS_ >= circuit_.length()) {                  // 周ごとに少し速さを変える
        demoS_ -= circuit_.length();
        demoPace_ = std::uniform_real_distribution<double>(0.93, 1.02)(rng_);
    }
    const auto o = circuit_.at(0), p = circuit_.at(demoS_);
    lat = kDemoLat + (p.y - o.y) / kMetersPerDegLat;
    lon = kDemoLon + (p.x - o.x) / (kMetersPerDegLat * std::cos(kDemoLat * kPi / 180.0));
    heading = std::fmod(p.heading * 180.0 / kPi + 360.0, 360.0);
    curvature = p.curvature;
    return true;
}

// ---------------------------------------------------------------- 保存
void RaceMode::loadFiles() {
    const QJsonArray list = readJson(folder() + QStringLiteral("/courses.json")).object().value(QStringLiteral("courses")).toArray();
    for (const QJsonValue &v : list) {
        const QJsonObject o = v.toObject();
        Course c;
        c.id = o.value(QStringLiteral("id")).toString();
        c.name = o.value(QStringLiteral("name")).toString();
        c.lat = o.value(QStringLiteral("lat")).toDouble();
        c.lon = o.value(QStringLiteral("lon")).toDouble();
        c.line = readLine(o.value(QStringLiteral("line")).toArray());
        if (c.id.isEmpty() || !c.line.set) continue;
        const QJsonArray splits = o.value(QStringLiteral("splits")).toArray();
        for (int i = 0; i < kSectors - 1; ++i) c.splits[i] = readLine(splits.at(i).toArray());
        c.bestSectors = readSectors(o.value(QStringLiteral("bestSectors")).toArray());
        const QJsonObject b = o.value(QStringLiteral("best")).toObject();
        const QJsonArray pts = b.value(QStringLiteral("points")).toArray();
        if (pts.size() >= 10 && pts.size() % 5 == 0) {
            c.best.time = b.value(QStringLiteral("time")).toDouble();
            c.best.topSpeed = b.value(QStringLiteral("top")).toDouble() / 3.6;
            c.best.sectors = readSectors(b.value(QStringLiteral("sectors")).toArray());
            for (int i = 0; i + 4 < pts.size(); i += 5)
                c.best.samples.push_back({pts[i].toDouble(), pts[i + 1].toDouble(), pts[i + 2].toDouble(), pts[i + 3].toDouble(), pts[i + 4].toDouble()});
        }
        courses_ << c;
    }
    const QString want = openStore().value(QStringLiteral("race/course")).toString();
    int index = courses_.isEmpty() ? -1 : 0;
    for (int i = 0; i < courses_.size(); ++i) if (courses_[i].id == want) index = i;
    loadCourse(index);

    const QJsonDocument rd = readJson(folder() + QStringLiteral("/ranges.json"));
    if (rd.isObject()) {
        for (const QJsonValue &v : rd.object().value(QStringLiteral("ranges")).toArray()) {
            const QJsonObject o = v.toObject();
            const RangeSpec s{o.value(QStringLiteral("id")).toString(), o.value(QStringLiteral("distance")).toBool(), o.value(QStringLiteral("from")).toDouble(),
                              o.value(QStringLiteral("to")).toDouble()};
            if (s.id.isEmpty() || !s.ok()) continue;
            Range r;
            r.timer = RangeTimer(s);
            const QJsonArray pts = o.value(QStringLiteral("trace")).toArray();
            for (int i = 0; i + 2 < pts.size(); i += 3) r.best.push_back({pts[i].toDouble(), pts[i + 1].toDouble(), pts[i + 2].toDouble()});
            for (const QJsonValue &x : o.value(QStringLiteral("records")).toArray()) {
                const QJsonObject e = x.toObject();
                r.records << Record{e.value(QStringLiteral("time")).toDouble(), e.value(QStringLiteral("distance")).toDouble(), e.value(QStringLiteral("g")).toDouble(),
                                    e.value(QStringLiteral("date")).toString()};
            }
            ranges_ << r;
        }
    } else {
        for (const auto &p : {std::pair{0, 60}, {0, 100}, {0, 120}, {100, 140}})
        {
            Range r;
            r.timer = RangeTimer(RangeSpec{newId(), false, double(p.first), double(p.second)});
            ranges_ << r;
        }
    }

    selectedId_ = openStore().value(QStringLiteral("race/range")).toString();
    if (!findRange(selectedId_) && ranges_.size() > 1) selectedId_ = ranges_[1].timer.spec().id;   // 初めは 0 → 100
    updateFocus();

    QDir dir(folder() + QStringLiteral("/sessions"));
    const QStringList files = dir.entryList({QStringLiteral("*.json")}, QDir::Files, QDir::Name | QDir::Reversed);
    for (const QString &f : files) {
        const QJsonObject o = readJson(dir.filePath(f)).object();
        if (!o.isEmpty()) sessions_ << o.toVariantMap();
        if (sessions_.size() >= kMaxSessions) break;
    }
}

void RaceMode::saveCourses() const {
    QJsonArray list;
    for (const Course &c : courses_) {
        if (c.demo) continue;
        QJsonObject o{{QStringLiteral("id"), c.id}, {QStringLiteral("name"), c.name}, {QStringLiteral("lat"), c.lat}, {QStringLiteral("lon"), c.lon},
                      {QStringLiteral("line"), writeLine(c.line)}, {QStringLiteral("splits"), QJsonArray{writeLine(c.splits[0]), writeLine(c.splits[1])}},
                      {QStringLiteral("bestSectors"), QJsonArray::fromVariantList(sectorTimes(c.bestSectors))}};
        if (!c.best.samples.empty()) {
            QJsonArray pts;
            for (const race::Sample &s : c.best.samples) pts << rounded(s.t, 0.001) << rounded(s.x, 0.01) << rounded(s.y, 0.01) << rounded(s.d, 0.01) << rounded(s.v, 0.01);
            o.insert(QStringLiteral("best"), QJsonObject{{QStringLiteral("time"), c.best.time}, {QStringLiteral("top"), c.best.topSpeed * 3.6},
                                                         {QStringLiteral("sectors"), QJsonArray::fromVariantList(sectorTimes(c.best.sectors))}, {QStringLiteral("points"), pts}});
        }
        list << o;
    }
    writeJson(folder() + QStringLiteral("/courses.json"), QJsonDocument(QJsonObject{{QStringLiteral("version"), 1}, {QStringLiteral("courses"), list}}));
}

void RaceMode::saveRanges() const {
    QJsonArray list;
    for (const Range &r : ranges_) {
        const RangeSpec &s = r.timer.spec();
        QJsonArray records;
        for (const Record &o : r.records)
            records << QJsonObject{{QStringLiteral("time"), o.time}, {QStringLiteral("distance"), o.distance}, {QStringLiteral("g"), o.g}, {QStringLiteral("date"), o.date}};
        QJsonArray trace;
        for (const race::RangePoint &p : r.best) trace << rounded(p.t, 0.001) << rounded(p.v, 0.001) << rounded(p.d, 0.01);
        list << QJsonObject{{QStringLiteral("id"), s.id}, {QStringLiteral("distance"), s.distance}, {QStringLiteral("from"), s.from}, {QStringLiteral("to"), s.to},
                            {QStringLiteral("records"), records}, {QStringLiteral("trace"), trace}};
    }
    writeJson(folder() + QStringLiteral("/ranges.json"), QJsonDocument(QJsonObject{{QStringLiteral("version"), 1}, {QStringLiteral("ranges"), list}}));
}

void RaceMode::saveSession() {
    if (laps_.isEmpty() || index_ < 0 || sessionId_.isEmpty()) return;
    double best = -1;
    for (const QVariant &v : std::as_const(laps_)) {
        const QVariantMap m = v.toMap();
        const double t = m.value(QStringLiteral("time")).toDouble();
        if (m.value(QStringLiteral("valid")).toBool() && (best < 0 || t < best)) best = t;
    }
    const QVariantMap s{{QStringLiteral("id"), sessionId_}, {QStringLiteral("date"), sessionDate_}, {QStringLiteral("course"), courseName()},
                        {QStringLiteral("demo"), sessionMock_}, {QStringLiteral("laps"), laps_}, {QStringLiteral("best"), best}, {QStringLiteral("top"), top_},
                        {QStringLiteral("maxLatG"), maxLat_}, {QStringLiteral("maxAccelG"), maxAccel_}, {QStringLiteral("maxBrakeG"), maxBrake_},
                        {QStringLiteral("video"), video_}};
    writeJson(folder() + QStringLiteral("/sessions/") + sessionId_ + QStringLiteral(".json"), QJsonDocument(QJsonObject::fromVariantMap(s)));
    if (!sessions_.isEmpty() && sessions_.first().toMap().value(QStringLiteral("id")) == sessionId_) sessions_.first() = s;
    else sessions_.prepend(s);
    emit sessionsChanged();
}

void RaceMode::removeSession(const QString &id) {
    for (qsizetype i = 0; i < sessions_.size(); ++i) {
        if (sessions_[i].toMap().value(QStringLiteral("id")).toString() != id) continue;
        if (active_ && id == sessionId_) return;        // 計っている最中のものは消さない
        QFile::remove(folder() + QStringLiteral("/sessions/") + id + QStringLiteral(".json"));
        sessions_.removeAt(i);
        emit sessionsChanged();
        return;
    }
}

} // namespace opencruise
