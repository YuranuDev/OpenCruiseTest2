// 編集モードの操作バー。画面の下に出し、ウィジェットには重ねない。
//  - ウィジェット(panelMode "widgets"): 大きなボタンを 1 列に並べる。何も選んでいないときは追加・元に戻す・透け方・飾りなど、
//    選んでいるときは設定・複製・移動・削除などに入れ替わる。「移動」を押すと、移す先のページのボタンになる
//  - 飾り(panelMode "decor"): 左端の「戻る」と、飾りの操作の列(入りきらないときは横に動かせる)
// テーマ・背景・文字などの見た目は、見本を見ながら変える画面(LookScreen。「見た目」)で変える。
import QtQuick
import OpenCruise

Item {
    id: root
    property Item area: null
    property Item pages: null
    property string panelMode: "widgets"     // widgets / decor
    property bool editNight: Theme.night      // 飾りの編集先兼プレビュー。編集終了で実際のライト状態に戻る
    property EditHistory history: null        // 元に戻す・やり直す
    property string editLook: "half"          // ウィジェットの見せ方("half" 半透明 / "frame" 枠だけ / "normal" 普通)
    property bool multiSelect: false          // 続けて選ぶ
    signal editLookRequested(string look)
    signal multiSelectRequested(bool on)
    signal panelModeRequested(string mode)
    signal addRequested()
    signal settingsRequested(var entries)
    signal addDecorRequested()
    signal lookRequested()
    property bool placeOnly: false            // 配置だけ(飾り・見た目は出さない。加速計測の画面)
    property bool canUndo: false              // 飾りの画像の「元に戻す」
    signal undoRequested()

    readonly property real unit: Theme.uiScale
    readonly property int actionHeight: Math.max(38, Math.round(48 * unit))
    readonly property int selCount: pages ? pages.selectedEntries().length : (area ? area.selection.length : 0)
    readonly property int selPages: pages ? pages.selectedPageCount() : 1
    readonly property int pageSelCount: area ? area.selection.length : 0
    readonly property int widgetCount: area ? area.count : 0
    property bool movePicking: false          // 「移動」を押して、移す先のページを選んでいる間
    readonly property int allWidgetCount: pages ? pages.widgetTotal() : widgetCount

    function selectedEntries() {
        if (pages) return pages.selectedEntries()
        return area ? area.selection.map(w => ({ area: area, wid: w })) : []
    }
    function toggleEditNight() {
        root.editNight = !root.editNight
        if (root.panelMode === "decor" && root.pages) root.pages.decorationNight = root.editNight
    }

    property bool confirmDelete: false
    property real confirmAt: 0
    onSelCountChanged: { confirmDelete = false; if (selCount === 0) movePicking = false }
    onVisibleChanged: { confirmDelete = false; movePicking = false }
    onPanelModeChanged: movePicking = false
    Timer { id: confirmTimer; interval: 3000; onTriggered: root.confirmDelete = false }

    component BarButton: Rectangle {
        id: b
        property string icon: ""
        property string text: ""
        property bool showText: true
        property string tone: "normal"       // normal / accent / danger / dangerSolid
        property bool buttonEnabled: true
        property real buttonHeight: root.actionHeight
        signal clicked()
        readonly property bool solid: tone === "accent" || tone === "dangerSolid"
        readonly property color toneColor: tone === "danger" || tone === "dangerSolid" ? Theme.error : Theme.accent
        readonly property color onSolid: tone === "dangerSolid" ? "#ffffff" : Theme.textOnAccent
        height: b.buttonHeight
        width: Math.max(height, buttonRow.implicitWidth + 24 * root.unit)
        radius: height / 2
        opacity: buttonEnabled ? 1 : 0.4
        color: tone === "accent" ? Theme.mix(Theme.accentFill, "#000000", buttonMouse.pressed ? 0.2 : 0)
             : tone === "dangerSolid" ? Theme.mix(Theme.error, "#000000", buttonMouse.pressed ? 0.2 : 0)
             : Theme.mix(Theme.panel, toneColor, buttonMouse.pressed ? 0.35 : 0.08)
        border.width: solid ? 0 : 1.5
        border.color: tone === "normal" ? Theme.panelBorder : toneColor
        scale: buttonMouse.pressed ? 0.97 : 1
        Behavior on scale { NumberAnimation { duration: 80 } }
        Row {
            id: buttonRow
            anchors.centerIn: parent
            spacing: 6 * root.unit
            MaterialIcon {
                anchors.verticalCenter: parent.verticalCenter
                name: b.icon
                size: Math.max(18, Math.round(b.height * 0.46))
                color: b.solid ? b.onSolid : b.toneColor
            }
            Text {
                visible: b.showText && b.text !== ""
                anchors.verticalCenter: parent.verticalCenter
                font.family: Theme.fontFamily
                font.pixelSize: Math.max(15, Math.round(b.height * 0.36))
                font.bold: true
                color: b.solid ? b.onSolid : Theme.textPrimary
                text: b.text
            }
        }
        MouseArea {
            id: buttonMouse
            anchors.fill: parent
            enabled: b.buttonEnabled
            onClicked: b.clicked()
        }
    }

    // ---- ウィジェットの操作: 大きなボタンの列 ----
    // 並べるボタン。{ id, icon, text, on(強調), danger, off(今は押せない) }
    readonly property var tiles: {
        const h = root.history
        const undo = { id: "undo", icon: "undo", text: "元に戻す", off: !h || !h.canUndo }
        const redo = { id: "redo", icon: "redo", text: "やり直す", off: !h || !h.canRedo }
        const look = { id: "editLook", icon: editLook === "normal" ? "visibility" : editLook === "half" ? "opacity" : "crop_free",
                       text: editLook === "normal" ? "普通" : editLook === "half" ? "半透明" : "枠だけ" }
        const multi = { id: "multi", icon: "library_add_check", text: "複数選択", on: multiSelect }
        const all = { id: "all", icon: "select_all", text: "すべて選択", off: widgetCount === 0 || pageSelCount >= widgetCount }
        if (movePicking && pages) {
            const list = [{ id: "moveBack", icon: "arrow_back", text: "やめる" }]
            for (let i = 0; i < pages.count; ++i)
                list.push({ id: "page", page: i, icon: "web_stories", text: pages.names[i] || "", off: i === pages.current && selPages === 1 })
            if (pages.count < pages.maxPages) list.push({ id: "newPage", icon: "add", text: "新しいページ" })
            return list
        }
        if (selCount > 0) {
            const list = [{ id: "settings", icon: "tune", text: selCount > 1 ? "まとめて設定" : "設定", on: true },
                          { id: "copy", icon: "content_copy", text: "複製" }]
            if (pages) list.push({ id: "move", icon: "drive_file_move", text: "移動" })
            list.push({ id: "delete", icon: "delete", text: confirmDelete ? "もう一度で削除" : "削除", danger: true, on: confirmDelete })
            return list.concat([undo, redo, look, multi], multiSelect ? [all] : [],
                               [{ id: "clear", icon: "deselect", text: "選択解除" }])
        }
        const list = [{ id: "add", icon: "add", text: "追加", on: true }, undo, redo, look, multi]
        if (multiSelect) {
            list.push(all)
            if (pages && pages.count > 1) list.push({ id: "allPages", icon: "library_add_check", text: "全ページ選択", off: allWidgetCount === 0 })
            return list
        }
        if (placeOnly) return list
        if (pages) list.push({ id: "decor", icon: "image", text: "飾り" })
        return list.concat([{ id: "look", icon: "palette", text: "見た目" }])
    }
    function reportLeft(left, what) {
        if (left > 0) notifications.show("空きがありません", left + " 個は、置ける場所が無いため" + what + "できませんでした", 2, "widgets")
    }
    function run(t) {
        if (t.id !== "delete") confirmDelete = false
        switch (t.id) {
        case "add": addRequested(); break
        case "undo": history.undo(); break
        case "redo": history.redo(); break
        case "look": lookRequested(); break
        case "editLook": editLookRequested(editLook === "half" ? "frame" : editLook === "frame" ? "normal" : "half"); break
        case "multi": multiSelectRequested(!multiSelect); break
        case "all": if (area) area.selectAll(); break
        case "allPages": pages.selectAllPages(); break
        case "clear": if (pages) pages.clearAllSelection(); else area.clearSelection(); break
        case "settings": settingsRequested(selectedEntries()); break
        case "copy": {
            // 選んだページごとに複製する
            const areas = []
            for (const e of selectedEntries()) if (areas.indexOf(e.area) < 0) areas.push(e.area)
            let left = 0
            for (const a of areas) left += a.duplicateSelected()
            reportLeft(left, "複製")
            break
        }
        case "move": movePicking = true; break
        case "moveBack": movePicking = false; break
        case "page": movePicking = false; reportLeft(pages.moveSelectedTo(t.page), "移動"); break
        case "newPage": {
            movePicking = false
            const list = selectedEntries()       // addPage() でページが変わっても選択は残る
            if (list.length > 0 && pages.addPage()) reportLeft(pages.moveSelectedTo(pages.count - 1), "移動")
            break
        }
        case "delete":
            if (!confirmDelete) { confirmDelete = true; confirmAt = Date.now(); confirmTimer.restart(); return }
            if (Date.now() - confirmAt < 400) return
            confirmTimer.stop()
            confirmDelete = false
            if (pages) pages.removeAllSelected()
            else if (area) area.removeSelected()
            break
        default: panelModeRequested(t.id)   // 飾り
        }
    }

    component DockTile: Panel {
        id: tile
        property var info: ({})
        readonly property bool off: info.off === true
        readonly property bool on: info.on === true
        readonly property color toneColor: info.danger === true ? Theme.error : Theme.accent
        readonly property real u: Math.min(height / 108, width / 104)
        signal clicked()
        opacity: off ? 0.4 : 1
        radius: Theme.radius + 6
        tint: toneColor
        tintAmount: tileMouse.pressed ? 0.4 : (on ? 0.24 : 0)
        border.width: tileMouse.pressed || on ? 2 : 1
        border.color: tileMouse.pressed || on || info.danger === true ? toneColor : Theme.panelBorder
        scale: tileMouse.pressed ? 0.97 : 1
        Behavior on scale { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
        Column {
            anchors.centerIn: parent
            width: parent.width - 8
            spacing: 2 * tile.u
            MaterialIcon {
                anchors.horizontalCenter: parent.horizontalCenter
                name: tile.info.icon || ""
                size: Math.round(38 * tile.u)
                color: tile.toneColor
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                font.family: Theme.fontFamily
                font.pixelSize: Math.max(12, Math.round(19 * tile.u))
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: 11
                font.bold: true
                color: Theme.textPrimary
                elide: Text.ElideRight
                text: tile.info.text || ""
            }
        }
        MouseArea { id: tileMouse; anchors.fill: parent; enabled: !tile.off; onClicked: tile.clicked() }
    }

    // バーの場所のタッチは、下の画面へ通さない
    MouseArea { anchors.fill: parent }

    Flickable {
        id: tileView
        visible: root.panelMode === "widgets"
        anchors.fill: parent
        clip: true
        readonly property real gap: 8 * root.unit
        readonly property real cellW: Math.max(84 * root.unit, (width - gap * (root.tiles.length - 1)) / Math.max(1, root.tiles.length))
        contentWidth: root.tiles.length * (cellW + gap) - gap
        contentHeight: height
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentWidth > width + 1
        Repeater {
            model: root.tiles.length   // 数だけを渡す(中身が変わっても、押しているボタンを作り直さない)
            DockTile {
                required property int index
                info: root.tiles[index] || ({})
                x: index * (tileView.cellW + tileView.gap)
                width: tileView.cellW
                height: tileView.height
                onClicked: root.run(info)
            }
        }
    }

    // ---- 飾り: 「戻る」と操作の列 ----
    Panel {
        visible: root.panelMode !== "widgets"
        anchors { left: backTile.right; right: parent.right; top: parent.top; bottom: parent.bottom; leftMargin: 8 * root.unit }
        radius: Theme.radius + 6
        border.color: Theme.panelBorder
    }
    DockTile {
        id: backTile
        visible: root.panelMode !== "widgets"
        width: Math.max(84 * root.unit, 110 * root.unit)
        height: parent.height
        info: ({ icon: "arrow_back", text: "戻る" })
        onClicked: root.panelModeRequested("widgets")
    }

    // 操作群は用途ごとに並べ、狭い画面では横に動かせる
    Flickable {
        id: controlsViewport
        anchors { left: backTile.right; right: parent.right; top: parent.top; bottom: parent.bottom
                  leftMargin: 24 * root.unit; rightMargin: 16 * root.unit }
        clip: true
        visible: root.panelMode !== "widgets"
        contentWidth: controlsRow.implicitWidth
        contentHeight: height
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentWidth > width

        Row {
            id: controlsRow
            height: controlsViewport.height
            spacing: 8 * root.unit

            Text {
                visible: root.editNight !== androidAuto.nightActive
                anchors.verticalCenter: parent.verticalCenter
                font.family: Theme.fontFamily
                font.pixelSize: Math.max(13, 15 * root.unit)
                font.bold: true
                color: Theme.accent
                text: "プレビュー: " + (root.editNight ? "夜" : "昼")
                      + " ・ 実ライト: " + (androidAuto.nightActive ? "ON" : "OFF")
            }

            // 飾り画像の配置。時間帯の切り替えは表示中の時刻と無関係に選べる。
            Row {
                id: decorControls
                visible: root.panelMode === "decor"
                width: visible ? implicitWidth : 0
                height: root.actionHeight
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8 * root.unit
                BarButton {
                    icon: root.editNight ? "brightness_2" : "brightness_5"
                    text: root.editNight ? "夜の飾り" : "昼の飾り"
                    tone: "accent"
                    onClicked: root.toggleEditNight()
                }
                BarButton {
                    buttonEnabled: root.pages !== null
                    icon: root.pages && root.pages.decorationsSame ? "mdi:link-variant" : "mdi:link-variant-off"
                    text: root.pages && root.pages.decorationsSame ? "昼夜同じ" : "昼夜別"
                    tone: root.pages && root.pages.decorationsSame ? "accent" : "normal"
                    onClicked: if (root.pages) root.pages.setDecorationsSame(!root.pages.decorationsSame)
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    font.family: Theme.fontFamily
                    font.pixelSize: Math.max(14, 16 * root.unit)
                    color: Theme.textSecondary
                    text: "タップで選択 ・ ドラッグで移動 ・ 右下のつまみで大きさ"
                }
                BarButton {
                    visible: root.canUndo
                    icon: "undo"
                    text: "元に戻す"
                    onClicked: root.undoRequested()
                }
                BarButton {
                    tone: "accent"
                    icon: "add_photo_alternate"
                    text: "画像を追加"
                    onClicked: root.addDecorRequested()
                }
            }
        }
    }

    Rectangle {
        id: scrollTrack
        visible: controlsViewport.visible && controlsViewport.contentWidth > controlsViewport.width
        x: controlsViewport.x
        y: controlsViewport.y + controlsViewport.height - height - 6 * root.unit
        width: controlsViewport.width
        height: 3 * root.unit
        radius: height / 2
        color: Theme.panelBorder
        Rectangle {
            width: Math.max(28 * root.unit, scrollTrack.width * controlsViewport.width / controlsViewport.contentWidth)
            height: parent.height
            radius: height / 2
            x: controlsViewport.contentX / Math.max(1, controlsViewport.contentWidth - controlsViewport.width)
               * (scrollTrack.width - width)
            color: Theme.accent
        }
    }
}
