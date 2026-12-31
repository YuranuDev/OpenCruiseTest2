// コースの一覧(選ぶ・名前を付ける・ベストを消す・削除する)。画面いっぱいに重ねる。計測中は開けない。
import QtQuick
import OpenCruise
import "RaceText.js" as Txt

Item {
    id: root
    visible: open
    property bool open: false
    property string sure: ""          // 2 回目を待っている操作("best<番号>" / "del<番号>")
    readonly property real u: Theme.uiScale
    onOpenChanged: sure = ""
    Timer { running: root.sure !== ""; interval: 3000; onTriggered: root.sure = "" }

    Rectangle { anchors.fill: parent; color: Qt.rgba(0, 0, 0, 0.55); MouseArea { anchors.fill: parent; onClicked: root.open = false } }
    Panel {
        anchors.centerIn: parent
        width: Math.min(parent.width - 32 * root.u, 980 * root.u)
        height: Math.min(parent.height - 32 * root.u, 600 * root.u)
        radius: Theme.radius + 8
        MouseArea { anchors.fill: parent }
        Text { id: title; anchors { left: parent.left; top: parent.top; margins: 24 * root.u } font.family: Theme.fontFamily; font.pixelSize: 28 * root.u; font.bold: true; color: Theme.textPrimary; text: "コース" }
        RaceButton { anchors { right: parent.right; top: parent.top; margins: 16 * root.u } text: "閉じる"; onClicked: root.open = false }
        Text {
            id: note
            anchors { left: parent.left; right: parent.right; top: title.bottom; margins: 24 * root.u; topMargin: 12 * root.u }
            wrapMode: Text.Wrap
            font.family: Theme.fontFamily; font.pixelSize: 18 * root.u; color: Theme.textSecondary
            text: "コースは、スタートラインの場所ごとに 1 つです。区間の境目とコースの形は、最初に走りきった周から自動で決まります"
        }
        Text { anchors.centerIn: parent; visible: race.courses.length === 0; font.family: Theme.fontFamily; font.pixelSize: 20 * root.u; color: Theme.textSecondary; text: "まだありません。スタートラインの上で「ここをスタートに」を押すと作れます" }
        ListView {
            id: list
            anchors { left: parent.left; right: parent.right; top: note.bottom; bottom: parent.bottom; margins: 24 * root.u; topMargin: 14 * root.u }
            clip: true
            spacing: 10 * root.u
            boundsBehavior: Flickable.StopAtBounds
            model: race.courses.length
            delegate: Panel {
                id: row
                required property int index
                readonly property var c: race.courses[index] || ({ name: "", demo: false, length: 0, best: -1 })
                readonly property bool current: index === race.courseIndex
                width: list.width
                height: 92 * root.u
                radius: Theme.radius
                border.width: current ? 2 : 1
                border.color: current ? Theme.accent : Theme.panelBorder
                WSTextField {
                    id: name
                    anchors { left: parent.left; leftMargin: 14 * root.u; verticalCenter: parent.verticalCenter }
                    width: 270 * root.u
                    maxLength: 20
                    enabled: !row.c.demo
                    text: row.c.name
                    onEdited: (t) => race.renameCourse(row.index, t)
                }
                Column {
                    anchors { left: name.right; leftMargin: 18 * root.u; verticalCenter: parent.verticalCenter }
                    Text { font.family: Theme.numberFontFamily; font.pixelSize: 22 * root.u; font.bold: true; color: Theme.textPrimary; text: "ベスト " + Txt.lap(row.c.best, 2) }
                    Text { font.family: Theme.fontFamily; font.pixelSize: 16 * root.u; color: Theme.textSecondary; text: row.c.demo ? "実在しない、確認用のコース" : row.c.length > 0 ? "1 周 " + (row.c.length / 1000).toFixed(2) + " km" : "まだ走っていません" }
                }
                Row {
                    anchors { right: parent.right; rightMargin: 14 * root.u; verticalCenter: parent.verticalCenter }
                    spacing: 10 * root.u
                    RaceButton {
                        visible: row.c.best > 0
                        text: root.sure === "best" + row.index ? "もう一度で消す" : "ベストを消す"
                        selected: root.sure === "best" + row.index
                        onClicked: { if (root.sure !== "best" + row.index) { root.sure = "best" + row.index; return } root.sure = ""; race.clearBest(row.index) }
                    }
                    RaceButton {
                        visible: !row.c.demo
                        icon: "delete"; tone: Theme.error
                        text: root.sure === "del" + row.index ? "もう一度で削除" : ""
                        selected: root.sure === "del" + row.index
                        onClicked: { if (root.sure !== "del" + row.index) { root.sure = "del" + row.index; return } root.sure = ""; race.removeCourse(row.index) }
                    }
                    RaceButton { visible: !row.current; dimmed: race.demo === "circuit"; filled: true; text: "使う"; onClicked: { race.selectCourse(row.index); root.open = false } }
                    Text { visible: row.current; anchors.verticalCenter: parent.verticalCenter; font.family: Theme.fontFamily; font.pixelSize: 19 * root.u; font.bold: true; color: Theme.accent; text: "使用中" }
                }
            }
        }
    }
}
