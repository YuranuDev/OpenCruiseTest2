// 走行中の安全装置の覆い。止めている間、置いた範囲を覆ってタッチを受け止め、訳を出す(停車すると消えて、続きから使える)。
import QtQuick
import OpenCruise

Rectangle {
    id: root
    visible: DrivingLock.locked
    color: Qt.rgba(Theme.background.r, Theme.background.g, Theme.background.b, 0.94)
    MouseArea { anchors.fill: parent }
    Column {
        anchors.centerIn: parent
        spacing: 12 * Theme.uiScale
        MaterialIcon { anchors.horizontalCenter: parent.horizontalCenter; name: "directions_car"; size: 72 * Theme.uiScale; color: Theme.warn }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            font.family: Theme.fontFamily; font.pixelSize: 28 * Theme.uiScale; font.bold: true
            color: Theme.textPrimary
            text: "走行中は使えません"
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            font.family: Theme.fontFamily; font.pixelSize: 19 * Theme.uiScale
            color: Theme.textSecondary
            text: "停車すると、続きから使えます"
        }
    }
}
