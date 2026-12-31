// 加速計測の「通過タイム」: 途中の速さ(20・40・60 km/h など)・距離を、何秒で通ったか。右に、最速のときとの差。
import QtQuick
import OpenCruise
import "RaceText.js" as Txt

WidgetBase {
    id: root
    readonly property real m: root.innerMargin
    readonly property bool showBest: config.showBest !== false
    RaceRangeData { id: d; active: root.onScreen; wantSplits: true }

    Row {
        id: head
        visible: root.titleVisible
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: root.m }
        height: visible ? root.titleBarHeight : 0
        spacing: 6
        MaterialIcon { anchors.verticalCenter: parent.verticalCenter; name: "format_list_numbered"; size: root.titleBarHeight; color: Theme.accent }
        Text { anchors.verticalCenter: parent.verticalCenter; font.family: Theme.fontFamily; font.pixelSize: root.titleFontSize; font.bold: true; color: Theme.textSecondary; text: root.titleText("通過タイム") }
    }
    Column {
        id: rows
        anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom; margins: root.m; topMargin: root.m * 0.5 }
        readonly property real rowH: height / Math.max(1, d.splits.length)
        readonly property real fs: Math.max(11, Math.min(rowH * 0.62, width * (root.showBest ? 0.085 : 0.12)))
        // 今、向かっている区切り(まだ通っていない最初のもの)
        readonly property int next: { if (!d.live.running) return -1; for (let i = 0; i < d.splits.length; ++i) if (d.splits[i].time < 0) return i; return -1 }
        Repeater {
            model: d.splits.length
            Item {
                id: row
                required property int index
                readonly property var s: d.splits[index] || ({ level: 0, time: -1, best: -1 })
                readonly property real diff: s.time >= 0 && s.best >= 0 ? Txt.shown(s.time) - Txt.shown(s.best) : NaN
                width: rows.width
                height: rows.rowH
                Rectangle { anchors.fill: parent; radius: 5 * Theme.uiScale; color: Theme.accent; opacity: rows.next === row.index ? 0.14 : 0 }
                Text {
                    anchors { left: parent.left; leftMargin: 4; verticalCenter: parent.verticalCenter }
                    font.family: Theme.numberFontFamily; font.pixelSize: rows.fs * 0.92; color: Theme.textSecondary
                    text: Math.round(row.s.level) + (d.range && d.range.distance ? " m" : "")
                }
                NumberText {
                    anchors { right: parent.right; rightMargin: root.showBest ? parent.width * 0.33 : 4; verticalCenter: parent.verticalCenter }
                    width: implicitWidth; height: implicitHeight
                    bold: true; pixelSize: rows.fs * 1.08
                    // 通る前は、最速のときの値を薄く出しておく
                    color: row.s.time >= 0 ? Theme.textPrimary : Theme.mix(Theme.textSecondary, Theme.panel, 0.45)
                    text: Txt.sec(row.s.time >= 0 ? row.s.time : row.s.best)
                }
                NumberText {
                    visible: root.showBest
                    anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
                    width: implicitWidth; height: implicitHeight
                    pixelSize: rows.fs * 0.92
                    color: isNaN(row.diff) || Math.abs(row.diff) < 0.005 ? Theme.textSecondary : row.diff < 0 ? Theme.ok : Theme.error
                    text: isNaN(row.diff) ? "" : Txt.diff(row.diff)
                }
                Rectangle { visible: row.index < d.splits.length - 1; anchors { left: parent.left; right: parent.right; bottom: parent.bottom } height: 1; color: Theme.panelBorder; opacity: 0.7 }
            }
        }
    }
}
