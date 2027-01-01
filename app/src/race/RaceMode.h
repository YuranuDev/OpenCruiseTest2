/**
 * @file RaceMode.h
 * @brief レースモード(試験的な機能): サーキットなどでのラップ・区間・ベストとの差・ゴースト、加速計測、走行の記録。
 *
 * QML へは context property `race` として公開する。画面は RaceScreen.qml、設定は 設定 > カメラ・レース > レースモード。
 * 計算は RaceTiming(LapTimer / RangeTimer)。ここは、車の動き(MotionData)を流し込み、コースと記録を保存する。
 *
 * コース: スタート地点(緯度・経度と進む向き)ごとに 1 つ。区間の境目とベストの周は、走ると自動で入る。
 * 記録: ~/.local/share/OpenCruise/race/ に JSON で残す(courses.json / ranges.json / sessions/<日時>.json)。
 *   ダミーの位置・車速で計ったものは、本物の記録と混ざらないよう、ベストとしては保存しない(走行の記録には demo の印を付けて残す)。
 * 加速計測: 条件(0 → 100 km/h、100 → 0 km/h、0 → 400 m など)をいくつでも作れて、同時に計る。画面を開いている間だけ動く(rangeActive)。
 * 試験用の走り(demo): GPS が無くても確かめられるよう、ダミーの車を走らせる。"circuit" = 仮想コースを周回 / "accel" = 停止と全開加速の繰り返し。
 *   車速がダミーのときだけ使える(demoAvailable)。
 * ログは [RACE] に英語で出す。
 */
#pragma once

#include "RaceTiming.h"

#include <QHash>
#include <QObject>
#include <QPointer>
#include <QVariantList>

#include <random>

namespace opencruise {

class MotionData;
class VehicleDataManager;

class RaceMode : public QObject {
    Q_OBJECT
    // ---- 設定(保存される) ----
    Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY settingsChanged)
    /** 計測に合わせて自動で録画するか */
    Q_PROPERTY(bool autoRecord READ autoRecord WRITE setAutoRecord NOTIFY settingsChanged)
    /** シフトライトが点き始める / 全部点く(点滅する)回転数 [rpm] */
    Q_PROPERTY(int shiftFrom READ shiftFrom WRITE setShiftFrom NOTIFY settingsChanged)
    Q_PROPERTY(int shiftTo READ shiftTo WRITE setShiftTo NOTIFY settingsChanged)

    // ---- コース ----
    /** [{ id, name, demo, length [m](0 = まだ), best [秒](-1 = 無し) }] */
    Q_PROPERTY(QVariantList courses READ courses NOTIFY coursesChanged)
    Q_PROPERTY(int courseIndex READ courseIndex NOTIFY coursesChanged)
    Q_PROPERTY(QString courseName READ courseName NOTIFY coursesChanged)
    /** コースの形 [x, y, x, y, …](m。東・北。まだ無ければ空)と、区間の境目 [x, y, …] */
    Q_PROPERTY(QVariantList outline READ outline NOTIFY coursesChanged)
    Q_PROPERTY(QVariantList splitPoints READ splitPoints NOTIFY coursesChanged)

    // ---- 計測 ----
    /** "idle" = 計っていない / "waiting" = スタートラインを通るのを待っている / "running" = 計測中 */
    Q_PROPERTY(QString state READ state NOTIFY stateChanged)
    Q_PROPERTY(int lapNumber READ lapNumber NOTIFY lapChanged)
    /** 今の区間(0〜2)と、今の周の区間 [{ time [秒](-1 = まだ), mark }]。mark: "best" 自己ベスト / "up" 前の周より速い / "down" 遅い / "" */
    Q_PROPERTY(int sector READ sector NOTIFY lapChanged)
    Q_PROPERTY(QVariantList sectors READ sectors NOTIFY lapChanged)
    /** 走りきった周(新しい順)[{ number, time, sectors, valid, best, top [km/h] }] */
    Q_PROPERTY(QVariantList laps READ laps NOTIFY lapChanged)
    Q_PROPERTY(double bestTime READ bestTime NOTIFY lapChanged)
    /** 区間ごとの最速を足したもの [秒](-1 = まだ) */
    Q_PROPERTY(double idealTime READ idealTime NOTIFY lapChanged)
    /** ベストとの差 [秒]。hasDelta が false なら分からない */
    Q_PROPERTY(bool hasDelta READ hasDelta NOTIFY live)
    Q_PROPERTY(double delta READ delta NOTIFY live)
    /** 今いる所(コースの座標 [m])と、ゴースト */
    Q_PROPERTY(bool hasPosition READ hasPosition NOTIFY live)
    Q_PROPERTY(double posX READ posX NOTIFY live)
    Q_PROPERTY(double posY READ posY NOTIFY live)
    Q_PROPERTY(bool hasGhost READ hasGhost NOTIFY live)
    Q_PROPERTY(double ghostX READ ghostX NOTIFY live)
    Q_PROPERTY(double ghostY READ ghostY NOTIFY live)

