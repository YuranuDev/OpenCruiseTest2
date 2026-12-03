// PC 統計ウィジェット: 本機(車載 PC)の CPU / GPU / メモリの状態を、名前・数値・細いバーで縦に並べる。
// 値は C++ の SystemStats(context property `systemStats`。1 秒ごとに更新)から読む。
// config.items: 表示する項目の id の並び(WidgetRegistry.pcStatMetrics の id)/ config.showBars: バーを出すか。
// 取れない項目(GPU が見つからない・温度センサーが無いなど)は「--」。使用率・温度は高いほど accent → warn → error の色になる。
import QtQuick
import OpenCruise

WidgetBase {
    id: root

    readonly property var items: {
        const want = Array.isArray(config.items) ? config.items : []
        return WidgetRegistry.pcStatMetrics.map(m => m.id).filter(id => want.indexOf(id) >= 0)   // 並びは常に定義の順
    }
    readonly property bool showBars: config.showBars !== false
    readonly property real m: root.innerMargin

    // 項目ごとの表示内容を作る。has: 値が取れているか / text・unit: 数値と単位 / pct: バーの長さ(0〜100。-1 ならバー無し) / level: 0=通常 1=注意 2=警告
    // systemStats の値を読むので、値が変わるたびに束縛が評価し直される
    function infoOf(id) {
        const s = systemStats
        function pctInfo(v, warn, err) {
            return { has: v >= 0, text: String(v), unit: "%", pct: v, level: v >= err ? 2 : v >= warn ? 1 : 0 }
        }
        function tempInfo(c) {
            return { has: c >= 0, text: String(c), unit: "℃", pct: c, level: c >= 90 ? 2 : c >= 80 ? 1 : 0 }
        }
        function freqInfo(mhz) {
            return { has: mhz >= 0, text: mhz >= 1000 ? (mhz / 1000).toFixed(2) : String(mhz), unit: mhz >= 1000 ? "GHz" : "MHz", pct: -1, level: 0 }
        }
        const gpuOk = s.gpuSource !== ""
        const none = { has: false, text: "--", unit: "", pct: -1, level: 0 }
        switch (id) {
        case "cpu":     return pctInfo(s.cpuPercent, 70, 90)
        case "cpuTemp": return tempInfo(s.cpuTempC)
        case "cpuFreq": return freqInfo(s.cpuFreqMHz)
        case "gpu":     return gpuOk ? pctInfo(s.gpuPercent, 70, 90) : none
        case "gpuTemp": return gpuOk ? tempInfo(s.gpuTempC) : none
        case "gpuFreq": return gpuOk ? freqInfo(s.gpuFreqMHz) : none
        case "mem":     return pctInfo(s.memPercent, 70, 90)
        case "memUsed": return s.memTotalMB > 0
                               ? { has: true, text: (s.memUsedMB / 1024).toFixed(1) + " / " + (s.memTotalMB / 1024).toFixed(1), unit: "GB",
                                   pct: s.memPercent, level: s.memPercent >= 90 ? 2 : s.memPercent >= 70 ? 1 : 0 }
                               : none
        }
        return none
    }

    Text {
        visible: root.items.length === 0
        anchors.centerIn: parent
        width: parent.width - 2 * root.m
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        font.family: Theme.fontFamily
        font.pixelSize: root.bodyFontSize
        color: Theme.textSecondary
        text: "設定で表示する項目を選んでください"
    }

    Column {
        id: rows
        anchors { fill: parent; margins: root.m }
        readonly property real rowH: height / Math.max(1, root.items.length)
        Repeater {
            model: root.items
            Item {
                id: row
                required property string modelData
                required property int index
                width: rows.width
                height: rows.rowH
                readonly property var meta: WidgetRegistry.pcStatMeta(modelData)
                readonly property var info: root.infoOf(modelData)
                readonly property bool hasBar: root.showBars && info.pct >= 0
                readonly property color stateColor: info.level === 2 ? Theme.error : info.level === 1 ? Theme.warn : Theme.accent
                readonly property real barH: Math.max(4, Math.min(12, height * 0.14))

                // 名前と数値の行(バーが無い項目は、行いっぱいを使う)
                Item {
                    id: line
                    anchors { left: parent.left; right: parent.right; top: parent.top }
                    anchors.bottom: row.hasBar ? bar.top : parent.bottom
                    anchors.bottomMargin: row.hasBar ? Math.max(2, row.height * 0.05) : 0
                    MaterialIcon {
                        id: icon
                        anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                        name: row.meta.icon
                        size: Math.min(line.height * 0.7, root.bodyFontSize * 1.2)
                        color: row.info.level > 0 ? row.stateColor : Theme.textSecondary
                    }
                    Text {
                        anchors { left: icon.right; leftMargin: 6; verticalCenter: parent.verticalCenter; right: value.left; rightMargin: 6 }
                        font.family: Theme.fontFamily
                        font.pixelSize: Math.max(11, Math.min(line.height * 0.45, root.bodyFontSize))
                        color: row.info.level > 0 ? row.stateColor : Theme.textSecondary
                        elide: Text.ElideRight
                        text: row.meta.title
                    }
                    NumberText {
                        id: value
                        anchors { right: unit.left; rightMargin: 4; top: parent.top; bottom: parent.bottom }
                        width: Math.min(parent.width * 0.55, implicitWidth)
                        horizontalAlignment: Text.AlignRight
                        bold: true
                        italic: Theme.numberItalic
                        pixelSize: Math.max(12, Math.round(line.height * 0.82))
                        fit: true
                        color: row.info.level > 0 ? row.stateColor : Theme.textPrimary
                        text: row.info.has ? row.info.text : "--"
                    }
                    Text {
                        id: unit
                        anchors { right: parent.right; baseline: value.baseline }
                        font.family: Theme.fontFamily
                        font.pixelSize: Math.max(10, Math.round(line.height * 0.3))
                        color: Theme.textSecondary
                        text: row.info.has ? row.info.unit : ""
                    }
                }
                Rectangle {
                    id: bar
                    visible: row.hasBar
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom; bottomMargin: Math.max(2, row.height * 0.1) }
                    height: row.barH
                    radius: height / 2
                    color: Theme.mix(Theme.panel, Theme.textSecondary, 0.22)
                    Rectangle {
                        height: parent.height
                        radius: height / 2
                        color: row.stateColor
                        width: row.info.has ? Math.max(height, parent.width * Math.max(0, Math.min(1, row.info.pct / 100))) : 0
                        Behavior on width { enabled: root.onScreen; NumberAnimation { duration: 400; easing.type: Easing.OutCubic } }
                    }
                }
            }
        }
    }
}
