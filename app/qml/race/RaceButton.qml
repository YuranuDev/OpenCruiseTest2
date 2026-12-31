// レース画面のボタン(アイコン + 文字)。
import QtQuick
import OpenCruise

Panel {
    id: root
    property string icon: ""
    property string text: ""
    property bool selected: false
    property bool dimmed: false
    property color tone: Theme.accent
    property bool filled: false        // 塗りつぶし(主な操作)
    signal clicked()
    readonly property real u: Theme.uiScale

    width: row.width + 36 * u
    height: 58 * u
    radius: Theme.radius
    opacity: dimmed ? 0.45 : 1
    tint: tone
    tintAmount: filled ? (mouse.pressed ? 0.75 : 1) : mouse.pressed ? 0.4 : selected ? 0.22 : 0
    border.color: selected || mouse.pressed ? tone : Theme.panelBorder
    border.width: selected ? 2 : 1
    readonly property color ink: filled ? "#ffffff" : Theme.textPrimary

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 8 * root.u
        MaterialIcon { visible: root.icon !== ""; anchors.verticalCenter: parent.verticalCenter; name: root.icon; size: 28 * root.u; color: root.filled ? root.ink : root.tone }
        Text { visible: root.text !== ""; anchors.verticalCenter: parent.verticalCenter; font.family: Theme.fontFamily; font.pixelSize: 21 * root.u; font.bold: true; color: root.ink; text: root.text }
    }
    MouseArea { id: mouse; anchors.fill: parent; onClicked: root.clicked() }
}
