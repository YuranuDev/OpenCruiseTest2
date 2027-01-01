// QuickActions の項目 1 つのタイル(クイックパネル・設定の最初の画面)。オンなら青く光る。押すと動き、長押しで詳しい設定。
import QtQuick
import OpenCruise

Panel {
    id: root
    property string actionId: ""
    signal ran()          // 押した(クイックパネルが、画面を移る項目のときに閉じる)
    signal detailOpened()
    readonly property real u: Theme.uiScale
    readonly property var item: QuickActions.find(actionId) || ({ title: "", icon: "" })
    readonly property var st: actionId !== "" ? QuickActions.stateOf(actionId) : ({ text: "" })
    readonly property color tone: st.alert === true ? Theme.error : Theme.accent
    readonly property bool on: st.on === true || st.alert === true

    radius: Theme.radius + 6
    tint: tone
    tintAmount: mouse.pressed ? 0.35 : on ? 0.15 : 0
    border.width: on || mouse.pressed ? 2 : 1
    border.color: on || mouse.pressed ? tone : Theme.panelBorder
    opacity: st.off === true ? 0.55 : 1
    scale: mouse.pressed ? 0.97 : 1
    Behavior on scale { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }

    MaterialIcon {
        id: icon
        x: 14 * root.u; y: Math.min(14 * root.u, root.height * 0.1)
        name: root.st.icon || root.item.icon
        size: Math.min(36 * root.u, root.height * 0.36)
        color: root.on ? root.tone : Theme.textSecondary
    }
    Rectangle {
        visible: root.st.dot === true
        anchors { right: parent.right; top: parent.top; margins: 14 * root.u }
        width: 13 * root.u; height: width; radius: width / 2
        color: Theme.warn
    }
    Column {
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 12 * root.u; leftMargin: 14 * root.u; bottomMargin: Math.min(10 * root.u, root.height * 0.07) }
        Text {
            width: parent.width
            elide: Text.ElideRight
            fontSizeMode: Text.HorizontalFit; minimumPixelSize: 10
            font.family: Theme.fontFamily; font.bold: true
            font.pixelSize: Math.min(20 * root.u, root.height * 0.19)
            color: Theme.textPrimary
            text: root.item.title
        }
        Text {
            visible: text !== ""
            width: parent.width
            elide: Text.ElideRight
            font.family: Theme.fontFamily
            font.pixelSize: Math.min(16 * root.u, root.height * 0.15)
            color: root.st.alert === true ? Theme.error : Theme.textSecondary
            text: root.st.text || ""
        }
    }
    MouseArea {
        id: mouse
        anchors.fill: parent
        pressAndHoldInterval: 550
        onClicked: { QuickActions.run(root.actionId); root.ran() }
        onPressAndHold: if (root.item.page) { QuickActions.openDetail(root.actionId); root.detailOpened() }
    }
}
