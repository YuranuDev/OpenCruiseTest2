// ボタンを選ぶ画面: バー・クイックパネル・設定の最初の画面に並べるものを選んで、並べ替える。
//   上 = 置けるもの全部、下 = 今の並び(枠)。上から下の枠へドラッグで入れる(押すだけでも、空いた枠に入る)。
//   下の枠どうしのドラッグで並べ替え、枠の外へ出すと外れる(押すだけでも外れる)。変えるとすぐ保存する。
//   show("bar" / "quick" / "settings") で開く。走行中は使えない(DrivingLock)。
import QtQuick
import OpenCruise

Rectangle {
    id: root
    property string place: "bar"
    property bool open: false
    readonly property real u: Theme.uiScale
    readonly property int capacity: uiSettings.capacity(place)
    readonly property var chosen: place === "bar" ? uiSettings.barActions : place === "quick" ? uiSettings.quickTiles : uiSettings.settingsTiles
    readonly property var all: QuickActions.items.filter(it => QuickActions.usable(it.id)).map(it => it.id)
    readonly property string placeName: place === "bar" ? "バー" : place === "quick" ? "クイックパネル" : "設定の最初の画面"

    function show(where) {
        if (!DrivingLock.allow("ボタンを選ぶ画面")) return
        place = where
        open = true
    }
    function close() { open = false }
    function save(list) {
        if (place === "bar") uiSettings.barActions = list
        else if (place === "quick") uiSettings.quickTiles = list
        else uiSettings.settingsTiles = list
    }
    // id を index の枠へ入れる(すでにあるなら、そこへ動かす)
    function put(id, index) {
        const list = Array.from(chosen)
        const had = list.indexOf(id)
        if (had >= 0) list.splice(had, 1)
        else if (list.length >= capacity) {
            notifications.show("枠がいっぱいです", placeName + "に置けるのは " + capacity + " 個までです。先にどれかを外してください", 2, "widgets")
            return
        }
        list.splice(Math.max(0, Math.min(list.length, index)), 0, id)
        save(list)
    }
    function take(id) {
        const list = Array.from(chosen).filter(x => x !== id)
        if (place === "bar" && list.length === 0) {
            notifications.show("外せません", "バーには、1 つは残してください", 2, "widgets")
            return
        }
        save(list)
    }

    visible: opacity > 0
    opacity: open ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 180 } }
    color: Theme.background
    MouseArea { anchors.fill: parent }

    // ---- 見出し ----
    Item {
        id: head
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 * root.u }
        height: 64 * root.u
        Column {
            anchors { left: parent.left; right: headButtons.left; rightMargin: 12 * root.u; verticalCenter: parent.verticalCenter }
            Text {
                width: parent.width; elide: Text.ElideRight
                font.family: Theme.fontFamily; font.pixelSize: 27 * root.u; font.bold: true; color: Theme.textPrimary
                text: root.placeName + "に並べるものを選ぶ"
            }
            Text {
                width: parent.width; elide: Text.ElideRight
                font.family: Theme.fontFamily; font.pixelSize: 17 * root.u; color: Theme.textSecondary
                text: "下の枠へドラッグするか、押すと入ります。枠の中はドラッグで並べ替え、押すと外れます"
            }
        }
        Row {
            id: headButtons
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            spacing: 10 * root.u
            RaceButton { height: 56 * root.u; icon: "restart_alt"; text: "最初の並び"; onClicked: root.save(uiSettings.defaults(root.place)) }
            RaceButton { height: 56 * root.u; icon: "check"; text: "完了"; filled: true; onClicked: root.close() }
        }
    }

    // ---- 1 つのボタンの絵 ----
    component Face: Panel {
        id: face
        property string actionId: ""
        readonly property var item: QuickActions.find(actionId) || ({ title: "", icon: "" })
        radius: Theme.radius + 4
        Column {
            anchors.centerIn: parent
            width: parent.width - 8 * root.u
            spacing: 2 * root.u
            MaterialIcon { anchors.horizontalCenter: parent.horizontalCenter; name: face.item.icon; size: Math.min(34 * root.u, face.height * 0.42); color: Theme.accent }
            Text {
                width: parent.width; horizontalAlignment: Text.AlignHCenter
                font.family: Theme.fontFamily; font.bold: true
                font.pixelSize: Math.min(17 * root.u, face.height * 0.22)
                fontSizeMode: Text.HorizontalFit; minimumPixelSize: 9
                elide: Text.ElideRight
                color: Theme.textPrimary
                text: face.item.title
            }
        }
    }
    // ドラッグと押すだけの両方を受ける
    component Grip: MouseArea {
        id: grip
        property string actionId: ""
        signal tapped()
        property point start
        property bool dragging: false
        anchors.fill: parent
        preventStealing: true
        onPressed: (m) => { start = Qt.point(m.x, m.y); dragging = false }
        onPositionChanged: (m) => {
            if (!pressed) return
            if (!dragging && Math.hypot(m.x - start.x, m.y - start.y) > 12 * root.u) { dragging = true; ghost.actionId = actionId }
            if (dragging) { const p = mapToItem(root, m.x, m.y); ghost.cx = p.x; ghost.cy = p.y }
        }
        onReleased: {
            if (!dragging) { tapped(); return }
            dragging = false
            const id = ghost.actionId, slot = ghost.slot
            ghost.actionId = ""
            if (slot >= 0) root.put(id, slot)
            else if (root.chosen.indexOf(id) >= 0) root.take(id)
        }
        onCanceled: { dragging = false; ghost.actionId = "" }
    }

    // ---- 置けるもの ----
    Item {
        id: library
        anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: tray.top; margins: 16 * root.u; topMargin: 10 * root.u; bottomMargin: 14 * root.u }
        readonly property int cols: 8
        readonly property int rows: Math.ceil(root.all.length / cols)
        readonly property real gap: 9 * root.u
        readonly property real cw: (width - (cols - 1) * gap) / cols
        readonly property real ch: Math.min(100 * root.u, (height - (rows - 1) * gap) / Math.max(1, rows))
        Repeater {
            model: root.open ? root.all : []
            Face {
                required property var modelData
                required property int index
                readonly property bool used: root.chosen.indexOf(modelData) >= 0
                actionId: modelData
                x: (index % library.cols) * (library.cw + library.gap)
                y: Math.floor(index / library.cols) * (library.ch + library.gap)
                width: library.cw; height: library.ch
                opacity: used ? 0.35 : 1
                tintAmount: libGrip.pressed ? 0.3 : 0
                Grip {
                    id: libGrip
                    actionId: parent.modelData
                    onTapped: if (!parent.used) root.put(parent.modelData, root.chosen.length)
                }
            }
        }
    }

    // ---- 今の並び ----
    Panel {
        id: tray
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 16 * root.u }
        readonly property int rows: root.capacity > 8 ? 2 : 1
        readonly property int cols: root.capacity / rows
        readonly property real gap: 9 * root.u
        readonly property real inner: 12 * root.u
        readonly property real cw: (width - 2 * inner - (cols - 1) * gap) / cols
        readonly property real ch: (rows === 2 ? 76 : 92) * root.u
        height: rows * ch + (rows - 1) * gap + 2 * inner
        radius: Theme.radius + 8
        tintAmount: 0.06
        Repeater {
            model: root.capacity
            Item {
                id: slot
                required property int index
                readonly property string actionId: root.chosen[index] || ""
                x: tray.inner + (index % tray.cols) * (tray.cw + tray.gap)
                y: tray.inner + Math.floor(index / tray.cols) * (tray.ch + tray.gap)
                width: tray.cw; height: tray.ch
                Rectangle {   // 枠(空き・ドラッグで入る所)
                    readonly property bool hot: ghost.slot === slot.index
                    anchors.fill: parent
                    radius: Theme.radius + 4
                    color: Theme.mix(Theme.panel, Theme.accent, hot ? 0.3 : 0.03)
                    border.width: hot ? 3 : 1
                    border.color: hot ? Theme.accent : Theme.panelBorder
                    MaterialIcon { anchors.centerIn: parent; visible: slot.actionId === ""; name: "add"; size: 28 * root.u; color: Theme.textSecondary; opacity: 0.6 }
                }
                Face {
                    visible: slot.actionId !== ""
                    anchors.fill: parent
                    actionId: slot.actionId
                    opacity: ghost.actionId !== "" && ghost.actionId === slot.actionId ? 0.25 : ghost.slot === slot.index ? 0.6 : 1
                    tintAmount: slotGrip.pressed ? 0.3 : 0
                    border.color: Theme.accent
                    Grip { id: slotGrip; actionId: slot.actionId; onTapped: root.take(slot.actionId) }
                }
            }
        }
    }

    // ---- ドラッグ中のボタン ----
    Face {
        id: ghost
        property real cx: 0
        property real cy: 0
        // 今の位置の枠(枠の外なら -1)
        readonly property int slot: {
            if (actionId === "") return -1
            const px = cx - tray.x - tray.inner + tray.gap / 2, py = cy - tray.y - tray.inner + tray.gap / 2
            const c = Math.floor(px / (tray.cw + tray.gap)), r = Math.floor(py / (tray.ch + tray.gap))
            if (c < 0 || c >= tray.cols || r < 0 || r >= tray.rows) return -1
            return Math.min(r * tray.cols + c, root.chosen.length)
        }
        visible: actionId !== ""
        width: tray.cw; height: 92 * root.u
        x: cx - width / 2; y: cy - height * 0.7
        rotation: -3
        scale: 1.06
        tintAmount: 0.2
        border.width: 2
        border.color: Theme.accent
    }

    DrivingCover { anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom } }
}
