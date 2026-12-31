// 走行の記録: 計測ごとの、ラップと区間タイム・最高速度・最大の G。動画があれば、そのまま再生できる。画面いっぱいに重ねる。
import QtQuick
import OpenCruise
import "RaceText.js" as Txt

Item {
    id: root
    visible: open
    property bool open: false
    property string currentId: ""
    property bool sure: false
    readonly property real u: Theme.uiScale
    readonly property var s: { for (const x of race.sessions) if (x.id === currentId) return x; return race.sessions.length > 0 ? race.sessions[0] : null }
    readonly property bool hasVideo: s !== null && (s.video || "") !== "" && cameraStudio.recordings.some(r => r.path === s.video && !r.recording)
    signal playVideo(string path)
    onOpenChanged: { sure = false; if (open) { currentId = race.sessions.length > 0 ? race.sessions[0].id : ""; cameraStudio.refreshRecordings() } }
    onSChanged: sure = false

    Rectangle { anchors.fill: parent; color: Qt.rgba(0, 0, 0, 0.55); MouseArea { anchors.fill: parent; onClicked: root.open = false } }
    Panel {
        anchors { fill: parent; margins: 16 * root.u }
        radius: Theme.radius + 8
        MouseArea { anchors.fill: parent }
        Text { id: title; anchors { left: parent.left; top: parent.top; margins: 24 * root.u } font.family: Theme.fontFamily; font.pixelSize: 28 * root.u; font.bold: true; color: Theme.textPrimary; text: "走行の記録" }
        RaceButton { id: closeButton; anchors { right: parent.right; top: parent.top; margins: 16 * root.u } text: "閉じる"; onClicked: root.open = false }
        Text { anchors.centerIn: parent; visible: race.sessions.length === 0; font.family: Theme.fontFamily; font.pixelSize: 20 * root.u; color: Theme.textSecondary; text: "まだありません。1 周以上走ると、ここに残ります" }

        ListView {
            id: list
            anchors { left: parent.left; top: title.bottom; bottom: parent.bottom; margins: 24 * root.u; topMargin: 16 * root.u }
            width: parent.width * 0.3
            clip: true
            spacing: 8 * root.u
            boundsBehavior: Flickable.StopAtBounds
            model: race.sessions
            delegate: Panel {
                id: item
                required property var modelData
                readonly property bool current: root.s !== null && root.s.id === modelData.id
                width: list.width
                height: 84 * root.u
                radius: Theme.radius
                tintAmount: current ? 0.16 : pick.pressed ? 0.3 : 0
                border.width: current ? 2 : 1
                border.color: current ? Theme.accent : Theme.panelBorder
                Column {
                    anchors { left: parent.left; right: parent.right; margins: 14 * root.u; verticalCenter: parent.verticalCenter }
                    spacing: 2 * root.u
                    Text { width: parent.width; elide: Text.ElideRight; font.family: Theme.fontFamily; font.pixelSize: 19 * root.u; font.bold: true; color: Theme.textPrimary; text: item.modelData.course + (item.modelData.demo ? "(試験)" : "") }
                    Text { font.family: Theme.fontFamily; font.pixelSize: 16 * root.u; color: Theme.textSecondary; text: item.modelData.date + "  " + item.modelData.laps.length + " 周" }
                }
                MouseArea { id: pick; anchors.fill: parent; onClicked: root.currentId = item.modelData.id }
            }
        }
        Item {
            visible: root.s !== null
            anchors { left: list.right; leftMargin: 24 * root.u; right: parent.right; top: closeButton.bottom; bottom: parent.bottom; margins: 24 * root.u; topMargin: 6 * root.u }
            Row {
                id: stats
                width: parent.width
                component Stat: Column {
                    property string name: ""
                    property string value: ""
                    width: stats.width / 5
                    Text { font.family: Theme.fontFamily; font.pixelSize: 16 * root.u; color: Theme.textSecondary; text: parent.name }
                    Text { font.family: Theme.numberFontFamily; font.pixelSize: 26 * root.u; font.bold: true; color: Theme.textPrimary; text: parent.value }
                }
                Stat { name: "ベスト"; value: root.s ? Txt.lap(root.s.best, 2) : "" }
                Stat { name: "最高速度"; value: root.s ? Math.round(root.s.top) + " km/h" : "" }
                Stat { name: "横 G(最大)"; value: root.s ? root.s.maxLatG.toFixed(2) : "" }
                Stat { name: "加速 G"; value: root.s ? root.s.maxAccelG.toFixed(2) : "" }
                Stat { name: "ブレーキ G"; value: root.s ? root.s.maxBrakeG.toFixed(2) : "" }
            }
            component Cells: Row {
                id: cells
                property var texts: []
                property color color: Theme.textPrimary
                property bool strong: false
                property var tones: []
                Repeater {
                    model: 6
                    Text {
                        required property int index
                        width: cells.width * [0.1, 0.24, 0.16, 0.16, 0.16, 0.18][index]
                        horizontalAlignment: index === 0 ? Text.AlignLeft : Text.AlignRight
                        font.family: Theme.numberFontFamily; font.pixelSize: (index === 1 && cells.strong ? 23 : 18) * root.u; font.bold: index === 1 && cells.strong
                        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                        color: cells.tones[index] || cells.color
                        text: cells.texts[index] !== undefined ? cells.texts[index] : ""
                    }
                }
            }
            Cells { id: head; anchors { left: parent.left; right: parent.right; top: stats.bottom; topMargin: 16 * root.u } height: 34 * root.u; color: Theme.textSecondary; texts: ["周", "タイム", "区間 1", "区間 2", "区間 3", "最高速度"] }
            Rectangle { id: rule; anchors { left: parent.left; right: parent.right; top: head.bottom } height: 1; color: Theme.panelBorder }
            ListView {
                anchors { left: parent.left; right: parent.right; top: rule.bottom; bottom: actions.top; bottomMargin: 12 * root.u }
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: root.s ? root.s.laps : []
                delegate: Cells {
                    required property var modelData
                    width: ListView.view.width
                    height: 42 * root.u
                    strong: true
                    color: modelData.valid ? Theme.textPrimary : Theme.textSecondary
                    readonly property bool best: root.s !== null && modelData.time === root.s.best
                    tones: ["", best ? Theme.mix("#b06cff", Theme.textPrimary, 0.2) : ""].map(c => c === "" ? undefined : c)
                    texts: [modelData.number, Txt.lap(modelData.time, 2), Txt.sec(modelData.sectors[0]), Txt.sec(modelData.sectors[1]), Txt.sec(modelData.sectors[2]), Math.round(modelData.top) + " km/h"]
                }
            }
            Row {
                id: actions
                anchors { right: parent.right; bottom: parent.bottom }
                spacing: 12 * root.u
                RaceButton {
                    icon: "delete"; tone: Theme.error
                    text: root.sure ? "もう一度押すと消します" : "この記録を消す"
                    selected: root.sure
                    onClicked: { if (!root.sure) { root.sure = true; return } root.sure = false; race.removeSession(root.s.id); root.currentId = "" }
                }
                RaceButton { visible: root.hasVideo; filled: true; icon: "play_arrow"; text: "動画を見る"; onClicked: root.playVideo(root.s.video) }
            }
        }
    }
}
