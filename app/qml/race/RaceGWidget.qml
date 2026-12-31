// 加速計測の「G メーター」: レース画面の丸い G の図(RaceGBall)をウィジェットにしたもの。
import QtQuick
import OpenCruise

WidgetBase {
    id: root
    readonly property real m: root.innerMargin
    Row {
        id: head
        visible: root.titleVisible
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: root.m }
        height: visible ? root.titleBarHeight : 0
        spacing: 6
        MaterialIcon { anchors.verticalCenter: parent.verticalCenter; name: "my_location"; size: root.titleBarHeight; color: Theme.accent }
        Text { anchors.verticalCenter: parent.verticalCenter; font.family: Theme.fontFamily; font.pixelSize: root.titleFontSize; font.bold: true; color: Theme.textSecondary; text: root.titleText("G") }
    }
    RaceGBall { max: root.config.maxG || 1; anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom; margins: root.m; topMargin: 4 } }
}
