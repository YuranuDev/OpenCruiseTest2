/**
 * @file UiSettings.cpp
 * @brief UiSettings の実装。
 */
#include "UiSettings.h"

#include "core/Log.h"

#include <QSettings>

#include <algorithm>

namespace opencruise {

namespace {
QSettings openStore() {
    return QSettings(QSettings::IniFormat, QSettings::UserScope, QStringLiteral("OpenCruise"),
                     QStringLiteral("OpenCruise"));
}
const QString kBarKey = QStringLiteral("ui/barActions");
const QString kQuickKey = QStringLiteral("ui/quickTiles");
const QString kSettingsKey = QStringLiteral("ui/settingsTiles");
const QString kMuteKey = QStringLiteral("ui/volumeBeforeMute");
const QString kLockKey = QStringLiteral("ui/drivingLock");

/** 空・重なりを除き、入る数までにする。 */
QStringList tidy(const QStringList &ids, int capacity) {
    QStringList list;
    for (const QString &id : ids) {
        if (!id.isEmpty() && !list.contains(id) && list.size() < capacity) list.append(id);
    }
    return list;
}
/** 保存した並び(QSettings は 1 個だけの一覧を文字列で返すことがある)。無ければ最初の並び。 */
QStringList readList(const QSettings &store, const QString &key, const QString &place) {
    if (!store.contains(key)) return UiSettings::defaults(place);
    return tidy(store.value(key).toString().split(QLatin1Char(' '), Qt::SkipEmptyParts), UiSettings::capacity(place));
}
} // namespace

QStringList UiSettings::defaults(const QString &place) {
    if (place == QLatin1String("bar"))
        return {QStringLiteral("home"), QStringLiteral("androidAuto"), QStringLiteral("audio"),
                QStringLiteral("vehicle"), QStringLiteral("camera"), QStringLiteral("settings")};
    if (place == QLatin1String("quick"))
        return {QStringLiteral("dayNight"), QStringLiteral("wifi"), QStringLiteral("clickSound"), QStringLiteral("mute"),
                QStringLiteral("record"), QStringLiteral("edit"), QStringLiteral("race"), QStringLiteral("power")};
    return {QStringLiteral("dayNight"), QStringLiteral("wifi"), QStringLiteral("androidAutoInfo"), QStringLiteral("clickSound"),
            QStringLiteral("alertRules"), QStringLiteral("phoneNotice"), QStringLiteral("reverseAuto"), QStringLiteral("look"),
            QStringLiteral("raceMode"), QStringLiteral("update"), QStringLiteral("system"), QStringLiteral("drivingLock")};
}

int UiSettings::capacity(const QString &place) { return place == QLatin1String("settings") ? 12 : 8; }

UiSettings::UiSettings(QObject *parent) : QObject(parent) {
    const QSettings store = openStore();
    barActions_ = readList(store, kBarKey, QStringLiteral("bar"));
    if (barActions_.isEmpty()) barActions_ = defaults(QStringLiteral("bar"));
    quickTiles_ = readList(store, kQuickKey, QStringLiteral("quick"));
    settingsTiles_ = readList(store, kSettingsKey, QStringLiteral("settings"));
    volumeBeforeMute_ = std::clamp(store.value(kMuteKey, 50).toInt(), 1, 100);
    drivingLock_ = store.value(kLockKey, true).toBool();
    if (!drivingLock_) log::warn("UI", QStringLiteral("driving lock is turned off in the settings"));
}

void UiSettings::setBarActions(const QStringList &ids) {
    QStringList next = tidy(ids, capacity(QStringLiteral("bar")));
    if (next.isEmpty()) next = defaults(QStringLiteral("bar")); // 空だと、どの画面へも移れなくなる
    if (next == barActions_) return;
    barActions_ = next;
    openStore().setValue(kBarKey, next.join(QLatin1Char(' ')));
    emit barActionsChanged();
}

void UiSettings::setQuickTiles(const QStringList &ids) {
    const QStringList next = tidy(ids, capacity(QStringLiteral("quick")));
    if (next == quickTiles_) return;
    quickTiles_ = next;
    openStore().setValue(kQuickKey, next.join(QLatin1Char(' ')));
    emit quickTilesChanged();
}

void UiSettings::setSettingsTiles(const QStringList &ids) {
    const QStringList next = tidy(ids, capacity(QStringLiteral("settings")));
    if (next == settingsTiles_) return;
    settingsTiles_ = next;
    openStore().setValue(kSettingsKey, next.join(QLatin1Char(' ')));
    emit settingsTilesChanged();
}

void UiSettings::setVolumeBeforeMute(int volume) {
    volume = std::clamp(volume, 1, 100);
    if (volume == volumeBeforeMute_) return;
    volumeBeforeMute_ = volume;
    openStore().setValue(kMuteKey, volume);
    emit volumeBeforeMuteChanged();
}

void UiSettings::setDrivingLock(bool on) {
    if (on == drivingLock_) return;
    drivingLock_ = on;
    openStore().setValue(kLockKey, on);
    if (on) log::info("UI", QStringLiteral("driving lock turned on"));
    else log::warn("UI", QStringLiteral("driving lock turned off by the user"));
    emit drivingLockChanged();
}

} // namespace opencruise
