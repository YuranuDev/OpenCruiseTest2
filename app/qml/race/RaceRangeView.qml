// レース画面の「加速計測」: 0 → 100 km/h、100 → 140 km/h、100 → 0 km/h(ブレーキ)、0 → 400 m のような条件をいくつでも作り、同時に計る。
// 条件の速さを通ると、ボタンを押さなくても自動で始まり、自動で終わる。この画面を開いている間だけ計る。
//  上の左: 主役(race.focusId)。計っている条件を大きく出す。計っていないときは、一覧で選んだ条件
//  上の右: 条件の一覧(押すと主役になる)と追加
//  下: ウィジェットの場所(12 x 3 マス)。初期画面と同じウィジェットと、加速計測用のもの(WidgetRegistry.raceTypes)を置ける。
//      配置は widgetStore.raceLayoutJson(初期画面とは別)。編集中は、上の場所に編集用のバーを出す(下の並びは動かさない)
import QtQuick
import QtQuick.Controls
import OpenCruise
import "RaceText.js" as Txt

Item {
    id: root
    readonly property real u: Theme.uiScale
    readonly property real gap: 12 * u
    property bool editing: false
    property Item overlay: root           // 追加パネル・設定ダイアログを重ねる場所(レース画面の全体)
    property string editLook: "half"
    property bool multiSelect: false
    property real shown: 0

    Binding { target: race; property: "rangeActive"; value: root.visible }
    Component.onDestruction: race.rangeActive = false
    onVisibleChanged: if (!visible) editing = false
    onEditingChanged: {
        multiSelect = false
        if (editing) { editLook = "half"; undoLog.begin() }
        else { picker.close(); board.clearSelection(); undoLog.end() }
    }

    RaceRangeData { id: d; active: root.visible; wantSplits: true }
    readonly property var r: d.range || ({ id: "", from: 0, to: 0, distance: false, braking: false, state: "idle", last: -1, best: -1, lastBest: false, records: [] })
    readonly property bool run: r.state === "running"
    Timer { interval: 40; repeat: true; running: root.visible && root.run; triggeredOnStart: true; onTriggered: root.shown = Math.max(0, race.rangeElapsed(root.r.id)) }

    // 計れる状態にするには、どうすればよいか
    readonly property string hint: r.id === "" ? "" : run ? "計測中" : r.state === "ready" ? "準備 OK"
        : r.distance || (r.from === 0 && !r.braking) ? "止まると準備できます"
        : r.braking ? r.from + " km/h を超えると準備できます" : r.from + " km/h より落とすと準備できます"
    readonly property color hintColor: run ? Theme.accent : r.state === "ready" ? Theme.ok : Theme.textSecondary
    readonly property color purple: Theme.mix("#b06cff", Theme.textPrimary, 0.2)

    // ---------------------------------------------------------------- 主役
    Panel {
        id: hero
        anchors { left: parent.left; top: parent.top }
        width: (root.width - root.gap) * 0.66
        height: Math.round((root.height - root.gap) * 0.43)
        visible: !root.editing
        radius: Theme.radius + 6
        tint: root.r.lastBest && !root.run ? "#b06cff" : Theme.accent
        tintAmount: root.run ? 0.1 : root.r.lastBest ? 0.13 : 0
        border.width: root.run ? 2 : 1
        border.color: root.run ? Theme.accent : Theme.panelBorder
        readonly property real k: height / 240      // 高さに合わせた寸法

        Text {
            anchors.centerIn: parent
            visible: root.r.id === ""
            font.family: Theme.fontFamily; font.pixelSize: 21 * root.u; color: Theme.textSecondary
            text: "右の「条件を追加」から、計りたい速さを決めてください"
        }
        Item {
            anchors { fill: parent; margins: 16 * hero.k; leftMargin: 20 * hero.k; rightMargin: 20 * hero.k }
            visible: root.r.id !== ""
            // 上の段: 条件・状態・最速との差
            Text {
                id: title
                anchors { left: parent.left; top: parent.top }
                font.family: Theme.numberFontFamily; font.pixelSize: 32 * hero.k; font.bold: true; color: Theme.textPrimary
                text: Txt.rangeTitle(root.r)
            }
            Text {
                id: unit
                anchors { left: title.right; leftMargin: 8 * hero.k; baseline: title.baseline }
                visible: !root.r.distance
                font.family: Theme.fontFamily; font.pixelSize: 18 * hero.k; color: Theme.textSecondary; text: "km/h"
            }
            Row {
                anchors { left: root.r.distance ? title.right : unit.right; leftMargin: 18 * hero.k; verticalCenter: title.verticalCenter }
                spacing: 7 * hero.k
                Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 12 * hero.k; height: width; radius: width / 2; color: root.hintColor }
                Text { anchors.verticalCenter: parent.verticalCenter; font.family: Theme.fontFamily; font.pixelSize: 17 * hero.k; font.bold: root.run || root.r.state === "ready"; color: root.hintColor; text: root.hint }
            }
            RaceButton {
                id: detail
                anchors { right: parent.right; top: parent.top; topMargin: -4 * hero.k; rightMargin: -6 * hero.k }
                height: 44 * hero.k
                icon: "history"; text: "記録・変更"
                onClicked: dialog.show(root.r)
            }
            // 中の段: 時間と、今の速さ
            NumberText {
                id: time
                anchors { left: parent.left; top: title.bottom; topMargin: 0 }
                width: parent.width * 0.46
                height: 124 * hero.k
                bold: true; fit: true; pixelSize: 300
                color: root.run || root.r.last >= 0 ? Theme.textPrimary : Theme.textSecondary
                text: root.run ? Txt.sec(root.shown) : Txt.sec(root.r.last)
            }
            Text { anchors { left: parent.left; leftMargin: time.contentWidth + 8 * hero.k; bottom: time.bottom; bottomMargin: 25 * hero.k } font.family: Theme.fontFamily; font.pixelSize: 21 * hero.k; color: Theme.textSecondary; text: "秒" }
            Text {
                id: kmh
                anchors { right: parent.right; bottom: time.bottom; bottomMargin: 25 * hero.k }
                font.family: Theme.fontFamily; font.pixelSize: 18 * hero.k; color: Theme.textSecondary; text: "km/h"
            }
            NumberText {
                anchors { right: kmh.left; rightMargin: 8 * hero.k; bottom: time.bottom; bottomMargin: 9 * hero.k }
                width: parent.width * 0.2; height: 78 * hero.k
                horizontalAlignment: Text.AlignRight
                bold: true; fit: true; pixelSize: 200
                text: motion.speedAvailable ? Math.round(motion.speedKmh) : "--"
            }
            // 進み具合: 始まりの速さから終わりの速さまで。区切り(20・40…)に目盛り
            Rectangle {
                id: track
                anchors { left: parent.left; right: parent.right; top: time.bottom; topMargin: 2 * hero.k }
                height: 14 * hero.k
                radius: height / 2
                color: Theme.mix(Theme.panelBorder, Theme.panel, 0.3)
                Rectangle {
                    width: d.live.progress > 0 ? Math.max(height, track.width * d.live.progress) : 0
                    height: parent.height; radius: parent.radius
                    color: root.run ? Theme.accent : Theme.mix(Theme.accent, Theme.panel, 0.55)
                    Behavior on width { enabled: root.run; NumberAnimation { duration: 110 } }
                }
            }
            readonly property real from: root.r.distance ? 0 : root.r.from
            Text { id: fromLabel; anchors { left: track.left; top: track.bottom; topMargin: 3 * hero.k } font.family: Theme.numberFontFamily; font.pixelSize: 14 * hero.k; color: Theme.textSecondary; text: parent.from }
            Repeater {
                model: d.splits.length
                Item {
                    required property int index
                    readonly property var s: d.splits[index] || ({ level: 0, time: -1 })
                    readonly property real f: (s.level - track.parent.from) / Math.max(0.001, Math.abs(root.r.to - track.parent.from)) * (root.r.to >= track.parent.from ? 1 : -1)
                    x: track.x + track.width * f
                    y: track.y
                    Rectangle { visible: parent.f < 0.999; x: -1; width: 2; height: track.height; color: Theme.panel; opacity: 0.8 }
                    Text {
                        x: parent.f > 0.98 ? -width : -width / 2
                        y: track.height + 3 * hero.k
                        font.family: Theme.numberFontFamily; font.pixelSize: 14 * hero.k; color: Theme.textSecondary
                        text: Math.round(parent.s.level)
                    }
                }
            }
            // 中央: 最速・最速との差(計っていないときは、最後の記録の差)
            Column {
                anchors { left: parent.left; leftMargin: parent.width * 0.47; bottom: time.bottom; bottomMargin: 24 * hero.k }
                spacing: 5 * hero.k
                Text { font.family: Theme.fontFamily; font.pixelSize: 19 * hero.k; color: Theme.textSecondary; text: "最速  " + Txt.sec(root.r.best) }
                Text {
                    readonly property bool fresh: root.r.lastBest && !root.run
                    visible: fresh || d.live.hasDelta
                    font.family: Theme.fontFamily; font.pixelSize: 24 * hero.k; font.bold: true
                    color: fresh ? root.purple : Math.abs(d.live.delta) < 0.005 ? Theme.textSecondary : d.live.delta < 0 ? Theme.ok : Theme.error
                    text: fresh ? "最速更新" : "差  " + Txt.diff(d.live.delta)
                }
            }
        }
    }

    // ---------------------------------------------------------------- 条件の一覧
    Panel {
        id: side
        anchors { left: hero.right; leftMargin: root.gap; right: parent.right; top: parent.top }
        height: hero.height
        visible: !root.editing
        radius: Theme.radius + 6
        ListView {
            id: list
            anchors { left: parent.left; right: parent.right; top: parent.top; bottom: addButton.top; margins: 8 * hero.k; bottomMargin: 6 * hero.k }
            clip: true
            spacing: 4 * hero.k
            boundsBehavior: Flickable.StopAtBounds
            model: race.ranges.length      // 数だけを渡す(値が変わるたびに、押している行を作り直さない)
            ScrollBar.vertical: ScrollBar { policy: list.contentHeight > list.height + 1 ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff; implicitWidth: 10 * root.u }
            // 主役が見える位置まで送る(指で送っている間は動かさない)
            readonly property int focusIndex: { const l = race.ranges; for (let i = 0; i < l.length; ++i) if (l[i].id === race.focusId) return i; return -1 }
            onFocusIndexChanged: if (focusIndex >= 0 && !moving) positionViewAtIndex(focusIndex, ListView.Contain)
            delegate: Rectangle {
                id: row
                required property int index
                readonly property var v: race.ranges[index] || ({ id: "", from: 0, to: 0, distance: false, state: "idle", last: -1, best: -1, lastBest: false })
                readonly property bool on: v.id === race.focusId
                readonly property bool running: v.state === "running"
                width: list.width - (list.contentHeight > list.height + 1 ? 14 * root.u : 0)
                height: 40 * hero.k
                radius: Theme.radius * 0.8
                color: Theme.mix(Theme.panel, Theme.accent, mouse.pressed ? 0.35 : on ? 0.16 : 0)
                border.width: on ? 1.5 : 0
                border.color: Theme.accent
                Rectangle {
                    id: dot
                    anchors { left: parent.left; leftMargin: 10 * hero.k; verticalCenter: parent.verticalCenter }
                    width: 10 * hero.k; height: width; radius: width / 2
                    color: row.running ? Theme.accent : row.v.state === "ready" ? Theme.ok : Theme.panelBorder
                }
                Text {
                    anchors { left: dot.right; leftMargin: 10 * hero.k; verticalCenter: parent.verticalCenter }
                    font.family: Theme.numberFontFamily; font.pixelSize: 20 * hero.k; font.bold: true; color: Theme.textPrimary
                    text: Txt.rangeTitle(row.v)
                }
                NumberText {
                    anchors { right: bestText.left; rightMargin: 12 * hero.k; verticalCenter: parent.verticalCenter }
                    width: implicitWidth; height: implicitHeight
                    bold: true; pixelSize: 24 * hero.k
                    color: row.running ? Theme.accent : row.v.lastBest ? root.purple : row.v.last >= 0 ? Theme.textPrimary : Theme.textSecondary
                    text: row.running ? (race.rangeTick, Txt.sec(Math.max(0, race.rangeElapsed(row.v.id)))) : Txt.sec(row.v.last)
                }
                Text {
                    id: bestText
                    anchors { right: parent.right; rightMargin: 10 * hero.k; verticalCenter: parent.verticalCenter }
                    width: 88 * hero.k
                    horizontalAlignment: Text.AlignRight
                    font.family: Theme.fontFamily; font.pixelSize: 15 * hero.k; color: Theme.textSecondary
                    text: "最速 " + Txt.sec(row.v.best)
                }
                MouseArea { id: mouse; anchors.fill: parent; onClicked: race.selectRange(row.v.id) }
            }
        }
        RaceButton {
            id: addButton
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 8 * hero.k }
            height: 42 * hero.k
            icon: "add"; text: "条件を追加"
            onClicked: dialog.add()
        }
    }

    // ---------------------------------------------------------------- 編集中: 上の場所に、編集用のバー
    Item {
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: hero.height
        z: 2                                  // 「その他」を、下のウィジェットの上に出す
        visible: root.editing && !picker.open
        WidgetEditBar {
            id: editBar
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: Math.min(108 * root.u, parent.height * 0.5)
            menuBelow: true
            area: board
            history: undoLog
            placeOnly: true
            editLook: root.editLook
            onEditLookRequested: (look) => root.editLook = look
            multiSelect: root.multiSelect
            onMultiSelectRequested: (on) => root.multiSelect = on
            onAddRequested: picker.show(null)
        }
    }

    // ---------------------------------------------------------------- 下: ウィジェットの場所
    Item {
        id: store        // WidgetArea の保存先(1 ページだけ)
        function pageWidgets(index) {
            try {
                const o = JSON.parse(widgetStore.raceLayoutJson)
                if (o && o.version === 1 && Array.isArray(o.widgets)) return o.widgets
            } catch (e) { /* 未保存・壊れている場合は初期配置 */ }
            return WidgetRegistry.raceDefaultLayout
        }
        function savePage(index, list, tag) {
            widgetStore.raceLayoutJson = JSON.stringify({ version: 1, widgets: list })
            undoLog.note(tag)
        }
        function resetAll() {
            widgetStore.raceLayoutJson = ""
            board.loadLayout()
            board.revision++
            undoLog.note("")
        }
    }
    EditHistory {
        id: undoLog
        capture: function() { return board.layoutList() }
        restore: function(s) { board.applyLayout(s); board.saveLayout() }
    }
    WidgetArea {
        id: board
        rows: 3
        // ウィジェットの端を、上のパネルの端にそろえる
        anchors { left: parent.left; right: parent.right; top: hero.bottom; bottom: parent.bottom; leftMargin: -pad; rightMargin: -pad; topMargin: root.gap - pad; bottomMargin: -pad }
        pages: store
        editMode: root.editing
        editLook: root.editLook
        multiSelect: root.multiSelect
        onSettingsRequested: (wid) => { settings.area = board; settings.show(wid) }
        onEditRequested: root.editing = true
        onPickerRequested: (cell) => { if (!root.editing) root.editing = true; picker.show(cell) }
    }

    RaceRangeDialog { id: dialog; parent: root.overlay; anchors.fill: parent; z: 11 }
    WidgetSettingsDialog { id: settings; parent: root.overlay; anchors.fill: parent; z: 12; area: board }
    WidgetActionMenu {
        parent: root.overlay
        anchors.fill: parent
        z: 11
        region: board
        area: board
        active: root.visible && root.editing && !picker.open && !settings.open && !editBar.moreOpen
        multiSelect: root.multiSelect
        onMultiSelectRequested: (on) => root.multiSelect = on
        onSettingsRequested: (entries) => {
            if (entries.length === 0) return
            settings.area = board
            if (entries.length > 1) settings.showMulti(entries)
            else settings.show(entries[0].wid)
        }
    }
    // ウィジェットの場所が画面の下にあるので、追加パネルは上から出す(場所に重ならない高さ)
    WidgetPicker {
        id: picker
        parent: root.overlay
        anchors.fill: parent
        z: 13
        area: board
        extraGenres: WidgetRegistry.raceGenres
        atTop: true
        sheetHeight: { root.width; root.height; board.y; height; return Math.min(316 * root.u, board.mapToItem(root.overlay, 0, 0).y - 4 * root.u) }
    }
}
