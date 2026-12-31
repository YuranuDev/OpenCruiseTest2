// 加速計測の条件の追加・変更・削除と、これまでの記録(画面いっぱいに重ねる)。
import QtQuick
import OpenCruise
import "RaceText.js" as Txt

Item {
    id: dialog
    visible: open
    readonly property real u: Theme.uiScale
    readonly property var selected: { for (const r of race.ranges) if (r.id === rangeId) return r; return null }
    property bool open: false
    property string rangeId: ""       // 空なら追加
    property bool distance: false
    property int from: 0
    property int to: 100
    property int meters: 400
    property bool sure: false
    readonly property bool changed: dialog.selected !== null && (dialog.selected.distance !== distance
        || (distance ? dialog.selected.to !== meters : dialog.selected.from !== from || dialog.selected.to !== to))
    readonly property bool valid: distance || from !== to
    function add() { rangeId = ""; distance = false; from = 0; to = 80; meters = 400; sure = false; open = true }
    function show(r) {
        rangeId = r.id; distance = r.distance
        if (r.distance) meters = r.to
        else { from = r.from; to = r.to }
        sure = false; open = true
    }
    Rectangle { anchors.fill: parent; radius: Theme.radius; color: Qt.rgba(0, 0, 0, 0.55); MouseArea { anchors.fill: parent; onClicked: dialog.open = false } }
    Panel {
        anchors.centerIn: parent
        width: Math.min(parent.width - 24 * dialog.u, (dialog.rangeId === "" ? 640 : 1000) * dialog.u)
        height: Math.min(parent.height - 12 * dialog.u, 500 * dialog.u)
        radius: Theme.radius + 8
        MouseArea { anchors.fill: parent }
        Column {
            id: form
            anchors { left: parent.left; top: parent.top; margins: 24 * dialog.u }
            width: 590 * dialog.u
            spacing: 16 * dialog.u
            Text { font.family: Theme.fontFamily; font.pixelSize: 26 * dialog.u; font.bold: true; color: Theme.textPrimary; text: dialog.rangeId === "" ? "条件を追加" : "条件と記録" }
            SettingsChoice {
                maxWidth: form.width
                model: ["速度から速度まで", "発進から距離まで"]
                currentIndex: dialog.distance ? 1 : 0
                onPicked: (i) => dialog.distance = i === 1
            }
            component Line: Item {
                property string label: ""
                default property alias slot: box.data
                width: form.width
                height: 76 * dialog.u
                Text { anchors { left: parent.left; verticalCenter: parent.verticalCenter } font.family: Theme.fontFamily; font.pixelSize: 21 * dialog.u; color: Theme.textPrimary; text: parent.label }
                Item { id: box; anchors { right: parent.right; verticalCenter: parent.verticalCenter } width: childrenRect.width; height: childrenRect.height }
            }
            Line { visible: !dialog.distance; label: "始まり"; WSStepper { value: dialog.from; from: 0; to: 250; step: 5; suffix: " km/h"; onMoved: (v) => dialog.from = v } }
            Line { visible: !dialog.distance; label: "終わり"; WSStepper { value: dialog.to; from: 0; to: 250; step: 5; suffix: " km/h"; onMoved: (v) => dialog.to = v } }
            Line { visible: dialog.distance; label: "距離"; WSStepper { value: dialog.meters; from: 50; to: 2000; step: 50; suffix: " m"; onMoved: (v) => dialog.meters = v } }
            Text {
                width: form.width
                wrapMode: Text.Wrap
                font.family: Theme.fontFamily; font.pixelSize: 17 * dialog.u; color: dialog.valid ? Theme.textSecondary : Theme.warn
                text: (dialog.rangeId !== "" && dialog.changed && dialog.selected.records.length > 0 ? "条件を変えると、これまでの記録は消えます。\n" : "") + (dialog.distance ? "止まった所から、この距離を進むまでの時間を計ります"
                    : dialog.from === dialog.to ? "始まりと終わりを違う速さにしてください"
                    : dialog.from > dialog.to ? "ブレーキ: " + dialog.from + " km/h から " + (dialog.to === 0 ? "止まる" : dialog.to + " km/h に落ちる") + "までの時間と距離を計ります"
                    : "加速: " + (dialog.from === 0 ? "止まった所" : dialog.from + " km/h") + "から " + dialog.to + " km/h になるまでの時間を計ります")
            }
        }
        Row {
            anchors { left: parent.left; bottom: parent.bottom; margins: 24 * dialog.u }
            spacing: 12 * dialog.u
            RaceButton {
                visible: dialog.rangeId === "" || dialog.changed
                filled: true; icon: "check"; text: dialog.rangeId === "" ? "追加" : "条件を変える"
                dimmed: !dialog.valid
                onClicked: {
                    if (!dialog.valid) return
                    const to = dialog.distance ? dialog.meters : dialog.to
                    if (dialog.rangeId === "") race.addRange(dialog.distance, dialog.from, to)
                    else race.editRange(dialog.rangeId, dialog.distance, dialog.from, to)
                    dialog.open = false
                }
            }
            RaceButton { text: "閉じる"; onClicked: dialog.open = false }
            RaceButton {
                visible: dialog.rangeId !== "" && !dialog.changed
                icon: "delete"; tone: Theme.error
                text: dialog.sure ? "もう一度押すと消します" : "この条件を消す"
                selected: dialog.sure
                onClicked: { if (!dialog.sure) { dialog.sure = true; return } race.removeRange(dialog.rangeId); dialog.open = false }
            }
        }
        // これまでの記録
        Item {
            visible: dialog.rangeId !== ""
            anchors { left: form.right; leftMargin: 28 * dialog.u; right: parent.right; top: parent.top; bottom: parent.bottom; margins: 24 * dialog.u }
            Text { id: recTitle; font.family: Theme.fontFamily; font.pixelSize: 20 * dialog.u; font.bold: true; color: Theme.textSecondary; text: "これまでの記録" }
            Text { anchors.centerIn: parent; visible: recList.count === 0; font.family: Theme.fontFamily; font.pixelSize: 18 * dialog.u; color: Theme.textSecondary; text: "まだありません" }
            ListView {
                id: recList
                anchors { left: parent.left; right: parent.right; top: recTitle.bottom; topMargin: 8 * dialog.u; bottom: parent.bottom }
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: dialog.selected ? dialog.selected.records : []
                delegate: Item {
                    id: rec
                    required property var modelData
                    readonly property bool best: dialog.selected !== null && modelData.time === dialog.selected.best
                    width: recList.width
                    height: 58 * dialog.u
                    Text { anchors { left: parent.left; top: parent.top; topMargin: 4 * dialog.u } font.family: Theme.numberFontFamily; font.pixelSize: 24 * dialog.u; font.bold: true; color: rec.best ? Theme.mix("#b06cff", Theme.textPrimary, 0.2) : Theme.textPrimary; text: Txt.sec(rec.modelData.time) + " 秒" }
                    Text { anchors { left: parent.left; bottom: parent.bottom; bottomMargin: 4 * dialog.u } font.family: Theme.fontFamily; font.pixelSize: 14 * dialog.u; color: Theme.textSecondary; text: rec.modelData.date }
                    Text { anchors { right: parent.right; verticalCenter: parent.verticalCenter } font.family: Theme.fontFamily; font.pixelSize: 15 * dialog.u; color: Theme.textSecondary; horizontalAlignment: Text.AlignRight; text: Math.round(rec.modelData.distance) + " m\n最大 " + rec.modelData.g.toFixed(2) + " G" }
                    Rectangle { anchors { left: parent.left; right: parent.right; bottom: parent.bottom } height: 1; color: Theme.panelBorder }
                }
            }
        }
    }
}
