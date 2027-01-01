/**
 * @file UiSettings.h
 * @brief 操作のしかたの設定(バーや最初の設定画面に並べるボタン、消音、走行中の安全装置)。
 *        QML へは context property `uiSettings` として公開する。
 *
 * 並べるボタンは、QuickActions.qml に登録した項目の id の並びで持つ。知らない id は、QML 側で読み飛ばす
 * (新しい版で足した項目を選んだあと、前の版へ戻しても壊れない)。
 */
#pragma once

#include <QObject>
#include <QString>
#include <QStringList>

namespace opencruise {

class UiSettings : public QObject {
    Q_OBJECT
    /// バー(画面の端の、ボタンの列)に並べるもの。最大 8 個
    Q_PROPERTY(QStringList barActions READ barActions WRITE setBarActions NOTIFY barActionsChanged)
    /// クイックパネル(上から引き出す)のタイル。最大 8 個
    Q_PROPERTY(QStringList quickTiles READ quickTiles WRITE setQuickTiles NOTIFY quickTilesChanged)
    /// 設定の最初の画面のタイル。最大 12 個
    Q_PROPERTY(QStringList settingsTiles READ settingsTiles WRITE setSettingsTiles NOTIFY settingsTilesChanged)
    /// 消音する前のマスター音量(戻すときに使う)
    Q_PROPERTY(int volumeBeforeMute READ volumeBeforeMute WRITE setVolumeBeforeMute NOTIFY volumeBeforeMuteChanged)
    /// 走行中の安全装置(走行中は、文字の入力・並べ替え・録画の再生などを止める)。既定はオン。
    /// 画面の操作だけの設定で、更新の開始や、車両側の機能(ドアロックなど)には関係しない
    Q_PROPERTY(bool drivingLock READ drivingLock WRITE setDrivingLock NOTIFY drivingLockChanged)

public:
    explicit UiSettings(QObject *parent = nullptr);

    QStringList barActions() const { return barActions_; }
    void setBarActions(const QStringList &ids);
    QStringList quickTiles() const { return quickTiles_; }
    void setQuickTiles(const QStringList &ids);
    QStringList settingsTiles() const { return settingsTiles_; }
    void setSettingsTiles(const QStringList &ids);
    int volumeBeforeMute() const { return volumeBeforeMute_; }
    void setVolumeBeforeMute(int volume);
    bool drivingLock() const { return drivingLock_; }
    void setDrivingLock(bool on);

    /** @brief 最初の並び(place: "bar" / "quick" / "settings")。 */
    Q_INVOKABLE static QStringList defaults(const QString &place);
    /** @brief 並べられる数(place は defaults と同じ)。 */
    Q_INVOKABLE static int capacity(const QString &place);

signals:
    void barActionsChanged();
    void quickTilesChanged();
    void settingsTilesChanged();
    void volumeBeforeMuteChanged();
    void drivingLockChanged();

private:
    QStringList barActions_;
    QStringList quickTiles_;
    QStringList settingsTiles_;
    int volumeBeforeMute_ = 50;
    bool drivingLock_ = true;
};

} // namespace opencruise
