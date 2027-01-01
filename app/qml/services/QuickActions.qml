// バー・クイックパネル・設定の最初の画面に並べられる項目の登録(1 か所だけ)。
//   id ごとに、名前・アイコン・今の状態(文字、オンか)・押したときの動きを持つ。並びは uiSettings に id で保存する。
//   画面の移動など、Main.qml でないとできないことは requested(id) を出して任せる。
// ■ 項目を足す: items に 1 行足し、状態があるなら stateOf()、動きがあるなら run() に足す(画面を開くだけなら nav: true)。
//   page は、長押しで開く詳しい設定(SettingsScreen の key)。
pragma Singleton
import QtQuick

QtObject {
    id: root
    signal requested(string id)

    readonly property var items: [
        { id: "home",        title: "ホーム",         icon: "home",                nav: true },
        { id: "androidAuto", title: "Android Auto",   icon: "mdi:android",         nav: true, page: "androidAuto" },
        { id: "audio",       title: "オーディオ",     icon: "graphic_eq",          page: "audio" },
        { id: "vehicle",     title: "車両",           icon: "directions_car",      nav: true, page: "vehicle" },
        { id: "camera",      title: "カメラ",         icon: "videocam",            nav: true, page: "recording" },
        { id: "settings",    title: "設定",           icon: "settings",            nav: true },
        { id: "race",        title: "レース",         icon: "mdi:flag-checkered",  nav: true, page: "race" },
        { id: "accel",       title: "加速計測",       icon: "timer",               nav: true, page: "race" },
        { id: "edit",        title: "編集",           icon: "dashboard_customize", nav: true },
        { id: "look",        title: "見た目",         icon: "palette",             nav: true, page: "theme" },
        { id: "record",      title: "録画",           icon: "fiber_manual_record", page: "recording" },
        { id: "photo",       title: "写真を撮る",     icon: "photo_camera",        page: "recording" },
        { id: "reverseView", title: "後ろを見る",     icon: "camera_rear",         page: "reverse" },
        { id: "dayNight",    title: "昼 / 夜",        icon: "brightness_auto",     page: "display" },
        { id: "mute",        title: "消音",           icon: "volume_off",          page: "audio" },
        { id: "volume",      title: "音量",           icon: "volume_up",           nav: true, page: "audio" },
        { id: "brightness",  title: "明るさ",         icon: "brightness_medium",   nav: true, page: "display" },
        { id: "clickSound",  title: "操作音",         icon: "touch_app",           page: "sounds" },
        { id: "wifi",        title: "Wi-Fi",          icon: "wifi",                page: "network" },
        { id: "clearAlarm",  title: "警告を止める",   icon: "notifications_off",   page: "alerts" },
        { id: "notices",     title: "お知らせ",       icon: "notifications" },
        { id: "dtc",         title: "故障コード",     icon: "build",               nav: true, page: "vehicle" },
        { id: "phoneNotice", title: "スマホ通知",     icon: "sms",                 page: "notifications" },
        { id: "reverseAuto", title: "バックカメラ",   icon: "mdi:car-back",        page: "reverse" },
        { id: "raceMode",    title: "レースモード",   icon: "sports_score",        page: "race" },
        { id: "drivingLock", title: "安全装置",       icon: "security",            nav: true, page: "safety" },
        { id: "androidAutoInfo", title: "Android Auto 設定", icon: "smartphone",   nav: true, page: "androidAuto" },
        { id: "alertRules",  title: "警告・注意",     icon: "warning",             nav: true, page: "alerts" },
        { id: "update",      title: "アップデート",   icon: "system_update",       nav: true, page: "update" },
        { id: "system",      title: "システム",       icon: "monitor_heart",       nav: true, page: "system" },
        { id: "quick",       title: "クイックパネル", icon: "tune",                nav: true },
        { id: "power",       title: "終了",           icon: "power_settings_new",  nav: true }
    ]
    readonly property var byId: { const m = {}; for (const it of items) m[it.id] = it; return m }
    function find(id) { return byId[id] || null }
    // 今の設定で使えるもの(レースモードを使わない設定なら、レースの画面は出さない)
    function usable(id) { return byId[id] !== undefined && (race.enabled || (id !== "race" && id !== "accel")) }
    // 並びから、知らない・使えないものを除く
    function visibleOf(list) { return list.filter(id => usable(id)) }

    readonly property bool muted: audioSettings.masterVolume === 0
    readonly property bool clickOn: systemSound.revision >= 0 && systemSound.selectedSound("click") !== "none"
    property string lastClickSound: ""

    // 今の状態: { text(小さく出す文字), on(オン・動いている), off(今は使えない), title / icon(状態で変わるとき) }
    function stateOf(id) {
        switch (id) {
        case "androidAuto": return { text: androidAuto.stateText, off: androidAuto.stateKey !== "streaming" }
        case "androidAutoInfo": return { text: androidAuto.stateText, on: androidAuto.stateKey === "streaming" }
        case "audio": return { text: "準備中" }
        case "camera": return cameraStudio.recording ? { title: "録画中", on: true, text: "録画中", alert: true } : { text: "開く" }
        case "race": return race.state === "idle" ? { text: "開く" } : { title: "計測中", on: true, text: "計測中" }
        case "record": return cameraStudio.recording ? { text: "録画中", on: true, alert: true } : { text: "停止中" }
        case "photo": return { text: "カメラの映像" }
        case "reverseView": return { text: reverseCamera.shown ? "表示中" : "カメラを映す", on: reverseCamera.shown }
        case "dayNight": return androidAuto.themeMode === 2 ? { text: "自動", on: true }
                              : androidAuto.themeMode === 1 ? { text: "いつも夜", icon: "brightness_2", on: true }
                                                            : { text: "いつも昼", icon: "brightness_5", on: true }
        case "mute": return { text: muted ? "消音中" : "オフ", on: muted }
        case "volume": return { text: audioSettings.masterVolume + " %" }
        case "brightness": return { text: brightnessController.brightness + " %" }
        case "clickSound": return { text: clickOn ? "オン" : "オフ", on: clickOn }
        case "wifi": return !wifi.available ? { text: "使えません", off: true }
                          : !wifi.enabled ? { text: "オフ" }
                          : { text: wifi.connectedSsid !== "" ? wifi.connectedSsid : "未接続", on: true }
        case "clearAlarm": return WarningAlarm.soundingCount > 0 ? { text: WarningAlarm.soundingCount + " 件", on: true, alert: true } : { text: "鳴っていません", off: true }
        case "notices": {
            const n = notifications.history.unreadCount
            return { text: n > 0 ? "未読 " + n + " 件" : "なし", on: n > 0 }
        }
        case "phoneNotice": return { text: appSettings.phoneNoticePopupEnabled ? "出す" : "出さない", on: appSettings.phoneNoticePopupEnabled }
        case "reverseAuto": return { text: reverseCamera.autoSwitch ? "自動" : "手動", on: reverseCamera.autoSwitch }
        case "raceMode": return { text: race.enabled ? "オン" : "オフ", on: race.enabled }
        case "drivingLock": return uiSettings.drivingLock ? { text: "オン", on: true } : { text: "解除中", alert: true }
        case "alertRules": {
            const on = AlertRules.rules.filter(r => r.enabled).length
            return { text: on + " 件オン", on: AlertRules.activeList.length > 0, alert: AlertRules.activeWarnings > 0 }
        }
        case "update": return updater.netUpdate.newer === true || updater.usbUpdates.some(u => u.newer === true) ? { text: "新しい版あり", dot: true } : { text: "開く" }
        case "look": return { text: themeSettings.style === "classic" ? "クラシック" : "シンプル" }
        case "system": return { text: systemStats.cpuPercent >= 0 ? "CPU " + systemStats.cpuPercent + " %" : "開く" }
        case "edit": return { text: "この画面" }
        case "power": return { text: "" }
        default: return { text: "開く" }
        }
    }

    function run(id) {
        if (!usable(id)) return
        const it = byId[id]
        if (it.nav) { requested(id); return }
        switch (id) {
        case "audio": notifications.show("オーディオ操作", "この機能はモックです(未実装)", 0, "construction"); break
        case "record":
            if (cameraStudio.recording) cameraStudio.stopRecording()
            else {
                cameraStudio.startRecording()
                if (!cameraStudio.recording) requested("camera")   // 始められなかった訳は、カメラ画面に出る
            }
            break
        case "photo":   // カメラが動いていないときは、カメラ画面を開く
            if (cameraStudio.recording || cameraStudio.previewActive) cameraStudio.takePhoto()
            else requested("camera")
            break
        case "reverseView": if (reverseCamera.shown) reverseCamera.dismiss(); else reverseCamera.setPreview(true); break
        case "dayNight": androidAuto.themeMode = androidAuto.themeMode === 2 ? 0 : androidAuto.themeMode === 0 ? 1 : 2; break   // 自動 → 昼 → 夜
        case "mute":
            if (muted) audioSettings.masterVolume = uiSettings.volumeBeforeMute
            else { uiSettings.volumeBeforeMute = audioSettings.masterVolume; audioSettings.masterVolume = 0 }
            break
        case "clickSound":
            if (clickOn) { lastClickSound = systemSound.selectedSound("click"); systemSound.setSelectedSound("click", "none") }
            else {
                // 前に選んでいた音へ戻す。分からなければ、一覧の最初の音
                const list = systemSound.soundOptions("click").filter(o => o.id !== "none")
                const back = lastClickSound !== "" ? lastClickSound : list.length > 0 ? list[0].id : ""
                if (back !== "") systemSound.setSelectedSound("click", back)
            }
            break
        case "wifi": if (wifi.available) wifi.setEnabled(!wifi.enabled); else requested("page:network"); break
        case "clearAlarm": WarningAlarm.acknowledgeAll(); break
        case "notices": notifications.historyOpen = true; break
        case "phoneNotice": appSettings.phoneNoticePopupEnabled = !appSettings.phoneNoticePopupEnabled; break
        case "reverseAuto": reverseCamera.autoSwitch = !reverseCamera.autoSwitch; break
        case "raceMode": race.enabled = !race.enabled; break
        }
    }
    // 長押し: 詳しい設定を開く
    function openDetail(id) {
        const it = byId[id]
        if (it && it.page) requested("page:" + it.page)
    }
}
