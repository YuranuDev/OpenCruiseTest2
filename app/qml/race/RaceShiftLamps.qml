// シフトライト: 回転数が上がるにつれて外側から内側へ点き、全部点いたら点滅する(レース車のステアリングと同じ並び)。
// 点き始めと全部点く回転数は、設定 > カメラ・レース > レースモード(race.shiftFrom / shiftTo)。
import QtQuick
import OpenCruise

Row {
    id: root
    readonly property int count: 15
    readonly property real rpm: VehicleSignals.has("rpm") ? VehicleSignals.value("rpm") : 0
    // 点いている組の数(1 組 = 左右の 2 個。真ん中は 1 個)
    readonly property int pairs: (count + 1) / 2
    readonly property int lit: rpm < race.shiftFrom ? 0 : Math.min(pairs, 1 + Math.floor((rpm - race.shiftFrom) / Math.max(1, race.shiftTo - race.shiftFrom) * (pairs - 1)))
    readonly property bool full: rpm >= race.shiftTo
    property bool blinkOn: true
    spacing: width * 0.008

    Timer { running: root.full && root.visible; interval: 70; repeat: true; onTriggered: root.blinkOn = !root.blinkOn; onRunningChanged: root.blinkOn = true }
    Repeater {
        model: root.count
        Rectangle {
            required property int index
            readonly property int order: Math.min(index, root.count - 1 - index)   // 外側から 0, 1, 2 …
            readonly property color on: order < 3 ? "#3ddc84" : order < 6 ? "#ff5c5c" : "#5aa9ff"
            width: (root.width - root.spacing * (root.count - 1)) / root.count
            height: root.height
            radius: height / 2
            color: order < root.lit && (!root.full || root.blinkOn) ? (root.full ? "#5aa9ff" : on) : Theme.mix(Theme.panelBorder, Theme.background, 0.35)
        }
    }
}
