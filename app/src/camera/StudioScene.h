/**
 * @file StudioScene.h
 * @brief カメラ画面(CameraStudio)の「シーン」= 録画する 1 枚の画面に置いた物の一覧と、スレッド間で共有するデータ。
 *
 * シーンの物(StudioItem)は、画面全体を 0..1 とした位置・大きさ(x, y, w, h)を持ち、並び順が重なり順(後ろほど手前)。
 *  - camera   : カメラの映像(deviceId のカメラ。fill = はみ出しを切って埋める / mirror = 左右反転)
 *  - datetime : 日時(format は QDateTime の書式)
 *  - vehicle  : 車の値(metric。文字は QML の CameraStudioFeeder が作って setOverlayText で渡す)
 *  - text     : 自由な文字
 * StudioShared は、GUI スレッド(シーンの変更・文字の更新)、カメラの作業役(最新のフレーム)、録画の作業役(合成)が
 * 同時に触るので、すべて mutex で守る。
 */
#pragma once

#include <QColor>
#include <QHash>
#include <QList>
#include <QMutex>
#include <QMutexLocker>
#include <QRectF>
#include <QString>
#include <QVariantMap>
#include <QVideoFrame>

namespace opencruise {

struct StudioItem {
    QString id;
    QString kind;            // "camera" / "datetime" / "vehicle" / "text"
    QRectF rect;             // 画面全体を 0..1 とした位置・大きさ
    // camera
    QString deviceId;        // 空なら最初に見つかったカメラ
    bool fill = true;
    bool mirror = false;
    // 文字(datetime / vehicle / text)
    QString text;            // text の中身 / datetime の書式 / vehicle の項目 id
    QColor color = QColor(QStringLiteral("#ffffff"));
    bool background = true;  // 文字の後ろに半透明の黒を敷く
    int align = 0;           // 0 = 左 / 1 = 中央 / 2 = 右

    static StudioItem fromVariant(const QVariantMap &m);
    QVariantMap toVariant() const;
};

class StudioShared {
public:
    void setItems(const QList<StudioItem> &items) {
        QMutexLocker lock(&mutex_);
        items_ = items;
    }
    QList<StudioItem> items() const {
        QMutexLocker lock(&mutex_);
        return items_;
    }
    void setOverlayText(const QString &itemId, const QString &text) {
        QMutexLocker lock(&mutex_);
        overlay_.insert(itemId, text);
    }
    QString overlayText(const QString &itemId) const {
        QMutexLocker lock(&mutex_);
        return overlay_.value(itemId);
    }
    /** @brief カメラの最新のフレームを置く(カメラの作業役から呼ぶ)。 */
    void putFrame(const QString &deviceId, const QVideoFrame &frame) {
        QMutexLocker lock(&mutex_);
        frames_.insert(deviceId, frame);
    }
    void clearFrame(const QString &deviceId) {
        QMutexLocker lock(&mutex_);
        frames_.remove(deviceId);
    }
    QVideoFrame frame(const QString &deviceId) const {
        QMutexLocker lock(&mutex_);
        return frames_.value(deviceId);
    }

private:
    mutable QMutex mutex_;
    QList<StudioItem> items_;
    QHash<QString, QString> overlay_;
    QHash<QString, QVideoFrame> frames_;
};

} // namespace opencruise
