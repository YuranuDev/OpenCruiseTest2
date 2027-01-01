// 編集モードの操作バー。画面の下に出し、ウィジェットには重ねない。
//  - ウィジェット(panelMode "widgets"): 追加・元に戻す・やり直す・その他。何かを選んでも、ボタンは入れ替わらない。
//    選んだものの操作(設定・複製・別のページへ・削除)は、ウィジェットの横に出るメニュー(WidgetActionMenu)
//    「その他」: 複数選択・見せ方・飾りの画像・見た目・初期配置に戻す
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
    signal addDecorRequested()
    signal lookRequested()
    property bool placeOnly: false            // 配置だけ(飾り・見た目は出さない。加速計測の画面)
    property bool canUndo: false              // 飾りの画像の「元に戻す」
    signal undoRequested()

    readonly property real unit: Theme.uiScale
    readonly property int actionHeight: Math.max(38, Math.round(48 * unit))
    property bool menuBelow: false            // 「その他」を、バーの下へ開く(加速計測の画面はバーが上にある)
    property bool moreOpen: false
    function toggleEditNight() {
        root.editNight = !root.editNight
        if (root.panelMode === "decor" && root.pages) root.pages.decorationNight = root.editNight
    }

    property bool confirmReset: false
    Timer { id: resetTimer; interval: 4000; onTriggered: root.confirmReset = false }
    onMoreOpenChanged: confirmReset = false
    onVisibleChanged: moreOpen = false
    onEnabledChanged: moreOpen = false
    onPanelModeChanged: moreOpen = false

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
                visible: b.icon !== ""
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

    // ---- ウィジェット: いつも同じ 4 つのボタンと、やり方の説明 ----
    Item {
        id: tileView
        visible: root.panelMode === "widgets"
        anchors.fill: parent
        readonly property real gap: 8 * root.unit
        readonly property real cellW: Math.min(150 * root.unit, (width - 3 * gap) / 4)
        readonly property real hintW: width - 4 * (cellW + gap)
        DockTile {
            id: addTile
            width: tileView.cellW; height: parent.height
            info: ({ icon: "add", text: "追加", on: true })
            onClicked: { root.moreOpen = false; root.addRequested() }
        }
        DockTile {
            x: tileView.cellW + tileView.gap
            width: tileView.cellW; height: parent.height
            info: ({ icon: "undo", text: "元に戻す", off: !root.history || !root.history.canUndo })
            onClicked: root.history.undo()
        }
        DockTile {
            x: 2 * (tileView.cellW + tileView.gap)
            width: tileView.cellW; height: parent.height
            info: ({ icon: "redo", text: "やり直す", off: !root.history || !root.history.canRedo })
            onClicked: root.history.redo()
        }
        Column {
            id: hints
            visible: tileView.hintW > 190 * root.unit
            x: 3 * (tileView.cellW + tileView.gap) + 14 * root.unit
            width: tileView.hintW - 20 * root.unit
            anchors.verticalCenter: parent.verticalCenter
            spacing: 3 * root.unit
            Repeater {
                model: [{ icon: "open_with", text: "ドラッグで移動" },
                        { icon: "open_in_full", text: "右下の角で大きさを変える" },
                        { icon: "touch_app", text: "押すと 設定・複製・削除" }]
                Row {
                    required property var modelData
                    spacing: 8 * root.unit
                    MaterialIcon { anchors.verticalCenter: parent.verticalCenter; name: modelData.icon; size: 21 * root.unit; color: Theme.accent }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: hints.width - 29 * root.unit
                        fontSizeMode: Text.HorizontalFit; minimumPixelSize: 9
                        font.family: Theme.fontFamily; font.pixelSize: 18 * root.unit; color: Theme.textPrimary
                        text: modelData.text
                    }
                }
            }
        }
        DockTile {
            anchors.right: parent.right
            width: tileView.cellW; height: parent.height
            info: ({ icon: "more_horiz", text: "その他", on: root.moreOpen })
            onClicked: root.moreOpen = !root.moreOpen
        }
    }

    // ---- 「その他」 ----
    MouseArea {   // 外を押したら閉じる
        visible: root.moreOpen
        x: -4000; y: -4000; width: 9000; height: 9000
        onClicked: root.moreOpen = false
    }
    Panel {
        id: more
        visible: root.moreOpen
        anchors.right: parent.right
        y: root.menuBelow ? root.height + 8 * root.unit : -height - 8 * root.unit
        width: Math.min(root.width, 540 * root.unit)
        height: moreColumn.height + 20 * root.unit
        radius: Theme.radius + 8
        border.width: 2
        border.color: Theme.accent
        MouseArea { anchors.fill: parent }
        component MoreRow: Rectangle {
            id: moreRow
            property string icon: ""
            property string text: ""
            property bool on: false
            property bool danger: false
            signal clicked()
            readonly property color tone: danger ? Theme.error : Theme.accent
            width: moreColumn.width
            height: 62 * root.unit
            radius: Theme.radius + 2
            color: Theme.mix(Theme.panel, tone, moreMouse.pressed ? 0.35 : on ? 0.16 : 0)
            border.width: on ? 2 : 0
            border.color: tone
            MaterialIcon { id: moreIcon; x: 14 * root.unit; anchors.verticalCenter: parent.verticalCenter; name: moreRow.icon; size: 30 * root.unit; color: moreRow.tone }
            Text {
                anchors { left: moreIcon.right; leftMargin: 14 * root.unit; right: parent.right; rightMargin: 10 * root.unit; verticalCenter: parent.verticalCenter }
                fontSizeMode: Text.HorizontalFit; minimumPixelSize: 9
                font.family: Theme.fontFamily; font.pixelSize: 21 * root.unit; font.bold: true; color: Theme.textPrimary
                text: moreRow.text
            }
            MouseArea { id: moreMouse; anchors.fill: parent; onClicked: moreRow.clicked() }
        }
        Column {
            id: moreColumn
            x: 10 * root.unit; y: 10 * root.unit
            width: parent.width - 2 * x
            spacing: 4 * root.unit
            MoreRow {
                icon: "library_add_check"; text: "複数選んで、まとめて変える"; on: root.multiSelect
                onClicked: { root.moreOpen = false; root.multiSelectRequested(!root.multiSelect) }
            }
            Item {
                width: parent.width; height: 62 * root.unit
                MaterialIcon { id: lookIcon; x: 14 * root.unit; anchors.verticalCenter: parent.verticalCenter; name: "opacity"; size: 30 * root.unit; color: Theme.accent }
                Text {
                    anchors { left: lookIcon.right; leftMargin: 14 * root.unit; right: lookRow.left; rightMargin: 8 * root.unit; verticalCenter: parent.verticalCenter }
                    fontSizeMode: Text.HorizontalFit; minimumPixelSize: 9
                    font.family: Theme.fontFamily; font.pixelSize: 21 * root.unit; font.bold: true; color: Theme.textPrimary
                    text: "中身の見せ方"
                }
                Row {
                    id: lookRow
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    spacing: 6 * root.unit
                    Repeater {
                        model: [{ id: "normal", text: "普通" }, { id: "half", text: "半透明" }, { id: "frame", text: "枠だけ" }]
                        BarButton {
                            required property var modelData
                            text: modelData.text
                            tone: root.editLook === modelData.id ? "accent" : "normal"
                            onClicked: root.editLookRequested(modelData.id)
                        }
                    }
                }
            }
            MoreRow { visible: !root.placeOnly && root.pages !== null; icon: "image"; text: "飾りの画像を置く"; onClicked: root.panelModeRequested("decor") }
            MoreRow { visible: !root.placeOnly; icon: "palette"; text: "見た目(テーマ・背景など)を変える"; onClicked: { root.moreOpen = false; root.lookRequested() } }
            MoreRow {
                icon: "restart_alt"; danger: true; on: root.confirmReset
                text: root.confirmReset ? "もう一度押すと、初期配置に戻します" : "初期配置に戻す"
                onClicked: {
                    if (!root.confirmReset) { root.confirmReset = true; resetTimer.restart(); return }
                    root.moreOpen = false
                    if (root.area) root.area.resetLayout()
                }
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