    // ---- 加速計測 ----
    /** 条件の一覧 [{ id, distance, from, to, braking, state "idle"/"ready"/"running", last, best, lastBest, count, records: [{ time, distance, g, date }] }] */
    Q_PROPERTY(QVariantList ranges READ ranges NOTIFY rangesChanged)
    Q_PROPERTY(bool rangeActive READ rangeActive WRITE setRangeActive NOTIFY rangesChanged)

    /** 今、大きく見せる条件の id(計っているものを優先。計っていなければ、選んだもの) */
    Q_PROPERTY(QString focusId READ focusId NOTIFY rangesChanged)
    /** 計測の途中の値(focusId の条件)が変わるたびに増える。グラフ・通過タイムなどが読み直す目印 */
    Q_PROPERTY(int rangeTick READ rangeTick NOTIFY rangeLive)

    // ---- 試験用の走り ----
    Q_PROPERTY(bool demoAvailable READ demoAvailable NOTIFY live)
    /** "" / "circuit" / "accel" */
    Q_PROPERTY(QString demo READ demo WRITE setDemo NOTIFY demoChanged)

    // ---- 画面(RaceScreen)が覚えておくこと。画面を閉じても残す ----
    /** 録画をレースモードが始めたか(計測を終えるときに止める)と、その前のカメラ画面のシーンの番号(-1 = 変えていない) */
    Q_PROPERTY(bool ownsRecording MEMBER ownsRecording_ NOTIFY stateChanged)
    Q_PROPERTY(int sceneBefore MEMBER sceneBefore_ NOTIFY stateChanged)

    /** 走行の記録(新しい順)[{ id, date, course, demo, laps, best, top, maxLatG, maxAccelG, maxBrakeG, video }] */
    Q_PROPERTY(QVariantList sessions READ sessions NOTIFY sessionsChanged)

public:
    RaceMode(MotionData *motion, VehicleDataManager *vehicle, QObject *parent = nullptr);

    bool enabled() const { return enabled_; }
    void setEnabled(bool on);
    bool autoRecord() const { return autoRecord_; }
    void setAutoRecord(bool on);
    int shiftFrom() const { return shiftFrom_; }
    void setShiftFrom(int rpm);
    int shiftTo() const { return shiftTo_; }
    void setShiftTo(int rpm);

    QVariantList courses() const;
    int courseIndex() const { return index_; }
    QString courseName() const { return index_ >= 0 ? courses_[index_].name : QString(); }
    QVariantList outline() const;
    QVariantList splitPoints() const;

    QString state() const;
    int lapNumber() const { return timer_.running() ? timer_.number() : 0; }
    int sector() const { return timer_.sector(); }
    QVariantList sectors() const;
    QVariantList laps() const { return laps_; }
    double bestTime() const;
    double idealTime() const;
    bool hasDelta() const { return active_ && timer_.running() && qIsFinite(timer_.delta()); }
    double delta() const { return hasDelta() ? timer_.delta() : 0.0; }
    bool hasPosition() const { return hasPos_; }
    double posX() const { return px_; }
    double posY() const { return py_; }
    bool hasGhost() const { return hasGhost_; }
    double ghostX() const { return gx_; }
    double ghostY() const { return gy_; }

    QVariantList ranges() const;
    bool rangeActive() const { return rangeActive_; }
    void setRangeActive(bool on);
    QString focusId() const { return focusId_; }
    int rangeTick() const { return rangeTick_; }

    bool demoAvailable() const;
    QString demo() const { return demo_; }
    void setDemo(const QString &kind);
    QVariantList sessions() const { return sessions_; }

    /** @brief 今の周の経過 [秒](計っていなければ 0)。画面が細かく読む。 */
    Q_INVOKABLE double elapsed() const;
    /** @brief 今の周で通った所 [x, y, …](コースの形がまだ無い間の地図用)。 */
    Q_INVOKABLE QVariantList trail() const;
    /** @brief 今いる所と進む向きをスタートラインにして、新しいコースを作る(位置が無ければ false)。 */
    Q_INVOKABLE bool createCourseHere();
    Q_INVOKABLE void selectCourse(int index);
    Q_INVOKABLE void renameCourse(int index, const QString &name);
    Q_INVOKABLE void removeCourse(int index);
    /** @brief コースのベストと区間の境目を消す(次に走りきった周から決め直す)。 */
    Q_INVOKABLE void clearBest(int index);
    /** @brief 計測を始める(スタートラインを通るのを待つ)。コースが無ければ false。 */
    Q_INVOKABLE bool start();
    /** @brief 計測を終えて、記録を残す。 */
    Q_INVOKABLE void stop();
    /** @brief この計測の動画(録画を始めたときに main が知らせる)。 */
    void setVideoFile(const QString &path);

