/**
 * @file MotionData.h
 * @brief 車の動き(舵角・ヨーレート・G・位置)をまとめる所。バックカメラのアシスト線と、カメラ画面の録画(G・軌跡・GPX)が使う。
 *
 * QML へは context property `motion` として公開する。向きの決まり: 右へ曲がる向きを正(舵角・ヨーレート・曲率・横 G)。
 *
 * 入力の受け口(値が来るたびに呼ぶ。通信は未実装なので、今はどこからも呼ばれない):
 *  - setSteeringWheel() : 車から取れた舵角(ハンドルの角度)
 *  - setYawRate()       : 外付けのジャイロ(センサーノード)のヨーレート
 *  - setPosition()      : 測位(センサーノードの GPS)
 * 値が途切れたら(舵角・ヨーレートは 1.5 秒、位置は 5 秒)「データなし」にする。
 *
 * 舵角の出どころ(steerSource): 0 = 自動(車の舵角 → ジャイロからの推定 → ダミー)/ 1 = 車の舵角だけ / 2 = ジャイロからの推定だけ
 *  - ジャイロからの推定: 曲率 κ = ヨーレート ÷ 車速、前輪の角度 = atan(κ × ホイールベース)。車速が 1.5 km/h より遅いと
 *    計算できないので、最後の値を 5 秒だけ保つ(止まったままハンドルを切っても分からない)
 *  - ジャイロのゼロ点は、止まっている間の平均で自動で合わせる
 * ダミー(mockMotion。既定はオフ): 舵角・ヨーレート・位置を作る。バック中は大きく左右に、走行中は速度に合わせて小さく切る。
 *   本物の値が来たら、その項目はダミーを使わない。ダミーの車のデータ(can.mockGauges)がオフなら出さない。
 * G は、前後が車速の変化、左右がヨーレート × 車速(加速度センサーは使わない)。
 * 設定は QSettings の motion/ に保存する。ログは [MOTION] に英語で出す。
 */
#pragma once

#include <QElapsedTimer>
#include <QObject>
#include <QTimer>

#include <functional>

namespace opencruise {

class MotionData : public QObject {
    Q_OBJECT
    /** 舵角が分かっているか(推定・ダミーも含む) */
    Q_PROPERTY(bool steerAvailable READ steerAvailable NOTIFY changed)
    /** ハンドルの角度 [度](補正後。右が正) */
    Q_PROPERTY(double steeringWheelDeg READ steeringWheelDeg NOTIFY changed)
    /** 曲率 [1/m](右が正。0 = まっすぐ) */
    Q_PROPERTY(double curvature READ curvature NOTIFY changed)
    /** 今の舵角の出どころ "none" / "sensor" / "gyro" / "mock" */
    Q_PROPERTY(QString steerOrigin READ steerOrigin NOTIFY changed)
    /** 車から来た補正前の舵角 [度](「今の位置を中央にする」と表示用) */
    Q_PROPERTY(double rawSteeringDeg READ rawSteeringDeg NOTIFY changed)
    Q_PROPERTY(bool yawAvailable READ yawAvailable NOTIFY changed)
    /** ヨーレート [度/s] */
    Q_PROPERTY(double yawRate READ yawRate NOTIFY changed)
    /** G(前後: 加速が正 / 左右: 右カーブが正) */
    Q_PROPERTY(double longG READ longG NOTIFY changed)
    Q_PROPERTY(double latG READ latG NOTIFY changed)
    Q_PROPERTY(bool speedAvailable READ speedAvailable NOTIFY changed)
    Q_PROPERTY(double speedKmh READ speedKmh NOTIFY changed)
    Q_PROPERTY(bool speedMock READ speedMock NOTIFY changed)
    Q_PROPERTY(bool positionAvailable READ positionAvailable NOTIFY changed)
    Q_PROPERTY(bool positionMock READ positionMock NOTIFY changed)
    Q_PROPERTY(double latitude READ latitude NOTIFY changed)
    Q_PROPERTY(double longitude READ longitude NOTIFY changed)
    Q_PROPERTY(double altitude READ altitude NOTIFY changed)
    /** 進む向き [度](北 = 0、東 = 90) */
    Q_PROPERTY(double heading READ heading NOTIFY changed)

    // ---- 設定 ----
    Q_PROPERTY(int steerSource READ steerSource WRITE setSteerSource NOTIFY settingsChanged)
    /** ハンドルの中央のずれ [度] */
    Q_PROPERTY(double steerCenter READ steerCenter WRITE setSteerCenter NOTIFY settingsChanged)
    /** ステアリングのギア比(ハンドルの角度 ÷ 前輪の角度) */
    Q_PROPERTY(double steerRatio READ steerRatio WRITE setSteerRatio NOTIFY settingsChanged)
    /** 舵角の左右を入れ替える */
    Q_PROPERTY(bool steerInvert READ steerInvert WRITE setSteerInvert NOTIFY settingsChanged)
    /** ジャイロの左右を入れ替える */
    Q_PROPERTY(bool yawInvert READ yawInvert WRITE setYawInvert NOTIFY settingsChanged)
    /** ホイールベース [m] */
    Q_PROPERTY(double wheelbase READ wheelbase WRITE setWheelbase NOTIFY settingsChanged)
    Q_PROPERTY(bool mockMotion READ mockMotion WRITE setMockMotion NOTIFY settingsChanged)

public:
    explicit MotionData(QObject *parent = nullptr);

    /** @brief 車速の取り方を渡す(戻り値 false なら車速が無い)。mock は、ダミーの車のデータを使っているか。 */
    void setSpeedReader(std::function<bool(double &kmh, bool &mock)> reader) { speedReader_ = std::move(reader); }

