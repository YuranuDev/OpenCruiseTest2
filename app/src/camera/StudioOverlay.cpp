/**
 * @file StudioOverlay.cpp
 * @brief 録画用のゲージ・グラフ・G メーター・タイマー・軌跡の描画の実装。
 */
#include "StudioOverlay.h"

#include "CameraStudio.h"

#include <QFont>
#include <QFontMetricsF>
#include <QPainter>
#include <QPainterPath>

#include <algorithm>
#include <cmath>

namespace opencruise {

namespace {
constexpr double kPi = 3.14159265358979323846;
const QColor kWarn(255, 59, 48);
const QColor kBack(0, 0, 0, 110);
const QColor kEdge(0, 0, 0, 170);

QColor dim(QColor c, int alpha) { c.setAlpha(alpha); return c; }

QString number(double v, int decimals) {
    if (!std::isfinite(v)) return QStringLiteral("--");
    QString s = QString::number(v, 'f', decimals);
    if (s.startsWith(QLatin1Char('-')) && s.toDouble() == 0.0) s.remove(0, 1);   // 「-0」にしない
    return s;
}

QString timeText(qint64 ms, bool hundredths) {
    if (ms < 0) return hundredths ? QStringLiteral("--:--.--") : QStringLiteral("--:--");
    const qint64 s = ms / 1000;
    QString t = s >= 3600 ? QStringLiteral("%1:%2:%3").arg(s / 3600).arg(s / 60 % 60, 2, 10, QLatin1Char('0')).arg(s % 60, 2, 10, QLatin1Char('0'))
                          : QStringLiteral("%1:%2").arg(s / 60).arg(s % 60, 2, 10, QLatin1Char('0'));
    if (hundredths) t += QStringLiteral(".%1").arg(ms / 10 % 100, 2, 10, QLatin1Char('0'));
    return t;
}

/// 縁つきの文字。r に入らなければ縮める
void text(QPainter &p, const QRectF &r, const QString &s, double px, const QColor &color, int flags, bool bold = true) {
    if (s.isEmpty() || r.width() < 2 || r.height() < 2) return;
    QFont f;
    f.setBold(bold);
    f.setPixelSize(std::max(6, int(std::lround(px))));
    const double w = QFontMetricsF(f).horizontalAdvance(s);
    if (w > r.width()) f.setPixelSize(std::max(6, int(f.pixelSize() * r.width() / w)));
    const QFontMetricsF fm(f);
    const double tw = fm.horizontalAdvance(s);
    const double x = (flags & Qt::AlignRight) ? r.right() - tw : (flags & Qt::AlignHCenter) ? r.center().x() - tw / 2 : r.left();
    const double y = (flags & Qt::AlignTop) ? r.top() + fm.ascent()
                   : (flags & Qt::AlignBottom) ? r.bottom() - fm.descent() : r.center().y() + (fm.ascent() - fm.descent()) / 2;
    // 縁つきの文字は描くのが重いので、同じ文字・大きさ・色の絵を使い回す(値は 1 秒に 10 回しか変わらないが、録画は 30〜60 回描く)
    const double edge = std::max(1.5, f.pixelSize() * 0.11);
    const int margin = int(std::ceil(edge)) + 2;
    const QString key = QStringLiteral("%1|%2|%3|%4").arg(s).arg(f.pixelSize()).arg(color.rgba()).arg(bold);
    thread_local QHash<QString, QImage> cache;   // 録画と画面は別のスレッドで描く
    if (cache.size() > 300) cache.clear();
    QImage &image = cache[key];
    if (image.isNull()) {
        image = QImage(int(std::ceil(tw)) + 2 * margin, int(std::ceil(fm.height())) + 2 * margin, QImage::Format_ARGB32_Premultiplied);
        image.fill(Qt::transparent);
        QPainter ip(&image);
        ip.setRenderHint(QPainter::Antialiasing);
        QPainterPath path;
        path.addText(QPointF(margin, margin + fm.ascent()), f, s);
        ip.setPen(QPen(kEdge, edge, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
        ip.drawPath(path);
        ip.fillPath(path, color);
    }
    p.drawImage(QPointF(std::round(x) - margin, std::round(y - fm.ascent()) - margin), image);
}

void line(QPainter &p, const QPointF &a, const QPointF &b, double w, const QColor &c, bool edge = true) {
    if (edge) {
        p.setPen(QPen(kEdge, w + std::max(1.5, w * 0.7), Qt::SolidLine, Qt::RoundCap));
        p.drawLine(a, b);
    }
    p.setPen(QPen(c, w, Qt::SolidLine, Qt::RoundCap));
    p.drawLine(a, b);
}

void arc(QPainter &p, const QPointF &c, double radius, double fromDeg, double toDeg, double w, const QColor &color) {
    if (std::abs(toDeg - fromDeg) < 0.05) return;
    QPen pen(color, w);
    pen.setCapStyle(Qt::FlatCap);
    p.setPen(pen);
    p.setBrush(Qt::NoBrush);
    // Qt の角度は反時計回りが正・3 時が 0。ここでは時計回りが正で渡す
    p.drawArc(QRectF(c.x() - radius, c.y() - radius, radius * 2, radius * 2), int(std::lround(-fromDeg * 16)), int(std::lround(-(toDeg - fromDeg) * 16)));
}

QPointF polar(const QPointF &c, double radius, double deg) {
    return {c.x() + radius * std::cos(deg * kPi / 180), c.y() + radius * std::sin(deg * kPi / 180)};
}

/// 目盛りの刻み(1 / 2 / 5 × 10^n)。多くても maxCount 本
double niceStep(double range, int maxCount) {
    const double raw = range / std::max(1, maxCount);
    const double base = std::pow(10.0, std::floor(std::log10(raw)));
    for (const double m : {1.0, 2.0, 5.0, 10.0})
        if (m * base >= raw - 1e-9) return m * base;
    return 10 * base;
}

double fraction(const StudioItem &i, double v) {
    return i.max > i.min && std::isfinite(v) ? std::clamp((v - i.min) / (i.max - i.min), 0.0, 1.0) : 0.0;
}
bool warned(const StudioItem &i, double v) {
    return std::isfinite(i.warn) && std::isfinite(v) && (i.warnBelow ? v <= i.warn : v >= i.warn);
}

void backPlate(QPainter &p, const QRectF &r, double radius) {
    p.setPen(Qt::NoPen);
    p.setBrush(kBack);
    p.drawRoundedRect(r, radius, radius);
}

constexpr double kDialFrom = 135, kDialSweep = 270;   // 針: 左下から時計回りに右下まで
constexpr double kArcFrom = 150, kArcSweep = 240;

struct Round { QPointF c; double r; };
Round dialGeometry(const QRectF &a) { return {a.center(), std::min(a.width(), a.height()) / 2}; }
Round arcGeometry(const QRectF &a) {
    // 240° の弧は下が欠けているので、その分だけ大きく描ける
    const double r = std::min(a.width() / 2, a.height() / 1.5);
    return {QPointF(a.center().x(), a.top() + r + (a.height() - r * 1.5) / 2), r};
}

// ---------------------------------------------------------------- 動かない部分
void staticDial(QPainter &p, const QRectF &a, const StudioItem &i) {
    const auto [c, R] = dialGeometry(a);
    if (i.background) {
        p.setPen(Qt::NoPen);
        p.setBrush(kBack);
        p.drawEllipse(c, R, R);
    }
    const double tr = R * 0.93;
    if (std::isfinite(i.warn)) {
        const double at = kDialFrom + kDialSweep * fraction(i, i.warn);
        if (i.warnBelow) arc(p, c, tr - R * 0.03, kDialFrom, at, R * 0.06, kWarn);
        else arc(p, c, tr - R * 0.03, at, kDialFrom + kDialSweep, R * 0.06, kWarn);
    }
    const double range = i.max - i.min;
    if (range <= 0) return;
    const double step = niceStep(range, 9);
    const double div = std::max(std::abs(i.max), std::abs(i.min)) >= 2000 ? 1000 : 1;   // 回転数は 1000 で割って出す
    for (int k = 0; k <= 200; ++k) {
        const double v = std::ceil(i.min / step - 1e-9) * step + k * step / 2 - step / 2;
        if (v < i.min - 1e-9) continue;
        if (v > i.max + 1e-9) break;
        const bool major = k % 2 == 1;
        const double deg = kDialFrom + kDialSweep * fraction(i, v);
        line(p, polar(c, tr, deg), polar(c, tr - R * (major ? 0.13 : 0.07), deg), std::max(1.0, R * (major ? 0.028 : 0.014)), Qt::white);
        if (major && R >= 34) {
            const QPointF t = polar(c, tr - R * 0.28, deg);
            const double n = v / div;
            text(p, QRectF(t.x() - R * 0.14, t.y() - R * 0.1, R * 0.28, R * 0.2), number(n, std::abs(n - std::round(n)) > 1e-6 ? 1 : 0),
                 R * 0.17, Qt::white, Qt::AlignCenter);
        }
    }
    text(p, QRectF(c.x() - R * 0.42, c.y() - R * 0.44, R * 0.84, R * 0.2), i.title, R * 0.15, QColor(220, 220, 220), Qt::AlignCenter);
    text(p, QRectF(c.x() - R * 0.34, c.y() + R * 0.72, R * 0.68, R * 0.18), (div > 1 ? QStringLiteral("x1000 ") : QString()) + i.unit,
         R * 0.13, QColor(220, 220, 220), Qt::AlignCenter);
}

void staticArc(QPainter &p, const QRectF &a, const StudioItem &i) {
    if (i.background) backPlate(p, a, std::min(a.width(), a.height()) * 0.1);
    const QRectF in = a.adjusted(a.width() * 0.05, a.height() * 0.06, -a.width() * 0.05, -a.height() * 0.05);
    const auto [c, R] = arcGeometry(in);
    const double w = R * 0.17, rr = R - w / 2;
    arc(p, c, rr, kArcFrom - 0.8, kArcFrom + kArcSweep + 0.8, w + 3, kEdge);
    arc(p, c, rr, kArcFrom, kArcFrom + kArcSweep, w, QColor(255, 255, 255, 70));
    if (std::isfinite(i.warn)) {
        const double at = kArcFrom + kArcSweep * fraction(i, i.warn);
        if (i.warnBelow) arc(p, c, R + w * 0.16, kArcFrom, at, w * 0.22, kWarn);
        else arc(p, c, R + w * 0.16, at, kArcFrom + kArcSweep, w * 0.22, kWarn);
    }
    text(p, QRectF(c.x() - R * 0.6, c.y() - R * 0.5, R * 1.2, R * 0.22), i.title, R * 0.18, QColor(225, 225, 225), Qt::AlignCenter);
    text(p, QRectF(c.x() - R * 0.45, c.y() + R * 0.27, R * 0.9, R * 0.22), i.unit, R * 0.17, QColor(225, 225, 225), Qt::AlignCenter);
}

QRectF barRect(const QRectF &a, bool vertical) {
    if (vertical) return {a.center().x() - a.width() * 0.17, a.top() + a.height() * 0.14, a.width() * 0.34, a.height() * 0.64};
    return {a.left() + a.width() * 0.04, a.top() + a.height() * 0.6, a.width() * 0.92, a.height() * 0.26};
}
void staticBar(QPainter &p, const QRectF &a, const StudioItem &i, bool vertical) {
    if (i.background) backPlate(p, a, std::min(a.width(), a.height()) * 0.12);
    const QRectF b = barRect(a, vertical);
    const double rad = std::min(b.width(), b.height()) * 0.25;
    p.setPen(QPen(kEdge, 2));
    p.setBrush(QColor(255, 255, 255, 60));
    p.drawRoundedRect(b, rad, rad);
    if (std::isfinite(i.warn)) {
        const double f = fraction(i, i.warn);
        if (vertical) line(p, {b.left(), b.bottom() - b.height() * f}, {b.right(), b.bottom() - b.height() * f}, 2, kWarn);
        else line(p, {b.left() + b.width() * f, b.top()}, {b.left() + b.width() * f, b.bottom()}, 2, kWarn);
    }
    if (vertical) text(p, QRectF(a.left(), a.top() + a.height() * 0.02, a.width(), a.height() * 0.1), i.title, a.height() * 0.085, QColor(225, 225, 225), Qt::AlignCenter);
    else text(p, QRectF(b.left(), a.top(), b.width() * 0.55, a.height() * 0.58), i.title, a.height() * 0.3, QColor(225, 225, 225), Qt::AlignLeft | Qt::AlignVCenter);
}

QRectF graphRect(const QRectF &a) {
    return {a.left() + a.width() * 0.03, a.top() + a.height() * 0.24, a.width() * 0.94, a.height() * 0.68};
}
void staticGraph(QPainter &p, const QRectF &a, const StudioItem &i) {
    if (i.background) backPlate(p, a, a.height() * 0.06);
    const QRectF g = graphRect(a);
    const double range = i.max - i.min;
    if (range <= 0) return;
    const double step = niceStep(range, 4);
    for (double v = std::ceil(i.min / step - 1e-9) * step; v <= i.max + 1e-9; v += step) {
        const double y = g.bottom() - g.height() * fraction(i, v);
        p.setPen(QPen(QColor(255, 255, 255, std::abs(v) < step * 1e-6 ? 130 : 60), 1));
        p.drawLine(QPointF(g.left(), y), QPointF(g.right(), y));
        const double lh = a.height() * 0.09;
        const bool below = y - lh < g.top();   // いちばん上の線の数字は、見出しと重ならないよう線の下に書く
        text(p, QRectF(g.left(), below ? y : y - lh, g.width() * 0.2, lh), number(v, step < 1 ? 1 : 0), a.height() * 0.08,
             QColor(210, 210, 210), Qt::AlignLeft | (below ? Qt::AlignTop : Qt::AlignBottom), false);
    }
    if (std::isfinite(i.warn)) {
        const double y = g.bottom() - g.height() * fraction(i, i.warn);
        p.setPen(QPen(dim(kWarn, 200), std::max(1.0, a.height() * 0.008)));
        p.drawLine(QPointF(g.left(), y), QPointF(g.right(), y));
    }
    text(p, QRectF(g.left(), a.top() + a.height() * 0.03, g.width() * 0.6, a.height() * 0.17), i.title, a.height() * 0.12, QColor(225, 225, 225), Qt::AlignLeft | Qt::AlignVCenter);
}

Round gGeometry(const QRectF &a) {
    const double r = std::min(a.width(), a.height() * 0.84) / 2 * 0.92;
    return {QPointF(a.center().x(), a.top() + a.height() * 0.43), r};
}
void staticG(QPainter &p, const QRectF &a, const StudioItem &i) {
    if (i.background) backPlate(p, a, std::min(a.width(), a.height()) * 0.08);
    const auto [c, R] = gGeometry(a);
    for (const double k : {1.0, 0.5}) {
        p.setBrush(Qt::NoBrush);
        p.setPen(QPen(QColor(255, 255, 255, k == 1.0 ? 200 : 110), std::max(1.0, R * 0.018)));
        p.drawEllipse(c, R * k, R * k);
    }
    p.setPen(QPen(QColor(255, 255, 255, 110), std::max(1.0, R * 0.012)));
    p.drawLine(QPointF(c.x() - R, c.y()), QPointF(c.x() + R, c.y()));
    p.drawLine(QPointF(c.x(), c.y() - R), QPointF(c.x(), c.y() + R));
    text(p, QRectF(c.x() + R * 0.04, c.y() - R * 0.98, R * 0.5, R * 0.16), number(i.max, i.max < 1 ? 1 : (i.max == std::round(i.max) ? 0 : 1)) + QStringLiteral(" G"), R * 0.13,
         QColor(220, 220, 220), Qt::AlignLeft | Qt::AlignTop, false);
}
} // namespace

const QImage &OverlayPainter::staticLayer(const QSize &size, const StudioItem &i) {
    const QString key = QStringLiteral("%1x%2|%3|%4|%5|%6|%7|%8|%9").arg(size.width()).arg(size.height())
                            .arg(i.kind, i.shape, i.title, i.unit).arg(i.min).arg(i.max)
                            .arg(QStringLiteral("%1|%2|%3").arg(i.warn).arg(i.warnBelow).arg(i.background));
    if (cache_.size() > 40) cache_.clear();
    Cache &c = cache_[i.id];
    if (c.key == key) return c.image;
    c.key = key;
    c.image = QImage(size, QImage::Format_ARGB32_Premultiplied);
    c.image.fill(Qt::transparent);
    QPainter p(&c.image);
    p.setRenderHints(QPainter::Antialiasing | QPainter::TextAntialiasing);
    const QRectF a(0, 0, size.width(), size.height());
    if (i.kind == QLatin1String("gauge")) {
        if (i.shape == QLatin1String("dial")) staticDial(p, a, i);
        else if (i.shape == QLatin1String("arc")) staticArc(p, a, i);
        else if (i.shape == QLatin1String("hbar")) staticBar(p, a, i, false);
        else if (i.shape == QLatin1String("vbar")) staticBar(p, a, i, true);
        else {
            if (i.background) backPlate(p, a, a.height() * 0.14);
            text(p, QRectF(a.width() * 0.05, a.height() * 0.05, a.width() * 0.9, a.height() * 0.26), i.title, a.height() * 0.2, QColor(225, 225, 225), Qt::AlignCenter);
        }
    } else if (i.kind == QLatin1String("graph")) {
        staticGraph(p, a, i);
    } else if (i.kind == QLatin1String("gmeter")) {
        staticG(p, a, i);
    } else if (i.background) {
        backPlate(p, a, std::min(a.width(), a.height()) * 0.1);
    }
    return c.image;
}

void OverlayPainter::paint(QPainter &p, const QRectF &r, const StudioItem &i, const StudioLive &live) {
    const QSize size(int(std::lround(r.width())), int(std::lround(r.height())));
    if (size.width() < 12 || size.height() < 12 || size.width() > 8000 || size.height() > 8000) return;
    p.save();
    p.setRenderHints(QPainter::Antialiasing | QPainter::TextAntialiasing | QPainter::SmoothPixmapTransform);
    p.translate(std::lround(r.x()), std::lround(r.y()));
    p.drawImage(0, 0, staticLayer(size, i));
    const QRectF a(0, 0, size.width(), size.height());
    const double v = live.value;
    const bool hot = warned(i, v);
    const QColor accent = hot ? kWarn : i.accent;

    if (i.kind == QLatin1String("gauge") && i.shape == QLatin1String("dial")) {
        const auto [c, R] = dialGeometry(a);
        text(p, QRectF(c.x() - R * 0.5, c.y() + R * 0.36, R, R * 0.36), number(v, i.decimals), R * 0.33, hot ? kWarn : i.color, Qt::AlignCenter);
        const double deg = kDialFrom + kDialSweep * fraction(i, v);
        const QPointF tip = polar(c, R * 0.86, deg), tail = polar(c, -R * 0.14, deg);
        const QPointF n1 = polar(c, R * 0.045, deg + 90), n2 = polar(c, -R * 0.045, deg + 90);
        QPainterPath needle(tip);
        needle.lineTo(n1);
        needle.lineTo(tail);
        needle.lineTo(n2);
        needle.closeSubpath();
        p.setPen(QPen(kEdge, std::max(1.0, R * 0.02)));
        p.setBrush(accent);
        p.drawPath(needle);
        p.setBrush(QColor(30, 32, 36));
        p.setPen(QPen(Qt::white, std::max(1.0, R * 0.02)));
        p.drawEllipse(c, R * 0.075, R * 0.075);
    } else if (i.kind == QLatin1String("gauge") && i.shape == QLatin1String("arc")) {
        const QRectF in = a.adjusted(a.width() * 0.05, a.height() * 0.06, -a.width() * 0.05, -a.height() * 0.05);
        const auto [c, R] = arcGeometry(in);
        const double w = R * 0.17;
        // 0 をまたぐ範囲(ターボ圧など)は 0 から、それ以外は最小値から塗る
        const double zero = i.min < 0 && i.max > 0 ? fraction(i, 0) : 0.0;
        if (std::isfinite(v)) arc(p, c, R - w / 2, kArcFrom + kArcSweep * std::min(zero, fraction(i, v)), kArcFrom + kArcSweep * std::max(zero, fraction(i, v)), w, accent);
        text(p, QRectF(c.x() - R * 0.72, c.y() - R * 0.26, R * 1.44, R * 0.54), number(v, i.decimals), R * 0.52, hot ? kWarn : i.color, Qt::AlignCenter);
    } else if (i.kind == QLatin1String("gauge") && (i.shape == QLatin1String("hbar") || i.shape == QLatin1String("vbar"))) {
        const bool vertical = i.shape == QLatin1String("vbar");
        const QRectF b = barRect(a, vertical).adjusted(1, 1, -1, -1);
        const double zero = i.min < 0 && i.max > 0 ? fraction(i, 0) : 0.0;
        const double f0 = std::min(zero, fraction(i, v)), f1 = std::max(zero, fraction(i, v));
        if (std::isfinite(v) && f1 > f0) {
            const double rad = std::min(b.width(), b.height()) * 0.2;
            p.setPen(Qt::NoPen);
            p.setBrush(accent);
            if (vertical) p.drawRoundedRect(QRectF(b.left(), b.bottom() - b.height() * f1, b.width(), b.height() * (f1 - f0)), rad, rad);
            else p.drawRoundedRect(QRectF(b.left() + b.width() * f0, b.top(), b.width() * (f1 - f0), b.height()), rad, rad);
        }
        const QString s = number(v, i.decimals);
        if (vertical) {
            text(p, QRectF(0, a.height() * 0.79, a.width(), a.height() * 0.13), s, a.height() * 0.12, hot ? kWarn : i.color, Qt::AlignCenter);
            text(p, QRectF(0, a.height() * 0.915, a.width(), a.height() * 0.07), i.unit, a.height() * 0.06, QColor(225, 225, 225), Qt::AlignCenter);
        } else {
            text(p, QRectF(b.left() + b.width() * 0.45, a.height() * 0.02, b.width() * 0.55, a.height() * 0.56), i.unit.isEmpty() ? s : s + QLatin1Char(' ') + i.unit,
                 a.height() * 0.42, hot ? kWarn : i.color, Qt::AlignRight | Qt::AlignVCenter);
        }
    } else if (i.kind == QLatin1String("gauge")) {   // number
        const QString s = number(v, i.decimals);
        text(p, QRectF(a.width() * 0.05, a.height() * 0.28, a.width() * 0.9, a.height() * 0.5), s, a.height() * 0.5, hot ? kWarn : i.color, Qt::AlignCenter);
        text(p, QRectF(a.width() * 0.05, a.height() * 0.78, a.width() * 0.9, a.height() * 0.18), i.unit, a.height() * 0.16, i.accent, Qt::AlignCenter);
    } else if (i.kind == QLatin1String("graph")) {
        const QRectF g = graphRect(a);
        const double span = (i.span > 0 ? i.span : 30) * 1000.0;
        QPainterPath path, fill;
        bool open = false;
        QPointF last;
        for (const StudioSample &s : live.history) {
            const double x = g.right() - g.width() * double(live.nowMs - s.ms) / span;
            if (x < g.left()) continue;
            if (!std::isfinite(s.value)) { open = false; continue; }
            const QPointF pt(x, g.bottom() - g.height() * fraction(i, s.value));
            if (open) path.lineTo(pt);
            else path.moveTo(pt);
            open = true;
            last = pt;
        }
        p.setBrush(Qt::NoBrush);
        const double lw = std::max(1.5, a.height() * 0.018);
        p.setPen(QPen(kEdge, lw * 2, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
        p.drawPath(path);
        p.setPen(QPen(accent, lw, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
        p.drawPath(path);
        if (open) {
            p.setPen(QPen(kEdge, 1));
            p.setBrush(Qt::white);
            p.drawEllipse(last, lw * 1.4, lw * 1.4);
        }
        const QString s = number(v, i.decimals);
        text(p, QRectF(g.left() + g.width() * 0.5, a.height() * 0.02, g.width() * 0.5, a.height() * 0.19), i.unit.isEmpty() ? s : s + QLatin1Char(' ') + i.unit,
             a.height() * 0.16, hot ? kWarn : i.color, Qt::AlignRight | Qt::AlignVCenter);
    } else if (i.kind == QLatin1String("gmeter")) {
        const auto [c, R] = gGeometry(a);
        const double full = i.max > 0 ? i.max : 0.5;
        const auto pos = [&](double lat, double lon) {
            double x = lat / full, y = -lon / full;
            const double d = std::hypot(x, y);
            if (d > 1) { x /= d; y /= d; }   // 振り切れたら、円の縁に止める
            return QPointF(c.x() + x * R, c.y() + y * R);
        };
        if (live.gOk) {
            p.setPen(Qt::NoPen);
            for (int k = 0; k < live.gTrail.size(); ++k) {
                p.setBrush(dim(i.accent, 20 + 110 * k / int(live.gTrail.size())));
                p.drawEllipse(pos(live.gTrail[k].x(), live.gTrail[k].y()), R * 0.05, R * 0.05);
            }
            p.setPen(QPen(Qt::white, std::max(1.0, R * 0.025)));
            p.setBrush(i.accent);
            p.drawEllipse(pos(live.latG, live.longG), R * 0.1, R * 0.1);
        }
        const QRectF t(a.width() * 0.04, a.height() * 0.86, a.width() * 0.92, a.height() * 0.12);
        const QString lon = QStringLiteral("前後 ") + (live.gOk ? number(live.longG, 2) : QStringLiteral("--"));
        const QString lat = QStringLiteral("左右 ") + (live.gOk ? number(live.latG, 2) : QStringLiteral("--"));
        text(p, QRectF(t.left(), t.top(), t.width() * 0.49, t.height()), lon, a.height() * 0.085, i.color, Qt::AlignCenter);
        text(p, QRectF(t.left() + t.width() * 0.51, t.top(), t.width() * 0.49, t.height()), lat, a.height() * 0.085, i.color, Qt::AlignCenter);
    } else if (i.kind == QLatin1String("timer")) {
        if (i.shape == QLatin1String("lap")) {
            const bool on = live.lapNumber > 0;
            text(p, QRectF(a.width() * 0.05, a.height() * 0.05, a.width() * 0.9, a.height() * 0.2), on ? QStringLiteral("LAP %1").arg(live.lapNumber) : QStringLiteral("LAP"),
                 a.height() * 0.17, i.accent, Qt::AlignLeft | Qt::AlignVCenter);
            if (on && qIsFinite(live.lapDelta))   // ベストとの差(レースモード)。速ければ緑、遅ければ赤
                text(p, QRectF(a.width() * 0.4, a.height() * 0.05, a.width() * 0.55, a.height() * 0.2),
                     (live.lapDelta < 0 ? QStringLiteral("−") : QStringLiteral("+")) + QString::number(std::abs(live.lapDelta), 'f', 2), a.height() * 0.17,
                     live.lapDelta < 0 ? QColor(0x3d, 0xdc, 0x84) : QColor(0xff, 0x6b, 0x6b), Qt::AlignRight | Qt::AlignVCenter);
            text(p, QRectF(a.width() * 0.05, a.height() * 0.24, a.width() * 0.9, a.height() * 0.4), timeText(on ? live.lapMs : -1, true), a.height() * 0.38, i.color, Qt::AlignCenter);
            text(p, QRectF(a.width() * 0.05, a.height() * 0.68, a.width() * 0.43, a.height() * 0.24), QStringLiteral("前 ") + timeText(live.lastLapMs, true), a.height() * 0.15,
                 QColor(225, 225, 225), Qt::AlignLeft | Qt::AlignVCenter);
            text(p, QRectF(a.width() * 0.52, a.height() * 0.68, a.width() * 0.43, a.height() * 0.24), QStringLiteral("最速 ") + timeText(live.bestLapMs, true), a.height() * 0.15,
                 QColor(225, 225, 225), Qt::AlignRight | Qt::AlignVCenter);
        } else {
            text(p, a.adjusted(a.width() * 0.06, 0, -a.width() * 0.06, 0), timeText(std::max<qint64>(0, live.elapsedMs), false), a.height() * 0.66, i.color, Qt::AlignCenter);
        }
    } else if (i.kind == QLatin1String("track")) {
        QList<QPointF> pts = live.track;
        if (i.span > 0 && pts.size() > 2) {   // 最近の span m だけ
            double left = i.span;
            int k = int(pts.size()) - 1;
            for (; k > 0 && left > 0; --k) left -= std::hypot(pts[k].x() - pts[k - 1].x(), pts[k].y() - pts[k - 1].y());
            pts = pts.mid(k);
        }
        const double m = std::min(a.width(), a.height());
        const QRectF in = a.adjusted(m * 0.12, m * 0.12, -m * 0.12, -m * 0.12);
        if (!pts.isEmpty()) {
            double x0 = pts[0].x(), x1 = x0, y0 = pts[0].y(), y1 = y0;
            for (const QPointF &q : std::as_const(pts)) {
                x0 = std::min(x0, q.x()); x1 = std::max(x1, q.x());
                y0 = std::min(y0, q.y()); y1 = std::max(y1, q.y());
            }
            // 走り始めは、小さな揺れが大きく見えないよう、少なくとも 60 m 四方の範囲で描く
            const double scale = std::min(in.width() / std::max(60.0, x1 - x0), in.height() / std::max(60.0, y1 - y0));
            const auto to = [&](const QPointF &q) {
                return QPointF(in.center().x() + (q.x() - (x0 + x1) / 2) * scale, in.center().y() - (q.y() - (y0 + y1) / 2) * scale);
            };
            QPainterPath path(to(pts[0]));
            for (int k = 1; k < pts.size(); ++k) path.lineTo(to(pts[k]));
            const double lw = std::max(2.0, m * 0.022);
            p.setBrush(Qt::NoBrush);
            p.setPen(QPen(kEdge, lw * 2, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
            p.drawPath(path);
            p.setPen(QPen(i.color, lw, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
            p.drawPath(path);
            // 今の位置(進む向きの矢印)
            p.save();
            p.translate(to(pts.last()));
            p.rotate(live.heading);
            const double s = m * 0.07;
            QPainterPath arrow(QPointF(0, -s));
            arrow.lineTo(s * 0.75, s * 0.8);
            arrow.lineTo(0, s * 0.35);
            arrow.lineTo(-s * 0.75, s * 0.8);
            arrow.closeSubpath();
            p.setPen(QPen(kEdge, std::max(1.0, s * 0.18)));
            p.setBrush(i.accent);
            p.drawPath(arrow);
            p.restore();
        }
        text(p, QRectF(a.width() - m * 0.2, m * 0.03, m * 0.17, m * 0.12), QStringLiteral("N"), m * 0.1, QColor(225, 225, 225), Qt::AlignRight | Qt::AlignTop);
        if (!live.posOk) text(p, QRectF(0, a.height() * 0.4, a.width(), a.height() * 0.2), QStringLiteral("位置なし"), m * 0.12, QColor(210, 210, 210), Qt::AlignCenter);
    }
    p.restore();
}

// ---------------------------------------------------------------- StudioOverlayItem
StudioOverlayItem::StudioOverlayItem(QQuickItem *parent) : QQuickPaintedItem(parent) {
    setAntialiasing(true);
    timerId_ = startTimer(66);   // 見えている間、1 秒に 15 回描き直す
}
QObject *StudioOverlayItem::studio() const { return studio_; }
void StudioOverlayItem::setStudio(QObject *studio) {
    auto *s = qobject_cast<CameraStudio *>(studio);
    if (s == studio_) return;
    studio_ = s;
    emit studioChanged();
    update();
}
void StudioOverlayItem::setItem(const QVariantMap &item) {
    if (map_ == item) return;
    map_ = item;
    item_ = StudioItem::fromVariant(item);
    emit itemChanged();
    update();
}
void StudioOverlayItem::timerEvent(QTimerEvent *event) {
    if (event->timerId() == timerId_ && isVisible() && studio_) update();
}
void StudioOverlayItem::paint(QPainter *painter) {
    if (!studio_ || !item_.painted()) return;
    painter_.paint(*painter, QRectF(0, 0, width(), height()), item_, studio_->shared()->live(item_.id));
}

} // namespace opencruise
