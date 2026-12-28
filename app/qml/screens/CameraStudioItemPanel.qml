// カメラ画面で選んだ物(カメラ・日時・車の値・文字・ゲージ・グラフ・G・タイマー・軌跡)の設定。CameraStudioScreen の右のパネルに出す。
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
    // 録画用のゲージなど(C++ の OverlayPainter が描く物)
    readonly property bool isValue: kind === "gauge" || kind === "graph"
    readonly property bool isPainted: isValue || kind === "gmeter" || kind === "timer" || kind === "track"
    readonly property var shapes: [{ v: "dial", t: "針" }, { v: "arc", t: "弧" }, { v: "hbar", t: "横バー" }, { v: "vbar", t: "縦バー" }, { v: "number", t: "数字" }]
    // 範囲を変える刻み(範囲の広さに合わせる)
    readonly property real rangeStep: {
        const r = item ? Math.abs((item.max || 0) - (item.min || 0)) : 100
        return r >= 3000 ? 500 : r >= 300 ? 50 : r >= 60 ? 10 : r >= 20 ? 5 : r >= 8 ? 1 : r >= 3 ? 0.5 : 0.1
    }
    property bool pickMetric: false
    readonly property string itemId: item ? item.id : ""
    onItemIdChanged: pickMetric = false
    readonly property string metricName: { const m = item ? CameraStudioFeeder.metricInfo(item.text || "speed") : null; return m ? m.title : "" }
    readonly property int rangeDec: rangeStep < 1 ? 1 : 0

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
        Column {
            width: root.width
            spacing: 8 * root.unit
            // 一覧が長いので、変えるときだけ開く
            ActionButton {
                text: (root.metricName !== "" ? root.metricName : "選ぶ") + (root.pickMetric ? "  ▲" : "  ▼")
                selected: root.pickMetric
                onClicked: root.pickMetric = !root.pickMetric
            }
            Loader {
                active: root.pickMetric && root.kind === "vehicle"
                visible: active
                width: parent.width
                sourceComponent: SettingsDeviceList {
                    width: root.width
                    model: CameraStudioFeeder.metrics.map(m => m.title + (m.unit !== "" ? "(" + m.unit + ")" : ""))
                    currentIndex: root.item ? CameraStudioFeeder.metrics.findIndex(m => m.id === (root.item.text || "speed")) : -1
                    onPicked: (i) => { root.pickMetric = false; root.edited({ text: CameraStudioFeeder.metrics[i].id }) }
                }
            }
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

    // ================================================================ ゲージ・グラフ
    SettingsRow {
        visible: root.kind === "gauge"
        label: "形"
        stacked: true
        SettingsChoice {
            maxWidth: root.width
            model: root.shapes.map(s => s.t)
            currentIndex: root.item ? root.shapes.findIndex(s => s.v === root.item.shape) : -1
            onPicked: (i) => root.edited({ shape: root.shapes[i].v })
        }
    }
    SettingsRow {
        visible: root.isValue
        label: "表示する値"
        stacked: true
        Column {
            width: root.width
            spacing: 8 * root.unit
            // 一覧が長いので、変えるときだけ開く
            ActionButton {
                text: (root.metricName !== "" ? root.metricName : "選ぶ") + (root.pickMetric ? "  ▲" : "  ▼")
                selected: root.pickMetric
                onClicked: root.pickMetric = !root.pickMetric
            }
            Loader {
                active: root.pickMetric && root.isValue
                visible: active
                width: parent.width
                sourceComponent: SettingsDeviceList {
                    width: root.width
                    model: CameraStudioFeeder.metrics.map(m => m.title + (m.unit !== "" ? "(" + m.unit + ")" : ""))
                    currentIndex: root.item ? CameraStudioFeeder.metrics.findIndex(m => m.id === root.item.text) : -1
                    onPicked: (i) => {
                        root.pickMetric = false
                        cameraStudio.clearOverlay(root.item.id)
                        root.edited(CameraStudioFeeder.itemDefaults(CameraStudioFeeder.metrics[i].id))
                    }
                }
            }
        }
    }
    SettingsRow {
        visible: root.isValue && !(root.item && root.item.shape === "number")
        label: "最小"
        WSStepper { value: root.item ? root.item.min || 0 : 0; from: -10000; to: (root.item ? root.item.max || 0 : 0) - root.rangeStep; step: root.rangeStep; decimals: root.rangeDec
                    onMoved: (v) => root.edited({ min: v }) }
    }
    SettingsRow {
        visible: root.isValue && !(root.item && root.item.shape === "number")
        label: "最大"
        WSStepper { value: root.item ? root.item.max || 0 : 0; from: (root.item ? root.item.min || 0 : 0) + root.rangeStep; to: 20000; step: root.rangeStep; decimals: root.rangeDec
                    onMoved: (v) => root.edited({ max: v }) }
    }
    SettingsRow {
        visible: root.isValue
        label: "赤くする"
        description: root.item && root.item.warnBelow ? "決めた値以下で赤にします" : "決めた値以上で赤にします"
        SettingsSwitch {
            checked: !!(root.item && root.item.warn !== null && root.item.warn !== undefined)
            onToggled: (v) => root.edited({ warn: v ? Number((root.item.min + (root.item.max - root.item.min) * (root.item.warnBelow ? 0.2 : 0.8)).toFixed(1)) : null })
        }
    }
    SettingsRow {
        visible: root.isValue && !!(root.item && root.item.warn !== null && root.item.warn !== undefined)
        label: "赤くする値"
        WSStepper { value: root.item ? root.item.warn || 0 : 0; from: -10000; to: 20000; step: root.rangeStep / (root.rangeStep >= 1 ? 5 : 1); decimals: root.rangeStep >= 5 ? 0 : 1
                    onMoved: (v) => root.edited({ warn: v }) }
    }
    SettingsRow {
        visible: root.kind === "graph"
        label: "表示する長さ"
        SettingsChoice {
            readonly property var secs: [10, 30, 60, 120]
            model: ["10 秒", "30 秒", "1 分", "2 分"]
            currentIndex: root.item ? secs.indexOf(root.item.span || 30) : -1
            onPicked: (i) => root.edited({ span: secs[i] })
        }
    }
    // ================================================================ G・タイマー・軌跡
    SettingsRow {
        visible: root.kind === "gmeter"
        label: "外側の円"
        description: "上が加速、下がブレーキ、右が右カーブです"
        SettingsChoice {
            readonly property var gs: [0.3, 0.5, 1]
            model: ["0.3 G", "0.5 G", "1 G"]
            currentIndex: root.item ? gs.indexOf(root.item.max) : -1
            onPicked: (i) => root.edited({ max: gs[i] })
        }
    }
    SettingsRow {
        visible: root.kind === "timer"
        label: "表示する時間"
        stacked: true
        SettingsChoice {
            maxWidth: root.width
            model: ["録画の経過", "ラップ"]
            currentIndex: root.item && root.item.shape === "lap" ? 1 : 0
            onPicked: (i) => root.edited({ shape: i === 1 ? "lap" : "elapsed" })
        }
    }
    SettingsNote {
        visible: root.kind === "timer" && !!root.item && root.item.shape === "lap"
        text: "録画を始めると計り始め、画面の「ラップ」ボタンか、決めた地点を通ったときに区切ります"
    }
    SettingsRow {
        visible: root.kind === "timer" && !!root.item && root.item.shape === "lap"
        label: "地点を通ったら区切る"
        description: cameraStudio.lapPointSet ? "下のボタンで決めた地点(半径 30 m)を通るたびに、自動で区切ります" : "先に、下のボタンで地点を決めてください"
        SettingsSwitch { checked: cameraStudio.lapAuto; onToggled: (v) => cameraStudio.lapAuto = v }
    }
    ActionButton {
        visible: root.kind === "timer" && !!root.item && root.item.shape === "lap"
        opacity: motion.positionAvailable ? 1 : 0.5
        text: cameraStudio.lapPointSet ? "今の位置に地点を変える" : "今の位置を地点にする"
        onClicked: {
            if (cameraStudio.setLapPointHere()) notifications.show("ラップ", "今の位置をラップの地点にしました" + (motion.positionMock ? "(ダミーの位置)" : ""), 1, "flag")
            else notifications.show("ラップ", "位置が分からないため、決められません", 2, "flag")
        }
    }
    SettingsRow {
        visible: root.kind === "track"
        label: "描く範囲"
        SettingsChoice {
            readonly property var ms: [0, 300, 1000, 5000]
            maxWidth: root.width
            model: ["全部", "300 m", "1 km", "5 km"]
            currentIndex: root.item ? ms.indexOf(root.item.span || 0) : -1
            onPicked: (i) => root.edited({ span: ms[i] })
        }
    }
    SettingsNote {
        visible: (root.kind === "track" || root.kind === "gmeter") && motion.positionMock
        text: "今はダミーの位置・舵角で動いています(センサーとの通信はまだありません)"
    }
    SettingsRow {
        visible: root.isPainted
        label: root.kind === "track" ? "今の位置の色" : "差し色"
        stacked: true
        SettingsColorPalette {
            width: root.width
            swatchSize: 44
            showCheck: true
            options: [{ label: "橙", value: "#ff8a00" }, { label: "水色", value: "#29b6f6" }, { label: "緑", value: "#4cd964" }, { label: "黄", value: "#ffd60a" },
                      { label: "桃", value: "#ff5ca8" }, { label: "紫", value: "#b388ff" }, { label: "白", value: "#ffffff" }].concat(root.myPalette)
            selectedValue: root.item ? String(root.item.accent || "#ff8a00").toLowerCase() : ""
            onPicked: (v) => root.edited({ accent: v })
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
        visible: root.isText || root.isPainted
        label: root.kind === "track" ? "線の色" : root.isPainted ? "数字の色" : "文字の色"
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
        visible: root.isText || root.isPainted
        label: "背景を付ける"
        description: "後ろに半透明の黒を敷いて読みやすくします"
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