    bool steerAvailable() const { return steerOrigin_ != Origin::None; }
    double steeringWheelDeg() const { return wheelDeg_; }
    double curvature() const { return curvature_; }
    QString steerOrigin() const;
    double rawSteeringDeg() const { return rawSteer_; }
    bool yawAvailable() const { return yawOk_; }
    double yawRate() const { return yawRate_; }
    double longG() const { return longG_; }
    double latG() const { return latG_; }
    bool speedAvailable() const { return speedOk_; }
    double speedKmh() const { return speedKmh_; }
    bool speedMock() const { return speedMock_; }
    bool positionAvailable() const { return posOk_; }
    bool positionMock() const { return posMock_; }
    double latitude() const { return lat_; }
    double longitude() const { return lon_; }
    double altitude() const { return alt_; }
    double heading() const { return heading_; }

    int steerSource() const { return steerSource_; }
    void setSteerSource(int v);
    double steerCenter() const { return steerCenter_; }
    void setSteerCenter(double v);
    double steerRatio() const { return steerRatio_; }
    void setSteerRatio(double v);
    bool steerInvert() const { return steerInvert_; }
    void setSteerInvert(bool v);
    bool yawInvert() const { return yawInvert_; }
    void setYawInvert(bool v);
    double wheelbase() const { return wheelbase_; }
    void setWheelbase(double v);
    bool mockMotion() const { return mockMotion_; }
    void setMockMotion(bool v);

    /** @brief 車から来た今の舵角を、まっすぐの位置として覚える(舵角が来ているときだけ)。 */
    Q_INVOKABLE bool centerSteering();

    /** @brief 試験用のコース(レースモード)の上の位置。lat / lon は度、heading は度(北 = 0)、curvature は 1/m(右が正)。 */
    struct MockPose { double lat = 0, lon = 0, heading = 0, curvature = 0; };
    /**
     * @brief 試験用のコースをダミーの車に走らせる口(レースモードが渡す)。step のたびに、進んだ距離 [m] を渡して位置を受け取る。
     * false が返る間と、車速がダミーでない・本物の位置が来ているときは使わない。
     */
    void setMockPath(std::function<bool(double meters, MockPose &)> path) { mockPath_ = std::move(path); }
    /** @brief 本物の位置が 1 度でも来たか(来たら、位置のダミーは使わない)。 */
    bool realPositionSeen() const { return posAt_.isValid(); }
    /** @brief positionFix の時刻と同じ時計の今 [ms]。 */
    qint64 nowMs() const { return clock_.elapsed(); }

    /** @brief ハンドルの角度から曲率 [1/m] を求める(自転車モデル)。 */
    Q_INVOKABLE double curvatureForWheel(double wheelDeg) const;
    double wheelForCurvature(double curvature) const;
    /** @brief dt 秒だけ進める(タイマーから呼ぶ。試験でも直接呼べる)。 */
    void step(double dt);

public slots:
    void setSteeringWheel(double degrees);
    void setYawRate(double degPerSec);
    void setPosition(double latitude, double longitude, double altitude, double headingDeg);
    /** @brief バック中か(進む向き・推定の符号・ダミーの切り方に使う)。 */
    void setReverse(bool on) { reverse_ = on; }

signals:
    void changed();
    /** @brief 新しい位置が来た(ms は受け取った時刻。nowMs() の時計)。ラップの計測は、間をあけず来た時刻で計るためこちらを使う。 */
    void positionFix(double latitude, double longitude, qint64 ms);
    void settingsChanged();

private:
    enum class Origin { None, Sensor, Gyro, Mock };
    void save(const QString &key, const QVariant &value);
    bool fresh(const QElapsedTimer &t, qint64 ms) const { return t.isValid() && t.elapsed() < ms; }

    std::function<bool(double &, bool &)> speedReader_;
    std::function<bool(double, MockPose &)> mockPath_;
    QTimer timer_;
    QElapsedTimer clock_;
    qint64 lastMs_ = 0;

    // 受け取った値
    double rawSteer_ = 0, rawYaw_ = 0, gpsLat_ = 0, gpsLon_ = 0, gpsAlt_ = 0, gpsHeading_ = 0;
    QElapsedTimer steerAt_, yawAt_, posAt_;
    double yawBias_ = 0;
    double stoppedS_ = 0;
    // 推定
    double gyroCurv_ = 0;
    double gyroHoldS_ = 1e9;     // 推定できなくなってからの時間 [s]
    // 出す値
    Origin steerOrigin_ = Origin::None;
    double wheelDeg_ = 0, curvature_ = 0, yawRate_ = 0, longG_ = 0, latG_ = 0, speedKmh_ = 0;
    double lat_ = 0, lon_ = 0, alt_ = 0, heading_ = 0;
    bool yawOk_ = false, speedOk_ = false, speedMock_ = false, posOk_ = false, posMock_ = false, reverse_ = false;
    double prevSpeedMs_ = 0;
    bool prevSpeedOk_ = false;
    // ダミー
    double mockT_ = 0, mockWheel_ = 0;
    double mockLat_ = 35.681236, mockLon_ = 139.767125, mockHeading_ = 60;   // 東京駅の近くから走り出す

    int steerSource_ = 0;
    double steerCenter_ = 0;
    double steerRatio_ = 17.0;
    bool steerInvert_ = false;
    bool yawInvert_ = false;
    double wheelbase_ = 2.36;    // スズキ Kei
    bool mockMotion_ = false;
};

} // namespace opencruise
