// 機器の認識の状態の一覧(hardwareSetup.items。初期セットアップと 設定 > システム > 初期セットアップ で使う)。
// 右端の印: 使える = チェック、足りないものがある = 注意、つながっていない = 横棒。
import QtQuick
import OpenCruise

Column {
    id: root
    readonly property real unit: Theme.uiScale
    width: parent ? parent.width : implicitWidth

    Repeater {
        model: hardwareSetup.items
        Item {
            id: line
            required property var modelData
            required property int index
            readonly property color tone: modelData.state === "ok" ? Theme.ok : modelData.state === "warn" ? Theme.warn : Theme.textSecondary
            width: root.width
            height: Math.max(62 * root.unit, detail.implicitHeight + 24 * root.unit)

            MaterialIcon {
                id: icon
                anchors { left: parent.left; leftMargin: 4 * root.unit; verticalCenter: parent.verticalCenter }
                name: line.modelData.icon
                size: 32 * root.unit
                color: line.modelData.state === "none" ? Theme.textSecondary : Theme.accent
            }
            Text {
                id: title
                anchors { left: icon.right; leftMargin: 14 * root.unit; verticalCenter: parent.verticalCenter }
                width: 190 * root.unit
                font.family: Theme.fontFamily
                font.pixelSize: 24 * root.unit
                color: Theme.textPrimary
                text: line.modelData.title
            }
            Text {
                id: detail
                anchors { left: title.right; leftMargin: 10 * root.unit; right: mark.left; rightMargin: 14 * root.unit; verticalCenter: parent.verticalCenter }
                font.family: Theme.fontFamily
                font.pixelSize: 20 * root.unit
                color: line.modelData.state === "warn" ? Theme.warn : Theme.textSecondary
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
                text: line.modelData.detail
            }
            MaterialIcon {
                id: mark
                anchors { right: parent.right; rightMargin: 4 * root.unit; verticalCenter: parent.verticalCenter }
                name: line.modelData.state === "ok" ? "check_circle" : line.modelData.state === "warn" ? "warning" : "remove"
                size: 30 * root.unit
                color: line.tone
            }
            Rectangle {
                visible: line.index < hardwareSetup.items.length - 1
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                height: 1
                color: Theme.panelBorder
                opacity: 0.8
            }
        }
    }
}