    Q_INVOKABLE void addRange(bool distance, double from, double to);
    Q_INVOKABLE void editRange(const QString &id, bool distance, double from, double to);
    Q_INVOKABLE void removeRange(const QString &id);
    Q_INVOKABLE void clearRangeRecords(const QString &id);
    /** @brief 計測中の条件の経過 [秒](計測中でなければ -1)。 */
    Q_INVOKABLE double rangeElapsed(const QString &id) const;

    /** @brief 大きく見せる条件を選ぶ(保存される)。 */
    Q_INVOKABLE void selectRange(const QString &id);
    /**
     * @brief 条件の途中の値 { running, elapsed [秒], progress 0..1, hasDelta, delta [秒](最速の記録との差。負 = 速い) }。
     * 計り終えた後は、最後の計測の結果。
     */
    Q_INVOKABLE QVariantMap rangeLiveData(const QString &id) const;
    /** @brief 速さの移り変わり [t, km/h, t, km/h, …]。best なら最速の記録、そうでなければ今(計っていなければ最後)の計測。 */
    Q_INVOKABLE QVariantList rangeTrace(const QString &id, bool best) const;
    /** @brief 通過タイム [{ level, time, best }](level は km/h か m。無ければ -1)。 */
    Q_INVOKABLE QVariantList rangeSplits(const QString &id) const;

    Q_INVOKABLE void removeSession(const QString &id);

signals:
    void settingsChanged();
    void coursesChanged();
    void stateChanged();
    void lapChanged();
    /** @brief 位置・差など、測位のたびに変わる値。 */
    void live();
    void rangesChanged();
    void rangeLive();
    void demoChanged();
    void sessionsChanged();
    /** @brief 1 周走りきった。 */
    void lapFinished(int number, double time, bool best, bool valid);
    /** @brief 加速計測の 1 つを計り終えた。 */
    void rangeFinished(const QString &id, double time, bool best);

private:
    struct Course {
        QString id, name;
        double lat = 0, lon = 0;
        race::Line line;
        std::array<race::Line, race::kSectors - 1> splits;
        race::Lap best;
        std::array<double, race::kSectors> bestSectors{qQNaN(), qQNaN(), qQNaN()};
        bool demo = false;
    };
    struct Record { double time = 0, distance = 0, g = 0; QString date; };
    struct Range {
        race::RangeTimer timer;
        QList<Record> records, mock;
        bool lastBest = false;
        race::RangeTrace best, mockBest;               // 最速の記録の、速さの移り変わり
        race::RangeTrace compare;                      // 今・最後の計測と比べる相手(計り始めたときの最速)
    };
    const Range *findRange(const QString &id) const;
    const race::RangeTrace &bestOf(const Range &r) const;
    void updateFocus();

    void onFix(double lat, double lon, qint64 ms);
    void onMotion();
    void onLap();
    void loadCourse(int index);
    void toXy(double lat, double lon, double &x, double &y) const;
    double now() const;
    void loadFiles();
    void saveCourses() const;
    void saveRanges() const;
    void saveSession();
    const QList<Record> &recordsOf(const Range &r) const;
    double demoTarget();
    bool demoPath(double meters, double &lat, double &lon, double &heading, double &curvature);
    static QString folder();

    QPointer<MotionData> motion_;
    QPointer<VehicleDataManager> vehicle_;
    bool enabled_ = false, autoRecord_ = true;
    int shiftFrom_ = 4500, shiftTo_ = 6300;

    QList<Course> courses_;
    int index_ = -1, beforeDemo_ = -1;

    race::LapTimer timer_;
    bool active_ = false;                              // 計測中(待っている間も)
    QVariantList laps_;
    std::array<QString, race::kSectors> marks_, lastMarks_;
    bool sessionMock_ = false;
    QString sessionId_, sessionDate_, video_;
    double top_ = 0, maxLat_ = 0, maxAccel_ = 0, maxBrake_ = 0;

    bool hasPos_ = false, hasGhost_ = false;
    double px_ = 0, py_ = 0, gx_ = 0, gy_ = 0;
    double lastLat_ = 0, lastLon_ = 0, headLat_ = 0, headLon_ = 0, dirX_ = 0, dirY_ = 0;   // 進む向き(3 m 以上動いた 2 点から)
    bool hasHead_ = false, hasDir_ = false;
    qint64 lastFixMs_ = -100000;

    QList<Range> ranges_;
    bool rangeActive_ = false;
    QString selectedId_, focusId_;
    qint64 focusHoldMs_ = 0;                           // この時刻まで、大きく見せる条件を変えない
    int rangeTick_ = 0;
    QVariantList sessions_;
    bool ownsRecording_ = false;
    int sceneBefore_ = -1;

    QString demo_;
    race::DemoCircuit circuit_;
    double demoS_ = 0, demoPace_ = 1;
    int demoStage_ = 0;
    qint64 demoSince_ = 0;
    std::mt19937 rng_;
};

} // namespace opencruise
