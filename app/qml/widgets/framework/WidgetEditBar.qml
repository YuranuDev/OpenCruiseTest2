// 編集モードの操作バー。画面の下(初期画面ではナビバーの場所)に出し、ウィジェットには重ねない。
//  - ウィジェット(panelMode "widgets"): 大きなボタンを 1 列に並べる。何も選んでいないときは追加・元に戻す・透け方・飾りなど、
//    選んでいるときは設定・複製・移動・削除などに入れ替わる。「移動」を押すと、移す先のページのボタンになる
//  - 飾り・テーマ・壁紙: 左端の「戻る」と、対象ごとの操作の列(入りきらないときは横に動かせる)
import QtQuick
import QtQuick.Controls
import OpenCruise

Item {
    id: root
    property Item area: null
    property Item pages: null
    property string panelMode: "widgets"     // widgets / decor / theme / wallpaper
    property bool editNight: Theme.night      // テーマ・壁紙・飾りの編集先兼プレビュー。編集終了で実際のライト状態に戻る
    property EditHistory history: null        // 元に戻す・やり直す
    property string editLook: "half"          // ウィジェットの見せ方("half" 半透明 / "frame" 枠だけ / "normal" 普通)
    property bool multiSelect: false          // 続けて選ぶ
    signal editLookRequested(string look)
    signal multiSelectRequested(bool on)
    signal panelModeRequested(string mode)
    signal addRequested()
    signal settingsRequested(var entries)
    signal addDecorRequested()
    property bool placeOnly: false            // 配置だけ(テーマ・壁紙は出さない。加速計測の画面)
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
    readonly property var profile: editNight ? themeSettings.nightProfile : themeSettings.dayProfile
    readonly property var backgroundKinds: [
        { label: "テーマに合わせる", value: "auto" },
        { label: "無地", value: "none" },
        { label: "カーボン", value: "carbon" },
        { label: "ヘアライン", value: "brushed" },
        { label: "パンチング", value: "dots" },
        { label: "ストライプ", value: "stripes" },
        { label: "画像", value: "image" }
    ]
    readonly property string backgroundName: {
        if (root.profile.background === "image") return root.profile.backgroundImage || "画像を選ぶ"
        for (let i = 0; i < root.backgroundKinds.length; ++i) {
            if (root.backgroundKinds[i].value === root.profile.background) return root.backgroundKinds[i].label
        }
        return "壁紙"
    }

    function selectedEntries() {
        if (pages) return pages.selectedEntries()
        return area ? area.selection.map(w => ({ area: area, wid: w })) : []
    }
    function updateProfile(values) {
        const next = Object.assign({}, root.profile)
        Object.assign(next, values)
        if (root.editNight) themeSettings.nightProfile = next
        else themeSettings.dayProfile = next
    }
    function setProfileValue(key, value) {
        const values = {}
        values[key] = value
        updateProfile(values)
    }
    function toggleEditNight() {
        root.editNight = !root.editNight
        if (root.panelMode === "decor" && root.pages) root.pages.decorationNight = root.editNight
    }
    function openColorPicker() {
        colorPopup.open()
    }

    property bool confirmDelete: false
    property real confirmAt: 0
    onSelCountChanged: { confirmDelete = false; if (selCount === 0) movePicking = false }
    onVisibleChanged: { confirmDelete = false; movePicking = false }
    onPanelModeChanged: { movePicking = false; if (panelMode === "wallpaper") themeSettings.refreshBackgroundImages() }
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
        const look = { id: "look", icon: editLook === "normal" ? "visibility" : editLook === "half" ? "opacity" : "crop_free",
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
        return list.concat([{ id: "theme", icon: "palette", text: "テーマ" }, { id: "wallpaper", icon: "wallpaper", text: "壁紙" }])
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
        case "look": editLookRequested(editLook === "half" ? "frame" : editLook === "frame" ? "normal" : "half"); break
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
        default: panelModeRequested(t.id)   // 飾り・テーマ・壁紙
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

    // ---- 飾り・テーマ・壁紙: 「戻る」と操作の列 ----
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

            // テーマ設定: プロファイル、適用モード、スタイル、アクセント色をまとめる。
            Row {
                id: themeControls
                visible: root.panelMode === "theme"
                width: visible ? implicitWidth : 0
                height: root.actionHeight
                anchors.verticalCenter: parent.verticalCenter
                spacing: 7 * root.unit
                BarButton {
                    icon: root.editNight ? "brightness_2" : "brightness_5"
                    text: root.editNight ? "夜を編集中" : "昼を編集中"
                    tone: "accent"
                    onClicked: root.toggleEditNight()
                }
                Rectangle { width: 1; height: parent.height * 0.65; anchors.verticalCenter: parent.verticalCenter; color: Theme.panelBorder }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    font.family: Theme.fontFamily
                    font.pixelSize: Math.max(13, 15 * root.unit)
                    color: Theme.textSecondary
                    text: "プレビュー: " + (root.editNight ? "夜" : "昼")
                          + " ・ 実ライト: " + (androidAuto.nightActive ? "ON" : "OFF") + " ・ Android Auto はライト連動"
                }
                Rectangle { width: 1; height: parent.height * 0.65; anchors.verticalCenter: parent.verticalCenter; color: Theme.panelBorder }
                BarButton {
                    icon: root.profile.style === "simple" ? "dashboard" : "view_quilt"
                    text: "スタイル: " + (root.profile.style === "simple" ? "シンプル" : "クラシック")
                    tone: "accent"
                    onClicked: root.updateProfile({ style: root.profile.style === "simple" ? "classic" : "simple" })
                }
                Rectangle { width: 1; height: parent.height * 0.65; anchors.verticalCenter: parent.verticalCenter; color: Theme.panelBorder }
                BarButton {
                    icon: "palette"
                    text: "アクセント色"
                    onClicked: root.openColorPicker()
                }
            }

            // 壁紙設定: 昼夜の切り替え、画像・種類のプレビュー選択、表示方式、透明度をまとめる。
            Row {
                id: wallpaperControls
                visible: root.panelMode === "wallpaper"
                width: visible ? implicitWidth : 0
                height: root.actionHeight
                anchors.verticalCenter: parent.verticalCenter
                spacing: 7 * root.unit
                BarButton {
                    icon: root.editNight ? "brightness_2" : "brightness_5"
                    text: root.editNight ? "夜を編集中" : "昼を編集中"
                    tone: "accent"
                    onClicked: root.toggleEditNight()
                }
                Rectangle { width: 1; height: parent.height * 0.65; anchors.verticalCenter: parent.verticalCenter; color: Theme.panelBorder }
                BarButton {
                    icon: "wallpaper"
                    text: "壁紙を選ぶ"
                    onClicked: backgroundPicker.show()
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 150 * root.unit
                    elide: Text.ElideMiddle
                    font.family: Theme.fontFamily
                    font.pixelSize: Math.max(13, 15 * root.unit)
                    color: Theme.textSecondary
                    text: root.backgroundName
                }
                Rectangle { visible: root.profile.background === "image"; width: 1; height: parent.height * 0.65; anchors.verticalCenter: parent.verticalCenter; color: Theme.panelBorder }
                Text {
                    visible: root.profile.background === "image"
                    anchors.verticalCenter: parent.verticalCenter
                    font.family: Theme.fontFamily
                    font.pixelSize: Math.max(13, 15 * root.unit)
                    color: Theme.textSecondary
                    text: "表示"
                }
                BarButton {
                    visible: root.profile.background === "image"
                    icon: root.profile.backgroundFit === 0 ? "grid_on"
                         : (root.profile.backgroundFit === 2 ? "aspect_ratio" : "fit_screen")
                    text: ["並べる", "埋める", "引き伸ばす"][Math.max(0, Math.min(2, root.profile.backgroundFit))]
                    onClicked: backgroundPicker.showFit()
                }
                Rectangle { visible: root.profile.background === "image"; width: 1; height: parent.height * 0.65; anchors.verticalCenter: parent.verticalCenter; color: Theme.panelBorder }
                Text {
                    visible: root.profile.background !== "none"
                             && !(root.profile.background === "auto" && root.profile.style !== "classic")
                    anchors.verticalCenter: parent.verticalCenter
                    font.family: Theme.fontFamily
                    font.pixelSize: Math.max(13, 15 * root.unit)
                    color: Theme.textSecondary
                    text: "透明度"
                }
                SettingsSlider {
                    visible: root.profile.background !== "none"
                             && !(root.profile.background === "auto" && root.profile.style !== "classic")
                    anchors.verticalCenter: parent.verticalCenter
                    width: 540 * root.unit
                    height: Math.min(parent.height, 64 * root.unit)
                    iconName: "opacity"
                    iconMinName: "opacity"
                    value: root.profile.backgroundOpacity
                    onMoved: (v) => root.setProfileValue("backgroundOpacity", v)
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

    BackgroundPicker {
        id: backgroundPicker
        parent: Overlay.overlay
        anchors.fill: parent
        z: 1000
        selectedKind: root.profile.background
        selectedImage: root.profile.backgroundImage
        previewOpacity: root.profile.backgroundOpacity
        previewFit: root.profile.backgroundFit
        onPicked: (kind, file) => {
            const values = { background: kind }
            if (file !== "") values.backgroundImage = file
            root.updateProfile(values)
        }
        onFitPicked: (fit) => root.updateProfile({ backgroundFit: fit })
    }

    Popup {
        id: colorPopup
        parent: Overlay.overlay
        x: parent ? (parent.width - width) / 2 : 0
        y: parent ? (parent.height - height) / 2 : 0
        width: parent ? Math.min(620 * root.unit, parent.width - 24 * root.unit) : 560 * root.unit
        height: Math.min(colorContent.implicitHeight + 24 * root.unit, parent ? parent.height - 24 * root.unit : 460 * root.unit)
        padding: 12 * root.unit
        modal: true
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        background: Rectangle {
            radius: Theme.radius + 4
            color: Theme.panel
            border.width: 2
            border.color: Theme.accent
        }
        contentItem: Column {
            id: colorContent
            width: colorPopup.width - colorPopup.padding * 2
            spacing: 8 * root.unit
            Text {
                text: "アクセント色を調整"
                font.family: Theme.fontFamily
                font.pixelSize: 22 * root.unit
                font.bold: true
                color: Theme.textPrimary
            }
            Text {
                text: "色見本"
                font.family: Theme.fontFamily
                font.pixelSize: 16 * root.unit
                color: Theme.textSecondary
            }
            Flow {
                width: colorPopup.width - colorPopup.padding * 2
                spacing: 8 * root.unit
                Repeater {
                    model: Theme.accentPresetsFor(root.profile.style)
                    Item {
                        required property int index
                        required property var modelData
                        width: 48 * root.unit
                        height: 48 * root.unit
                        Rectangle {
                            anchors.centerIn: parent
                            width: 40 * root.unit
                            height: width
                            radius: width / 2
                            color: modelData
                            border.width: root.profile.accentCustom === "" && root.profile.accentIndex === index ? 3 : 1
                            border.color: root.profile.accentCustom === "" && root.profile.accentIndex === index ? Theme.textPrimary : Theme.panelBorder
                            MaterialIcon {
                                anchors.centerIn: parent
                                visible: root.profile.accentCustom === "" && root.profile.accentIndex === index
                                name: "check"
                                size: parent.width * 0.55
                                color: "#111111"
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: root.updateProfile({ accentCustom: "", accentIndex: index })
                            }
                        }
                    }
                }
            }
            SettingsColorPicker {
                width: colorPopup.width - colorPopup.padding * 2
                color: root.profile.accentCustom !== "" ? root.profile.accentCustom : Theme.accent
                onPicked: (c) => root.setProfileValue("accentCustom", c)
            }
            Item {
                width: parent.width
                height: root.actionHeight
                BarButton {
                    anchors.right: parent.right
                    tone: "accent"
                    icon: "check"
                    text: "完了"
                    onClicked: colorPopup.close()
                }
            }
        }
    }
}
