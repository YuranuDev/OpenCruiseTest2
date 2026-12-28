/**
 * @file StudioOverlay.h
 * @brief 録画用のゲージ・グラフ・G メーター・タイマー・軌跡の描画。録画の合成(StudioRecorder)と、画面のプレビュー
 *        (StudioOverlayItem)で同じものを使うので、画面で見たとおりに録画される。
 *
 * 見た目: 薄い黒の下地に、白い目盛りと数字、選んだ差し色(accent)の針・帯・線。どんな映像の上でも読めるように、
 * 文字と線には暗い縁を付ける。録画は 1 秒に 30〜60 回描くので、動かない部分(下地・目盛り)は 1 度だけ描いて使い回す。
 */
#pragma once

#include <QHash>
#include <QImage>
#include <QPointer>
#include <QQuickPaintedItem>
#include <QVariantMap>

#include "StudioScene.h"

class QPainter;

namespace opencruise {

class CameraStudio;

class OverlayPainter {
public:
    void paint(QPainter &p, const QRectF &r, const StudioItem &item, const StudioLive &live);

private:
    struct Cache { QString key; QImage image; };
    /** @brief 動かない部分(大きさか設定が変わったときだけ描き直す)。 */
    const QImage &staticLayer(const QSize &size, const StudioItem &item);
    QHash<QString, Cache> cache_;
};

/** @brief プレビュー用の QML の部品。item(シーンの物)と studio(cameraStudio)を渡すと、録画と同じ絵を出す。 */
class StudioOverlayItem : public QQuickPaintedItem {
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(QVariantMap item READ item WRITE setItem NOTIFY itemChanged)
    Q_PROPERTY(QObject *studio READ studio WRITE setStudio NOTIFY studioChanged)
public:
    explicit StudioOverlayItem(QQuickItem *parent = nullptr);
    QVariantMap item() const { return map_; }
    void setItem(const QVariantMap &item);
    QObject *studio() const;
    void setStudio(QObject *studio);
    void paint(QPainter *painter) override;

signals:
    void itemChanged();
    void studioChanged();

private:
    QVariantMap map_;
    StudioItem item_;
    QPointer<CameraStudio> studio_;
    OverlayPainter painter_;
    int timerId_ = 0;

protected:
    void timerEvent(QTimerEvent *event) override;
};

} // namespace opencruise
