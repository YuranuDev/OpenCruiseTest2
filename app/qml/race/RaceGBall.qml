// G の丸い図。上 = 加速、下 = ブレーキ、右 = 右カーブ(録画の G メーターと同じ向き)。外側の円が max [G]。
import QtQuick
import OpenCruise

Item {
    id: root
    property real max: 1
    property color lineColor: Theme.panelBorder
    property color textColor: Theme.textSecondary
    readonly property bool ok: motion.speedAvailable
    readonly property bool hasSide: motion.yawAvailable || motion.steerAvailable   // 横 G が分かるか(ジャイロか舵角が要る)
    readonly property real side: Math.min(width, height - label.height)
    readonly property real size: Math.hypot(motion.longG, motion.latG)

    Item {
        id: dial
        width: root.side
        height: root.side
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.max(0, (parent.height - label.height - height) / 2)
        Repeater {
            model: [1, 0.5]
            Rectangle {
                required property real modelData
                anchors.centerIn: parent
                width: dial.width * modelData; height: width; radius: width / 2
                color: "transparent"
                border.width: modelData === 1 ? 2 : 1
                border.color: root.lineColor
            }
        }
        Rectangle { anchors.centerIn: parent; width: parent.width; height: 1; color: root.lineColor }
        Rectangle { anchors.centerIn: parent; width: 1; height: parent.height; color: root.lineColor }
        Rectangle {
            readonly property real k: Math.min(1, root.max / Math.max(0.001, root.size)) / root.max   // 円の外へは出さない
            property real gx: root.ok ? motion.latG * k : 0
            property real gy: root.ok ? motion.longG * k : 0
            Behavior on gx { NumberAnimation { duration: 110 } }
            Behavior on gy { NumberAnimation { duration: 110 } }
            width: Math.max(10, dial.width * 0.13); height: width; radius: width / 2
            x: dial.width / 2 + gx * (dial.width - width) / 2 - width / 2
            y: dial.height / 2 - gy * (dial.height - height) / 2 - height / 2
            color: Theme.accent
        }
    }
    Text {
        id: label
        anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter }
        font.family: Theme.numberFontFamily
        font.pixelSize: Math.max(11, Math.round(Math.min(root.height * 0.13, root.width * 0.15)))
        font.bold: true
        color: root.textColor
        text: root.ok ? (root.hasSide ? "" : "前後 ") + root.size.toFixed(2) + " G" : "-- G"
    }
}
