// 通知履歴を開く丸いベルボタン。未読の通知があるときは、右上に赤丸を付ける。
// 押すと通知履歴パネル(NotificationHistoryPanel)を開閉する。size でボタンの直径を指定する。
// 注意・警告の状態(AlertRules)が出ている間は、ベルの左にマークを付ける: 警告 = 赤、注意 = オレンジ(両方あれば両方)。
//   押すと開くパネルのいちばん上に、いま出ている注意・警告の内容が並ぶ。
// 2 つ以上あるときは、マークに数を付ける。直るとマークは消える(通知を読んだか・消したかには関係しない)。
import QtQuick
import OpenCruise

Row {
    id: root
    property real size: 52
    readonly property bool active: mouse.pressed || notifications.historyOpen
    spacing: Math.round(size * 0.12)

    // 注意・警告のマーク(三角の「!」と、2 つ以上のときの数)
    component AlertMark: Item {
        id: mark
        property int count: 0
        property color color: Theme.warn
        visible: count > 0
        width: Math.round(root.size * 0.8); height: root.size
        MaterialIcon {
            anchors.centerIn: parent
            name: "warning"
            size: Math.round(root.size * 0.78)
            color: mark.color
        }
        Rectangle {
            visible: mark.count > 1
            width: Math.max(height, countText.implicitWidth + height * 0.45); height: Math.round(root.size * 0.36)
            radius: height / 2
            x: parent.width - width * 0.72; y: Math.round(root.size * 0.02)
            color: mark.color
            border.width: 2
            border.color: Theme.background
            Text {
                id: countText
                anchors.centerIn: parent
                font.family: Theme.fontFamily
                font.pixelSize: Math.round(parent.height * 0.66)
                font.bold: true
                color: Theme.background
                text: mark.count > 9 ? "9+" : mark.count
            }
        }
        MouseArea { anchors.fill: parent; onClicked: notifications.historyOpen = !notifications.historyOpen }
    }
    AlertMark { count: AlertRules.activeWarnings; color: Theme.error }
    AlertMark { count: AlertRules.activeCautions; color: Theme.warn }

    Rectangle {
        width: root.size
        height: root.size
        radius: root.size / 2
        color: root.active ? Theme.accent : Theme.panel
        border.color: Theme.panelBorder
        border.width: 1

        MaterialIcon {
            anchors.centerIn: parent
            name: "notifications"
            size: Math.round(root.size * 0.55)
            color: Theme.textPrimary
        }

        // 未読の赤丸(円周の右上 45° の位置)
        Rectangle {
            readonly property real d: Math.round(root.size * 0.3)
            visible: notifications.history.unreadCount > 0
            width: d
            height: d
            radius: d / 2
            x: root.size * 0.854 - d / 2
            y: root.size * 0.146 - d / 2
            color: Theme.error
            border.width: 2
            border.color: Theme.background
        }

        MouseArea {
            id: mouse
            anchors.fill: parent
            onClicked: notifications.historyOpen = !notifications.historyOpen
        }
    }
}
