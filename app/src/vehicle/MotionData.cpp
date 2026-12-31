/**
 * @file MotionData.cpp
 * @brief 車の動き(舵角・ヨーレート・G・位置)の実装。
 */
#include "MotionData.h"

#include "core/Log.h"

#include <QSettings>
#include <QVariant>

#include <algorithm>
#include <cmath>

namespace opencruise {

namespace {
constexpr double kPi = 3.14159265358979323846;
constexpr double kDeg = kPi / 180.0;
constexpr double kG = 9.80665;
constexpr double kMetersPerDegLat = 111320.0;
constexpr double kMinEstimateKmh = 1.5;   ///< これより遅いと、ヨーレートから舵角を推定しない
constexpr double kHoldS = 5.0;            ///< 推定できなくなってから、最後の値を保つ時間
constexpr double kMaxWheelDeg = 720.0;

QSettings openStore() {
    return QSettings(QSettings::IniFormat, QSettings::UserScope, QStringLiteral("OpenCruise"), QStringLiteral("OpenCruise"));
}
double approach(double v, double target, double tau, double dt) { return v + (target - v) * (1.0 - std::exp(-dt / tau)); }
} // namespace

MotionData::MotionData(QObject *parent) : QObject(parent) {
    const QSettings store = openStore();
    steerSource_ = std::clamp(store.value(QStringLiteral("motion/steerSource"), 0).toInt(), 0, 2);
    steerCenter_ = std::clamp(store.value(QStringLiteral("motion/steerCenter"), 0.0).toDouble(), -360.0, 360.0);
    steerRatio_ = std::clamp(store.value(QStringLiteral("motion/steerRatio"), 17.0).toDouble(), 8.0, 30.0);
    steerInvert_ = store.value(QStringLiteral("motion/steerInvert"), false).toBool();
    yawInvert_ = store.value(QStringLiteral("motion/yawInvert"), false).toBool();
    wheelbase_ = std::clamp(store.value(QStringLiteral("motion/wheelbase"), 2.36).toDouble(), 1.5, 4.0);
    mockMotion_ = store.value(QStringLiteral("motion/mock"), false).toBool();
    clock_.start();
    timer_.setInterval(100);
    connect(&timer_, &QTimer::timeout, this, [this]() {
        const qint64 now = clock_.elapsed();
        const double dt = std::clamp((now - lastMs_) / 1000.0, 0.001, 0.5);
        lastMs_ = now;
        step(dt);
    });
    timer_.start();
}

QString MotionData::steerOrigin() const {
    switch (steerOrigin_) {
    case Origin::Sensor: return QStringLiteral("sensor");
    case Origin::Gyro: return QStringLiteral("gyro");
    case Origin::Mock: return QStringLiteral("mock");
    case Origin::None: break;
    }
    return QStringLiteral("none");
}

void MotionData::save(const QString &key, const QVariant &value) {
    openStore().setValue(key, value);
    emit settingsChanged();
}

void MotionData::setSteerSource(int v) {
    v = std::clamp(v, 0, 2);
    if (v == steerSource_) return;
    steerSource_ = v;
    save(QStringLiteral("motion/steerSource"), v);
}
void MotionData::setSteerCenter(double v) {
    v = std::clamp(v, -360.0, 360.0);
    if (v == steerCenter_) return;
    steerCenter_ = v;
    save(QStringLiteral("motion/steerCenter"), v);
}
void MotionData::setSteerRatio(double v) {
    v = std::clamp(v, 8.0, 30.0);
    if (v == steerRatio_) return;
    steerRatio_ = v;
    save(QStringLiteral("motion/steerRatio"), v);
}
void MotionData::setSteerInvert(bool v) {
    if (v == steerInvert_) return;
    steerInvert_ = v;
    save(QStringLiteral("motion/steerInvert"), v);
}
void MotionData::setYawInvert(bool v) {
    if (v == yawInvert_) return;
    yawInvert_ = v;
    save(QStringLiteral("motion/yawInvert"), v);
}
void MotionData::setWheelbase(double v) {
    v = std::clamp(v, 1.5, 4.0);
    if (v == wheelbase_) return;
    wheelbase_ = v;
    save(QStringLiteral("motion/wheelbase"), v);
}
void MotionData::setMockMotion(bool v) {
    if (v == mockMotion_) return;
    mockMotion_ = v;
    log::info("MOTION", QStringLiteral("dummy steering / yaw / position: %1").arg(v ? QStringLiteral("on") : QStringLiteral("off")));
    save(QStringLiteral("motion/mock"), v);
}

bool MotionData::centerSteering() {
    if (!fresh(steerAt_, 1500)) return false;
    setSteerCenter(rawSteer_);
    log::info("MOTION", QStringLiteral("steering center set to %1 deg").arg(rawSteer_, 0, 'f', 1));
    return true;
}

double MotionData::curvatureForWheel(double wheelDeg) const {
    const double road = std::clamp(wheelDeg / steerRatio_, -50.0, 50.0) * kDeg;
    return std::tan(road) / wheelbase_;
}
double MotionData::wheelForCurvature(double curvature) const {
    return std::atan(curvature * wheelbase_) / kDeg * steerRatio_;
}

void MotionData::setSteeringWheel(double degrees) {
    if (!std::isfinite(degrees)) return;
    rawSteer_ = degrees;
    steerAt_.start();
}
void MotionData::setYawRate(double degPerSec) {
    if (!std::isfinite(degPerSec)) return;
    rawYaw_ = degPerSec;
    yawAt_.start();
}
void MotionData::setPosition(double latitude, double longitude, double altitude, double headingDeg) {
    if (!std::isfinite(latitude) || !std::isfinite(longitude) || std::abs(latitude) > 90 || std::abs(longitude) > 180) return;
    gpsLat_ = latitude;
    gpsLon_ = longitude;
    gpsAlt_ = std::isfinite(altitude) ? altitude : 0.0;
    gpsHeading_ = std::isfinite(headingDeg) ? headingDeg : heading_;
    posAt_.start();
    emit positionFix(gpsLat_, gpsLon_, clock_.elapsed());
}

void MotionData::step(double dt) {
    double kmh = 0;
    bool speedMock = false;
    speedOk_ = speedReader_ && speedReader_(kmh, speedMock);
    speedKmh_ = speedOk_ ? kmh : 0.0;
    speedMock_ = speedOk_ && speedMock;
    const double ms = speedKmh_ / 3.6;
    const double signedMs = reverse_ ? -ms : ms;
    // ダミーは、車速もダミーのときだけ(本物の車速とダミーの動きを混ぜない)
    // 試験用のコースを走らせている間は、ハンドルと位置をコースに合わせる(mockMotion の設定に関係なく)
    MockPose pose;
    const bool path = mockPath_ && speedOk_ && speedMock && !posAt_.isValid() && mockPath_(ms * dt, pose);
    const bool mock = (mockMotion_ || path) && speedOk_ && speedMock;

    // ---- ダミーの運転(ハンドルの角度) ----
    mockT_ += dt;
    if (mock) {
        double target;
        if (path) {
            target = mockWheel_ = wheelForCurvature(pose.curvature);
        } else if (reverse_) {
            target = 420.0 * std::sin(mockT_ * 2 * kPi / 14.0);
        } else {
            // 横 G が 0.25 G くらいまでになる曲率で、ゆっくり左右へ
            const double limit = std::min(0.08, 0.25 * kG / std::max(4.0, ms * ms));
            const double wave = 0.6 * std::sin(mockT_ * 2 * kPi / 23.0) + 0.4 * std::sin(mockT_ * 2 * kPi / 9.7 + 1.0);
            target = wheelForCurvature(limit * wave);
        }
        mockWheel_ = approach(mockWheel_, target, 0.6, dt);
    }

    // ---- ヨーレート ----
    const bool gyro = fresh(yawAt_, 1500);
    if (gyro) {
        const double y = yawInvert_ ? -rawYaw_ : rawYaw_;
        // 止まって 1 秒たったら、ゼロ点を合わせる
        stoppedS_ = speedOk_ && speedKmh_ < 0.3 ? stoppedS_ + dt : 0.0;
        if (stoppedS_ > 1.0 && std::abs(y) < 5.0) yawBias_ = approach(yawBias_, y, 2.0, dt);
        yawRate_ = y - yawBias_;
    } else if (mock) {
        yawRate_ = signedMs * curvatureForWheel(mockWheel_) / kDeg;
    } else {
        yawRate_ = 0.0;
    }
    yawOk_ = gyro || mock;

    // ---- ジャイロからの推定 ----
    if (gyro && speedOk_ && speedKmh_ >= kMinEstimateKmh) {
        const double k = std::clamp(yawRate_ * kDeg / signedMs, -0.35, 0.35);
        gyroCurv_ = gyroHoldS_ > kHoldS ? k : approach(gyroCurv_, k, 0.3, dt);
        gyroHoldS_ = 0.0;
    } else {
        gyroHoldS_ += dt;
    }

    // ---- 舵角 ----
    const bool sensorOk = steerSource_ != 2 && fresh(steerAt_, 1500);
    const bool gyroOk = steerSource_ != 1 && gyroHoldS_ <= kHoldS;
    if (sensorOk) {
        steerOrigin_ = Origin::Sensor;
        const double d = rawSteer_ - steerCenter_;
        wheelDeg_ = std::clamp(steerInvert_ ? -d : d, -kMaxWheelDeg, kMaxWheelDeg);
        curvature_ = curvatureForWheel(wheelDeg_);
    } else if (gyroOk) {
        steerOrigin_ = Origin::Gyro;
        curvature_ = gyroCurv_;
        wheelDeg_ = wheelForCurvature(curvature_);
    } else if (mock) {
        steerOrigin_ = Origin::Mock;
        wheelDeg_ = mockWheel_;
        curvature_ = curvatureForWheel(wheelDeg_);
    } else {
        steerOrigin_ = Origin::None;
        wheelDeg_ = curvature_ = 0.0;
    }

    // ---- G ----
    if (speedOk_ && prevSpeedOk_) longG_ = approach(longG_, (ms - prevSpeedMs_) / dt / kG, 0.35, dt);
    else longG_ = 0.0;
    prevSpeedMs_ = ms;
    prevSpeedOk_ = speedOk_;
    latG_ = yawOk_ ? approach(latG_, yawRate_ * kDeg * signedMs / kG, 0.25, dt)
          : steerAvailable() ? approach(latG_, curvature_ * ms * ms / kG, 0.25, dt) : 0.0;

    // ---- 位置 ----
    if (fresh(posAt_, 5000)) {
        posOk_ = true;
        posMock_ = false;
        lat_ = gpsLat_;
        lon_ = gpsLon_;
        alt_ = gpsAlt_;
        heading_ = gpsHeading_;
    } else if (path) {
        posOk_ = posMock_ = true;
        lat_ = pose.lat;
        lon_ = pose.lon;
        alt_ = 5.0;
        heading_ = pose.heading;
        emit positionFix(lat_, lon_, clock_.elapsed());
    } else if (mock && !posAt_.isValid()) {   // 本物の位置が 1 度でも来たら、途切れてもダミーへは戻さない
        mockHeading_ = std::fmod(mockHeading_ + yawRate_ * dt + 360.0, 360.0);
        mockLat_ += signedMs * dt * std::cos(mockHeading_ * kDeg) / kMetersPerDegLat;
        mockLon_ += signedMs * dt * std::sin(mockHeading_ * kDeg) / (kMetersPerDegLat * std::cos(mockLat_ * kDeg));
        posOk_ = posMock_ = true;
        lat_ = mockLat_;
        lon_ = mockLon_;
        alt_ = 5.0;
        heading_ = mockHeading_;
        emit positionFix(lat_, lon_, clock_.elapsed());
    } else {
        posOk_ = posMock_ = false;
    }
    emit changed();
}

} // namespace opencruise
