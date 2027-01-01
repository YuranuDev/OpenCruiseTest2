// 初期画面: 画面いっぱいのウィジェット配置エリア(ページごと。時計・あいさつもウィジェット)と、いちばん下のページの点・「編集」。
// 画面を移るボタン・時刻・お知らせ・音量は、どの画面でも出ているバー(NavBar。Main.qml)にある。
// 編集モード(右下の「編集」か、長押しで入る)の間だけ、上に見出し(ページのタブ・完了)、下に編集用のバーを出す(その分、ウィジェットの場所は狭くなる)。
// 選んだウィジェットの操作は、その横に出るメニュー(WidgetActionMenu)。追加パネルを開いている間は、ページ全体を縮めて、パネルの上に見せる。
// 飾りの画像(キャラなど): ページごとに、画面のどこにでも置ける。
//  奥(ウィジェット・バーの後ろ)・パネル(ウィジェットのパネルの上、中身の下)・手前(ウィジェットの前。タッチは下へ通す)の 3 層。
//  編集モードの「画像」で置き直す(DecorationEditor。選んだ画像の操作は下の DecorationPanel)。
import QtQuick
import OpenCruise

Item {
    id: root

    signal openLook()          // 見た目を変える画面(見本を見ながら変える)

    // 画面サイズに合わせた拡大率。1280x720 を基準に、800x480 でも収まるようにする
    readonly property real unit: Math.max(0.6, Math.min(width / 1280, height / 720))
    readonly property int gap: Theme.margin

    // ウィジェットの追加パネルを開く
    function openPicker() { picker.show(null) }
    // ウィジェットの編集モード(「編集」か長押しで入り、右上の「完了」で出る。下に編集用のバーが出る)
    readonly property bool editing: editingOn
    property bool editingOn: false
    // 編集モードの対象。配置・飾り・テーマ・壁紙を分けて、操作を一列に詰め込まない
    property string editPanel: "widgets"
    readonly property bool decorEditing: editPanel === "decor"
    readonly property bool themePreviewActive: editingOn
    readonly property bool themePreviewNight: editBar.editNight
    function setEditing(on) {
        editingOn = on
        editPanel = "widgets"
        if (on) {
            editBar.editNight = androidAuto.nightActive
            widgetPages.editLook = "half"
            widgetPages.history.begin()
        } else {
            widgetPages.clearAllSelection()
            widgetPages.history.end()
        }
        if (!on) {
            picker.close()
            settingsDialog.close()
            decorPicker.close()
        }
    }
    function setEditPanel(mode) {
        if (["widgets", "decor"].indexOf(mode) < 0) return
        if (mode === "decor") widgetPages.decorationNight = editBar.editNight
        else if (editPanel === "decor") editBar.editNight = widgetPages.decorationNight
        editPanel = mode
        decorStore.selectedId = ""
        if (mode !== "decor") decorPicker.close()
        if (mode !== "widgets") { settingsDialog.close(); picker.close() }
    }
    function setDecorEditing(on) {
        setEditPanel(on ? "decor" : "widgets")
    }
    onDecorEditingChanged: if (!decorEditing) decorStore.selectedId = ""

    // ---- 飾りの画像(今のページの分)と、奥の層(ほかの何よりも後ろ) ----
    DecorationStore {
        id: decorStore
        pages: widgetPages
        editing: root.decorEditing
        areaW: root.width
        areaH: root.height
    }
    DecorationLayer {
        anchors.fill: parent
        z: -1
        visible: !picker.open      // ページを縮めて見せている間は、位置が合わないので出さない
        store: decorStore
        layerName: "back"
        editing: root.decorEditing
    }
    // ウィジェットのページ(Android Auto 画面の設定ダイアログの「一緒に変える」が、ここのウィジェットも探す)
    readonly property Item pages: widgetPages
    // Android Auto 画面のウィジェット(HomeScreen が渡す。「一緒に変える」の候補に入れる)
    property Item aaArea: null
    // 選んだウィジェット({ area, wid } の配列。ページをまたいでもよい)の設定を開く(1 つなら普通の設定、2 つ以上ならまとめて設定)
    function openSettingsFor(entries) {
        if (entries.length === 0) return
        settingsDialog.area = entries[0].area
        if (entries.length > 1) settingsDialog.showMulti(entries)
        else settingsDialog.show(entries[0].wid)
    }

    // ---- 下: 編集用のバー(editBar)の場所。編集モードの間だけ使う ----
    Item {
        id: bar
        anchors {
            left: parent.left; right: parent.right; bottom: parent.bottom
            leftMargin: Theme.margin * 1.5; rightMargin: Theme.margin * 1.5; bottomMargin: Theme.margin * 1.5
        }
        height: 104 * root.unit
    }
    // いちばん下: ページの点(ページが 2 つ以上のとき)と「編集」
    Item {
        id: dots
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: visible ? 46 * root.unit : 0
        visible: !root.editing
        PageDots {
            anchors.fill: parent
            visible: widgetPages.count > 1
            pages: widgetPages
            onMenuRequested: (index) => pageMenu.show(index)
        }
        Rectangle {
            id: editButton
            anchors { right: parent.right; rightMargin: Theme.margin; verticalCenter: parent.verticalCenter }
            width: editRow.implicitWidth + 30 * root.unit
            height: 38 * root.unit
            radius: height / 2
            color: Theme.mix(Theme.panel, Theme.accent, editMouse.pressed ? 0.35 : 0)
            border.width: 1
            border.color: editMouse.pressed ? Theme.accent : Theme.panelBorder
            Row {
                id: editRow
                anchors.centerIn: parent
                spacing: 6 * root.unit
                MaterialIcon { anchors.verticalCenter: parent.verticalCenter; name: "edit"; size: 21 * root.unit; color: Theme.accent }
                Text { anchors.verticalCenter: parent.verticalCenter; font.family: Theme.fontFamily; font.pixelSize: 17 * root.unit; font.bold: true; color: Theme.textPrimary; text: "編集" }
            }
            MouseArea {   // 見た目より少し広く受ける
                id: editMouse
                anchors { fill: parent; leftMargin: -16 * root.unit; rightMargin: -Theme.margin; topMargin: -8 * root.unit; bottomMargin: -8 * root.unit }
                onClicked: root.setEditing(true)
            }
        }
    }

    // ---- 上: 編集モードの見出し(左に見出し、中央にページのタブ、右に「完了」) ----
    Item {
        id: topBar
        anchors {
            top: parent.top; left: parent.left; right: parent.right
            topMargin: Theme.margin * 1.5; leftMargin: Theme.margin * 1.5; rightMargin: Theme.margin * 1.5
        }
        height: 52
        visible: root.editing
        // 画像を置き直している間は、ページのタブと「完了」を画像の操作の層より上にする
        z: 17

        // 編集モードの見出し(左。中央にそろえるため、幅は右のボタンと同じところまで)
        Row {
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            spacing: 8 * root.unit
            MaterialIcon { anchors.verticalCenter: parent.verticalCenter; name: "edit"; size: 28; color: Theme.accent }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                font.family: Theme.fontFamily
                font.pixelSize: 20
                font.bold: true
                color: Theme.textPrimary
                text: picker.open ? "追加" : "編集中"
            }
        }

        // ウィジェットのページのタブ(画面の中央。右のボタンと同じ幅を左にも空けて、中央にそろえる)
        PageBar {
            // ページを切り替えながら編集できる
            readonly property real side: doneButton.width + Theme.margin
            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter
                      leftMargin: side; rightMargin: side }
            height: parent.height - 4
            pages: widgetPages
            onMenuRequested: (index) => pageMenu.show(index)
        }

        EditDoneButton {
            id: doneButton
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            onClicked: root.setEditing(false)
        }
    }

    // ---- 中央: ウィジェット配置エリア(この領域全体を使う。時計・あいさつも、ここに置くウィジェットの 1 つ) ----
    Item {
        id: main
        anchors {
            top: root.editing ? topBar.bottom : parent.top; left: parent.left; right: parent.right; bottom: root.editing ? bar.top : dots.top
            leftMargin: Theme.margin; rightMargin: Theme.margin
            topMargin: Theme.margin; bottomMargin: root.editing || !dots.visible ? Theme.margin : 0
        }
        // 追加パネルを開いている間は、ページ全体がパネルの上に収まるように縮める
        transformOrigin: Item.Top
        scale: picker.open ? Math.min(1, Math.max(0.2, (root.height - picker.sheetHeight - y - Theme.margin) / Math.max(1, height))) : 1
        Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

        WidgetPages {
            id: widgetPages
            anchors.fill: parent
            editMode: root.editingOn && root.editPanel === "widgets"
            showEmptyState: root.editPanel === "widgets"
            decorSource: decorStore
            decorRoot: root
            // 画像を置き直している間は、ウィジェットを薄くして、後ろ(奥)の画像も見えるようにする
            opacity: root.decorEditing ? 0.55 : 1
            Behavior on opacity { NumberAnimation { duration: 180 } }
            onSettingsRequested: (area, wid) => { settingsDialog.area = area; settingsDialog.show(wid) }
            onPickerRequested: (cell) => { if (!root.editing) root.setEditing(true); picker.show(cell) }
            onEditRequested: if (!root.editing) root.setEditing(true)
        }
    }

    // ---- 飾りの画像: 手前の層(ウィジェット・バーより前。タッチは受けない)と、置き直す操作 ----
    DecorationLayer {
        anchors.fill: parent
        z: 15
        visible: !picker.open
        store: decorStore
        layerName: "front"
        editing: root.decorEditing
    }
    DecorationEditor {
        anchors.fill: parent
        z: 16
        visible: root.decorEditing
        store: decorStore
        pages: widgetPages
        handleBottom: decorStore.selectedId !== "" ? bar.y - 6 : root.height
        tagTop: topBar.y + topBar.height
    }
    // ---- 編集モードのバー(ウィジェットには重ならない) ----
    WidgetEditBar {
        id: editBar
        z: 17
        x: bar.x
        width: bar.width
        height: bar.height
        y: root.editing ? bar.y : bar.y + 24 * root.unit
        opacity: root.editing ? 1 : 0
        visible: opacity > 0
        enabled: root.editing
        Behavior on y { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 180 } }
        area: widgetPages.currentArea
        pages: widgetPages
        history: widgetPages.history
        editLook: widgetPages.editLook
        onEditLookRequested: (look) => widgetPages.editLook = look
        multiSelect: widgetPages.multiSelect
        onMultiSelectRequested: (on) => widgetPages.multiSelect = on
        panelMode: root.editPanel
        onPanelModeRequested: (mode) => root.setEditPanel(mode)
        onAddDecorRequested: decorPicker.show()
        onLookRequested: root.openLook()
        canUndo: decorStore.canUndo
        onUndoRequested: decorStore.undo()
        onAddRequested: root.openPicker()
    }
    // 選んだウィジェットの操作(ウィジェットの横)
    WidgetActionMenu {
        anchors.fill: parent
        z: 18
        region: main
        area: widgetPages.currentArea
        pages: widgetPages
        active: root.editing && root.editPanel === "widgets" && !picker.open && !settingsDialog.open && !editBar.moreOpen
        multiSelect: widgetPages.multiSelect
        onMultiSelectRequested: (on) => widgetPages.multiSelect = on
        onSettingsRequested: (entries) => root.openSettingsFor(entries)
    }

    // 選んだ画像の操作(編集用のバーに重ねる)
    DecorationPanel {
        z: 18
        x: bar.x
        width: bar.width
        height: bar.height
        y: root.decorEditing && decorStore.selectedId !== "" ? bar.y : root.height + 10
        visible: y < root.height
        Behavior on y { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
        store: decorStore
    }

    // ---- 設定ダイアログ・追加パネル(下から出す) ----
    WidgetSettingsDialog {
        id: settingsDialog
        anchors.fill: parent
        z: 20
        area: widgetPages.currentArea
        homePages: widgetPages
        aaArea: root.aaArea
    }
    WidgetPicker {
        id: picker
        anchors.fill: parent
        z: 21
        area: widgetPages.currentArea   // 追加するのは今のページ
        pages: widgetPages              // 空きが無いときに、ほかのページへ置く
    }
    DecorationPicker {
        id: decorPicker
        anchors.fill: parent
        z: 21
        store: decorStore
    }
    PageMenu {
        id: pageMenu
        anchors.fill: parent
        z: 22
        pages: widgetPages
    }
}
