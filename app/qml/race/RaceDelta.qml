// ベストの周との差。真ん中から、速ければ緑が左へ、遅ければ赤が右へ伸びる(端が ±range 秒)。
import QtQuick
import OpenCruise
import "RaceText.js" as Txt

Item {
    id: root
    property real range: 2
    // 出す値(既定はラップの差。加速計測では、最速の記録との差を渡す)
    property bool has: race.hasDelta
    property real value: race.delta
    property bool onVideo: false   // 映像の上に重ねるとき(昼夜に関係なく、明るい色にする)
    property color textColor: Theme.textPrimary
    property color trackColor: Theme.mix(Theme.panelBorder, Theme.panel, 0.3)
    readonly property bool faster: value < 0
    readonly property color tone: !has || Math.abs(value) < 0.005 ? (onVideo ? "#c5cad3" : Theme.textSecondary) : faster ? (onVideo ? "#4ee898" : Theme.ok) : (onVideo ? "#ff7b7b" : Theme.error)

    Rectangle {
        id: track
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: Math.max(8, root.height * 0.26)
        radius: height / 2
        color: root.trackColor
        Rectangle {
            readonly property real len: root.has ? Math.min(1, Math.abs(root.value) / root.range) * track.width / 2 : 0
            x: root.faster ? track.width / 2 - len : track.width / 2
            width: len
            height: parent.height
            radius: Math.min(height / 2, width / 2)
            color: root.tone
        }
        Rectangle { anchors.centerIn: parent; width: 3; height: parent.height * 1.6; radius: 1; color: root.textColor }
    }
    NumberText {
        anchors { left: parent.left; right: parent.right; top: parent.top; bottom: track.top; bottomMargin: root.height * 0.06 }
        horizontalAlignment: Text.AlignHCenter
        bold: true
        fit: true
        pixelSize: 200
        color: root.tone
        text: root.has ? Txt.diff(root.value) : "−.−−"
    }
}
