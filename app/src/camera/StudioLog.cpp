/**
 * @file StudioLog.cpp
 * @brief 録画と一緒に残す記録(GPX・CSV)とラップの判定の実装。
 */
#include "StudioLog.h"

#include "core/Log.h"
#include "vehicle/MotionData.h"

#include <QDateTime>
#include <QDir>
#include <QFileInfo>

#include <cmath>

namespace opencruise {

namespace {
struct Column { const char *id; const char *title; int decimals; };
// CSV の列(QML の CameraStudioFeeder が渡す車の値)
constexpr Column kColumns[] = {
    {"speed", "車速(km/h)", 1}, {"rpm", "回転数(rpm)", 0}, {"gear", "ギア", 0}, {"throttle", "アクセル(%)", 0}, {"brake", "ブレーキ(%)", 0},
    {"boost", "ターボ圧(bar)", 2}, {"coolant", "水温(℃)", 0}, {"oilTemp", "油温(℃)", 0}, {"oilPressure", "油圧(bar)", 1},
    {"voltage", "電圧(V)", 1}, {"fuel", "燃料(%)", 0},
};
constexpr const char *kMotionIds[] = {"longG", "latG", "steer", "lat", "lon", "heading"};
constexpr const char *kMotionTitles[] = {"前後G", "左右G", "舵角(度)", "緯度", "経度", "向き(度)"};

QString baseOf(const QString &file) {
    const QFileInfo info(file);
    return QDir(info.absolutePath()).filePath(info.completeBaseName());
}
QString num(double v, int decimals) { return std::isfinite(v) ? QString::number(v, 'f', decimals) : QString(); }
constexpr char kGpxEnd[] = "</trkseg></trk></gpx>\n";
} // namespace

void StudioLog::open(const QString &videoFile) {
    close();
    base_ = baseOf(videoFile);
    clock_.start();
    lastPointMs_ = -10000;
    csv_.setFileName(base_ + QStringLiteral(".csv"));
    if (!csv_.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        log::warn("STUDIO", QStringLiteral("cannot write %1").arg(csv_.fileName()));
        return;
    }
    QStringList head{QStringLiteral("時刻"), QStringLiteral("動画の秒数")};
    for (const Column &c : kColumns) head << QString::fromUtf8(c.title);
    for (const char *t : kMotionTitles) head << QString::fromUtf8(t);
    csv_.write("\xEF\xBB\xBF");   // 表計算ソフトが UTF-8 と分かるように
    csv_.write(head.join(QLatin1Char(',')).toUtf8() + "\r\n");
}

void StudioLog::close() {
    if (csv_.isOpen()) csv_.close();
    if (gpx_.isOpen()) gpx_.close();
    base_.clear();
}

void StudioLog::addRow(const QVariantMap &values, const MotionData &motion) {
    if (!isOpen()) return;
    if (csv_.isOpen()) {
        QStringList row{QDateTime::currentDateTime().toString(QStringLiteral("yyyy-MM-dd HH:mm:ss.zzz")), num(clock_.elapsed() / 1000.0, 2)};
        for (const Column &c : kColumns) {
            bool ok = false;
            const double v = values.value(QLatin1String(c.id)).toDouble(&ok);
            row << (ok ? num(v, c.decimals) : QString());
        }
        const bool g = motion.speedAvailable();
        row << (g ? num(motion.longG(), 3) : QString()) << (g && (motion.yawAvailable() || motion.steerAvailable()) ? num(motion.latG(), 3) : QString())
            << (motion.steerAvailable() ? num(motion.steeringWheelDeg(), 0) : QString());
        if (motion.positionAvailable()) row << num(motion.latitude(), 7) << num(motion.longitude(), 7) << num(motion.heading(), 0);
        else row << QString() << QString() << QString();
        csv_.write(row.join(QLatin1Char(',')).toUtf8() + "\r\n");
        csv_.flush();
    }
    if (motion.positionAvailable() && clock_.elapsed() - lastPointMs_ >= 1000) addPoint(motion);
}

void StudioLog::addPoint(const MotionData &motion) {
    lastPointMs_ = clock_.elapsed();
    if (!gpx_.isOpen()) {   // 位置が分かってから作る(位置が無い録画には作らない)
        gpx_.setFileName(base_ + QStringLiteral(".gpx"));
        if (!gpx_.open(QIODevice::WriteOnly | QIODevice::Truncate)) return;
        const QString name = QFileInfo(base_).fileName() + (motion.positionMock() ? QStringLiteral(" (ダミーの位置)") : QString());
        gpx_.write(QStringLiteral("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"OpenCruise\" "
                                  "xmlns=\"http://www.topografix.com/GPX/1/1\">\n<trk><name>%1</name><trkseg>\n").arg(name.toHtmlEscaped()).toUtf8());
        gpx_.write(kGpxEnd);
    }
    gpx_.seek(gpx_.size() - qint64(sizeof(kGpxEnd) - 1));   // 終わりのタグの上から書く
    gpx_.write(QStringLiteral("<trkpt lat=\"%1\" lon=\"%2\"><ele>%3</ele><time>%4</time></trkpt>\n")
                   .arg(motion.latitude(), 0, 'f', 7).arg(motion.longitude(), 0, 'f', 7).arg(motion.altitude(), 0, 'f', 1)
                   .arg(QDateTime::currentDateTimeUtc().toString(QStringLiteral("yyyy-MM-ddTHH:mm:ss.zzzZ"))).toUtf8());
    gpx_.write(kGpxEnd);
    gpx_.flush();
}

QVariantList StudioLog::load(const QString &videoFile) {
    QVariantList list;
    QFile f(baseOf(videoFile) + QStringLiteral(".csv"));
    if (!f.open(QIODevice::ReadOnly)) return list;
    f.readLine();   // 見出し
    while (!f.atEnd() && list.size() < 200000) {
        const QStringList c = QString::fromUtf8(f.readLine()).trimmed().split(QLatin1Char(','));
        if (c.size() < 2 + int(std::size(kColumns)) + int(std::size(kMotionIds))) continue;   // 書きかけの行
        QVariantMap m{{QStringLiteral("t"), c[1].toDouble()}};
        for (size_t i = 0; i < std::size(kColumns); ++i)
            if (!c[2 + int(i)].isEmpty()) m.insert(QLatin1String(kColumns[i].id), c[2 + int(i)].toDouble());
        for (size_t i = 0; i < std::size(kMotionIds); ++i) {
            const QString &s = c[2 + int(std::size(kColumns)) + int(i)];
            if (!s.isEmpty()) m.insert(QLatin1String(kMotionIds[i]), s.toDouble());
        }
        list << m;
    }
    return list;
}

QStringList StudioLog::siblings(const QString &file) {
    QStringList out;
    if (!file.endsWith(QLatin1String(".mp4"))) return out;
    for (const char *ext : {".gpx", ".csv"}) {
        const QString p = baseOf(file) + QLatin1String(ext);
        if (QFileInfo::exists(p)) out << p;
    }
    return out;
}

qint64 LapGate::update(double d, qint64 now) {
    if (!std::isfinite(d)) return -1;
    if (inside_) {
        if (d < best_) { best_ = d; bestMs_ = now; return -1; }
        if (d < best_ + 4 && d < 30) return -1;     // まだ通り過ぎていない(測位の揺れ)
        inside_ = armed_ = false;
        return bestMs_;
    }
    if (d > 60) armed_ = true;
    else if (armed_ && d < 30) { inside_ = true; best_ = d; bestMs_ = now; }
    return -1;
}

} // namespace opencruise
