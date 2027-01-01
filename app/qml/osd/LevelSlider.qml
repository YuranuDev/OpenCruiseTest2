// 縦の大きなスライダー(音量・明るさ)。上に今の値、下に名前。どこを押しても、その高さの値になる。
//   LevelSlider { label: "音量"; icon: "volume_up"; value: audioSettings.masterVolume; onMoved: (v) => audioSettings.masterVolume = v }
import QtQuick
import OpenCruise

Item {
    id: root
    property string label: ""
    property string icon: ""
    property int value: 0
    property int from: 0
    signal moved(int value)
    signal released()
    readonly property real u: Theme.uiScale
    readonly property real frac: Math.max(0, Math.min(1, (value - from) / Math.max(1, 100 - from)))

    Text {
        id: valueText
        anchors { top: parent.top; horizontalCenter: parent.horizontalCenter }
        font.family: Theme.numberFontFamily; font.pixelSize: 26 * root.u; font.bold: true
        color: Theme.textPrimary
        text: root.value
    }
    Rectangle {
        id: track
        anchors { top: valueText.bottom; topMargin: 6 * root.u; bottom: nameText.top; bottomMargin: 6 * root.u; horizontalCenter: parent.horizontalCenter }
        width: Math.min(parent.width, 96 * root.u)
        radius: Math.min(24 * root.u, width / 2)
        color: Theme.mix(Theme.panelBorder, Theme.panel, 0.3)
        border.width: mouse.pressed ? 2 : 0
        border.color: Theme.accent
        // 塗り: 角丸の中に収めるため、下から高さだけ見せる
        Item {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: track.height * root.frac
            clip: true
            Rectangle {
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                height: track.height
                radius: track.radius
                color: Theme.accent
            }
        }
        MaterialIcon {
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 14 * root.u }
            name: root.icon
            size: 38 * root.u
            color: root.frac * track.height > 40 * root.u ? "#ffffff" : Theme.textSecondary
        }
        MouseArea {
            id: mouse
            anchors { fill: parent; margins: -8 * root.u }
            preventStealing: true
            function apply(y) {
                const f = 1 - Math.max(0, Math.min(1, (y - 8 * root.u) / track.height))
                const v = Math.round(root.from + f * (100 - root.from))
                if (v !== root.value) root.moved(v)
            }
            onPressed: (m) => apply(m.y)
            onPositionChanged: (m) => { if (pressed) apply(m.y) }
            onReleased: root.released()
        }
    }
    Text {
        id: nameText
        anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter }
        font.family: Theme.fontFamily; font.pixelSize: 18 * root.u; font.bold: true
        color: Theme.textPrimary
        text: root.label
    }
}
