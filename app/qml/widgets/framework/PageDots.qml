// ウィジェットのページの位置を示す点(初期画面のいちばん下)。押すとそのページへ。今の点をもう一度押す・長押しで、ページの設定。
// 警告中のウィジェットがあるページの点は、赤く点滅する。切り替えは、ウィジェットの無い所を左右に払ってもできる。
import QtQuick
import OpenCruise

Item {
    id: root
    property Item pages: null
    signal menuRequested(int index)
    readonly property real u: Theme.uiScale
    readonly property int count: pages ? pages.count : 0

    property bool blinkOn: true
    readonly property bool anyAlarm: {
        WarningAlarm.revision
        for (let i = 0; i < count; ++i) if (pages.pageAlarm(i)) return true
        return false
    }
    Timer { interval: 400; repeat: true; running: root.visible && root.anyAlarm; onTriggered: root.blinkOn = !root.blinkOn; onRunningChanged: root.blinkOn = true }

    Row {
        anchors.centerIn: parent
        height: parent.height
        Repeater {
            model: root.count
            Item {
                id: cell
                required property int index
                readonly property bool on: root.pages && root.pages.current === index
                readonly property bool alarm: { WarningAlarm.revision; return root.pages ? root.pages.pageAlarm(index) : false }
                width: (on ? 40 : 18) * root.u + 34 * root.u     // 点の左右も押せるようにする
                height: parent.height
                Behavior on width { NumberAnimation { duration: 160 } }
                Rectangle {
                    anchors.centerIn: parent
                    width: parent.width - 34 * root.u
                    height: (cell.on ? 11 : 12) * root.u
                    radius: height / 2
                    color: cell.alarm ? Theme.error : cell.on ? Theme.accent : Theme.mix(Theme.textSecondary, Theme.background, 0.45)
                    opacity: cell.alarm && !root.blinkOn ? 0.3 : 1
                }
                MouseArea {
                    anchors.fill: parent
                    pressAndHoldInterval: 500
                    onClicked: if (cell.on) root.menuRequested(cell.index); else root.pages.setCurrent(cell.index)
                    onPressAndHold: root.menuRequested(cell.index)
                }
            }
        }
    }
}
