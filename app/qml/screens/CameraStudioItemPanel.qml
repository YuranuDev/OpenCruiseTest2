// カメラ画面で選んだ物(カメラ・日時・車の値・文字)の設定。CameraStudioScreen の右のパネルに出す。
// 変えた値は edited({ キー: 値 }) で返す(シーンの書き換えと保存は CameraStudioScreen)。
import QtQuick
import OpenCruise

Column {
    id: root
    property var item: null
    signal edited(var changes)
    signal removeRequested()
    signal raiseRequested(int dir)
    signal fullRequested()

    readonly property real unit: Theme.uiScale
    width: parent ? parent.width : implicitWidth
    spacing: 4 * unit

    readonly property string kind: item ? item.kind : ""
    readonly property bool isText: kind === "datetime" || kind === "vehicle" || kind === "text"

    // ---- カメラ ----
    readonly property var devices: cameraStudio.devices
    readonly property int deviceIndex: {
        if (!item || !item.deviceId) return 0
        for (let i = 0; i < devices.length; ++i) if (devices[i].id === item.deviceId) return i + 1
        return -1
    }
    readonly property var device: {
        if (!item) return null
        if (!item.deviceId) return devices.length > 0 ? devices[0] : null
        for (const d of devices) if (d.id === item.deviceId) return d
        return null
    }
    readonly property var formats: device ? device.formats : []
    readonly property int formatIndex: {
        if (!item || !(item.camWidth > 0)) return 0
        for (let i = 0; i < formats.length; ++i)
            if (formats[i].width === item.camWidth && formats[i].height === item.camHeight && formats[i].fps === item.camFps) return i + 1
        return -1
    }

    // ---- 日時の書式 ----
    readonly property var dateFormats: [
        { label: "2026/12/16 15:20:05", value: "yyyy/MM/dd HH:mm:ss" },
        { label: "2026/12/16 15:20", value: "yyyy/MM/dd HH:mm" },
        { label: "15:20:05", value: "HH:mm:ss" },
        { label: "2026/12/16", value: "yyyy/MM/dd" },
        { label: "12/16(水)15:20", value: "MM/dd(ddd)HH:mm" }
    ]
    readonly property var textColors: [
        { label: "白", value: "#ffffff" }, { label: "黄", value: "#ffeb3b" }, { label: "橙", value: "#ff9800" },
        { label: "赤", value: "#f44336" }, { label: "緑", value: "#4caf50" }, { label: "水色", value: "#4dd0e1" },
        { label: "黒", value: "#000000" }
    ]
    readonly property var myPalette: {
        try {
            const list = widgetStore.paletteJson !== "" ? JSON.parse(widgetStore.paletteJson) : []
            return Array.isArray(list) ? list.map(c => ({ label: "マイ", value: String(c).toLowerCase() })) : []
        } catch (e) { return [] }
    }
    property bool customColor: false

    function stateText(s) {
        return s === "active" ? "映っています" : s === "starting" ? "起動中" : s === "missing" ? "見つかりません"
             : s === "error" ? "開けません(バックカメラと同じ機器は同時に使えません)" : "止まっています"
    }

    // ================================================================ カメラ
    SettingsRow {
        visible: root.kind === "camera"
        label: "カメラ"
        description: "「自動」は最初に見つかったカメラです"
        stacked: true
        SettingsDeviceList {
            width: root.width
            model: ["自動"].concat(root.devices.map(d => d.name))
            currentIndex: root.deviceIndex
            onPicked: (i) => root.edited({ deviceId: i === 0 ? "" : root.devices[i - 1].id, camWidth: 0, camHeight: 0, camFps: 0 })
        }
    }
    SettingsNote {
        visible: root.kind === "camera" && root.devices.length === 0
        text: "カメラが見つかりません。キャプチャーボード・USB カメラをつなぐと出ます"
    }
    SettingsInfoRow {
        visible: root.kind === "camera"
        label: "状態"
        value: root.item ? root.stateText(cameraStudio.cameraStates[root.item.deviceId || ""] || "off") : ""
    }
    SettingsRow {
        visible: root.kind === "camera" && root.formats.length > 0
        label: "カメラの解像度・fps"
        description: "カメラから受け取る形式。「自動」は 1280×720 以下でいちばん大きいもの。同じカメラを 2 つ置いたときは、上の物の形式を使います"
        stacked: true
        SettingsDeviceList {
            width: root.width
            model: ["自動"].concat(root.formats.map(f => f.label))
            currentIndex: root.formatIndex
            onPicked: (i) => root.edited(i === 0 ? { camWidth: 0, camHeight: 0, camFps: 0 }
                                                 : { camWidth: root.formats[i - 1].width, camHeight: root.formats[i - 1].height, camFps: root.formats[i - 1].fps })
        }
    }
    SettingsRow {
        visible: root.kind === "camera"
        label: "映し方"
        stacked: true
        SettingsChoice {
            model: ["枠を埋める", "全体を表示"]
            currentIndex: root.item && root.item.fill === false ? 1 : 0
            onPicked: (i) => root.edited({ fill: i === 0 })
        }
    }
    SettingsRow {
        visible: root.kind === "camera"
        label: "左右反転"
        SettingsSwitch {
            checked: !!(root.item && root.item.mirror)
            onToggled: (v) => root.edited({ mirror: v })
        }
    }

    // ================================================================ 日時
    SettingsRow {
        visible: root.kind === "datetime"
        label: "書式"
        stacked: true
        SettingsDeviceList {
            width: root.width
            model: root.dateFormats.map(f => f.label)
            currentIndex: root.item ? root.dateFormats.findIndex(f => f.value === (root.item.text || "yyyy/MM/dd HH:mm:ss")) : -1
            onPicked: (i) => root.edited({ text: root.dateFormats[i].value })
        }
    }

    // ================================================================ 車の値
    SettingsRow {
        visible: root.kind === "vehicle"
        label: "表示する値"
        stacked: true
        SettingsDeviceList {
            width: root.width
            model: CameraStudioFeeder.metrics.map(m => m.title + (m.unit !== "" ? "(" + m.unit + ")" : ""))
            currentIndex: root.item ? CameraStudioFeeder.metrics.findIndex(m => m.id === (root.item.text || "speed")) : -1
            onPicked: (i) => root.edited({ text: CameraStudioFeeder.metrics[i].id })
        }
    }
    SettingsRow {
        visible: root.kind === "vehicle"
        label: "項目名を付ける"
        description: "例「速度 42 km/h」。オフなら「42 km/h」"
        SettingsSwitch {
            checked: !(root.item && root.item.showLabel === false)
            onToggled: (v) => root.edited({ showLabel: v })
        }
    }

    // ================================================================ 文字
    SettingsRow {
        visible: root.kind === "text"
        label: "文字"
        stacked: true
        WSTextField {
            width: root.width
            maxLength: 60
            placeholder: "表示する文字"
            text: root.item && root.kind === "text" ? (root.item.text || "") : ""
            onEdited: (t) => root.edited({ text: t })
        }
    }

    // ================================================================ 文字の共通
    SettingsRow {
        visible: root.isText
        label: "文字の色"
        stacked: true
        Column {
            width: root.width
            spacing: 8 * root.unit
            SettingsColorPalette {
                width: parent.width
                swatchSize: 44
                showCheck: true
                options: root.textColors.concat(root.myPalette)
                selectedValue: root.item ? String(root.item.color || "#ffffff").toLowerCase() : ""
                onPicked: (v) => root.edited({ color: v })
            }
            ActionButton {
                text: root.customColor ? "カスタム色を閉じる" : "カスタム色…"
                selected: root.customColor
                onClicked: root.customColor = !root.customColor
            }
            SettingsColorPicker {
                visible: root.customColor
                width: Math.min(parent.width, implicitWidth)
                minValue: 0
                color: root.item ? String(root.item.color || "#ffffff") : "#ffffff"
                onPicked: (c) => root.edited({ color: c })
            }
        }
    }
    SettingsRow {
        visible: root.isText
        label: "寄せ"
        stacked: true
        SettingsChoice {
            model: ["左", "中央", "右"]
            currentIndex: root.item ? (root.item.align || 0) : 0
            onPicked: (i) => root.edited({ align: i })
        }
    }
    SettingsRow {
        visible: root.isText
        label: "背景を付ける"
        description: "文字の後ろに半透明の黒を敷いて読みやすくします"
        SettingsSwitch {
            checked: !(root.item && root.item.background === false)
            onToggled: (v) => root.edited({ background: v })
        }
    }

    // ================================================================ 共通
    SettingsRow {
        label: "重なり・削除"
        stacked: true
        Flow {
            width: root.width
            spacing: 10 * root.unit
            ActionButton { text: "前へ"; onClicked: root.raiseRequested(1) }
            ActionButton { text: "後ろへ"; onClicked: root.raiseRequested(-1) }
            ActionButton { visible: root.kind === "camera"; text: "全画面にする"; onClicked: root.fullRequested() }
            ActionButton { text: "削除"; onClicked: root.removeRequested() }
        }
    }
}
