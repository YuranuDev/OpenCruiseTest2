// 加速計測の「最速との差」: 同じ速さ(距離の条件なら、同じ距離)に届いた時点で、最速のときより何秒速いか・遅いか。
import QtQuick
import OpenCruise

WidgetBase {
    id: root
    readonly property real m: root.innerMargin
    RaceRangeData { id: d; active: root.onScreen }
    Row {
        id: head
        visible: root.titleVisible
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: root.m }
        height: visible ? root.titleBarHeight : 0
        spacing: 6
        MaterialIcon { anchors.verticalCenter: parent.verticalCenter; name: "mdi:plus-minus-variant"; size: root.titleBarHeight; color: Theme.accent }
        Text { anchors.verticalCenter: parent.verticalCenter; font.family: Theme.fontFamily; font.pixelSize: root.titleFontSize; font.bold: true; color: Theme.textSecondary; text: root.titleText("最速との差") }
    }
    RaceDelta {
        anchors { left: parent.left; right: parent.right; margins: root.m * 1.4 }
        y: head.y + head.height + (parent.height - head.y - head.height - height) / 2
        height: Math.min(parent.height - head.y - head.height - root.m, width * 0.42)
        range: root.config.range || 1
        has: d.live.hasDelta
        value: d.live.delta
    }
}
