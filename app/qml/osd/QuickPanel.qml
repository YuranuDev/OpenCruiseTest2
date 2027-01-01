// クイックパネル: どの画面の上にも、上から下りてくる操作のパネル(前の「下から出るメニュー」の代わり)。
//   開く: 画面の上の端から下へ払う / バーの時刻を押す / Windows キー・F10・Menu キー(全画面中は Esc も)
//   閉じる: 上へ払う / 外側を押す / 同じキー / Esc
//   中身: 音量・明るさのスライダー、タイル 8 つ(uiSettings.quickTiles。右上の「並べ替え」で選ぶ)、お知らせ、システム情報(設定「システム」で消せる)
// 上の端は、払う操作のために細く(16)受ける。Android Auto の全画面でも、その分だけは映像にタッチが届かない。
import QtQuick
import OpenCruise

Item {
    id: root
    readonly property real u: Theme.uiScale
    readonly property bool open: target > 0.5
    property real target: 0          // 開く先(0 / 1)
    property real reveal: 0          // 今どれだけ下りているか(0〜1)
    property bool allowed: true      // 起動画面・初期セットアップなどの間は開けない
    signal editRequested()
    signal settingsRequested()

    function show() {
        if (!allowed) return
        wifi.refresh(false)
        target = 1; slide.restart()
    }
    function hide() { if (target === 0 && reveal === 0) return; target = 0; slide.restart() }
    function toggle() { if (open) hide(); else show() }
    onAllowedChanged: if (!allowed && open) hide()
    NumberAnimation { id: slide; target: root; property: "reveal"; to: root.target; duration: 220; easing.type: Easing.OutCubic }

    // ---- 上の端: 下へ払うと、指に付いて下りてくる ----
    MouseArea {
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: 16 * root.u
        enabled: root.allowed && !root.open
        preventStealing: true
        property real from: 0
        property bool pulling: false
        onPressed: (m) => { from = m.y; pulling = false }
        onPositionChanged: (m) => {
            if (!pressed) return
            if (!pulling && m.y - from > 10 * root.u) { pulling = true; slide.stop(); wifi.refresh(false) }
            if (pulling) root.reveal = Math.max(0, Math.min(1, (m.y - from) / panel.height))
        }
        function finish() {
            if (!pulling) return
            pulling = false
            if (root.reveal > 0.22) { root.target = 1; slide.restart() } else root.hide()
        }
        onReleased: finish()
        onCanceled: finish()
    }

    Rectangle {
        anchors.fill: parent
        visible: root.reveal > 0
        color: "black"
        opacity: 0.55 * root.reveal
        MouseArea { anchors.fill: parent; onClicked: root.hide() }
    }

    Panel {
        id: panel
        readonly property real corner: 26 * root.u
        readonly property real inner: 20 * root.u
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(parent.width - 40 * root.u, 1040 * root.u)
        height: Math.min(parent.height - 40 * root.u, (systemStats.showInMenu ? 590 : 490) * root.u) + corner   // 上の角丸は画面の外へ逃がす
        y: -corner - height * (1 - root.reveal)
        visible: root.reveal > 0
        radius: corner
        MouseArea { anchors.fill: parent }

        Item {
            id: content
            anchors { fill: parent; margins: panel.inner; topMargin: panel.corner + 14 * root.u; bottomMargin: 30 * root.u }

            // ---- 見出し ----
            Item {
                id: head
                width: parent.width
                height: 48 * root.u
                Text {
                    anchors { left: parent.left; leftMargin: 4 * root.u; verticalCenter: parent.verticalCenter }
                    font.family: Theme.fontFamily; font.pixelSize: 21 * root.u
                    color: Theme.textSecondary
                    text: clock.dateText
                }
                Row {
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    spacing: 10 * root.u
                    component HeadButton: Panel {
                        id: hb
                        property string icon: ""
                        property string text: ""
                        signal clicked()
                        width: hbRow.implicitWidth + 32 * root.u; height: 46 * root.u; radius: height / 2
                        tintAmount: hbMouse.pressed ? 0.35 : 0
                        Row {
                            id: hbRow
                            anchors.centerIn: parent
                            spacing: 7 * root.u
                            MaterialIcon { anchors.verticalCenter: parent.verticalCenter; name: hb.icon; size: 24 * root.u; color: Theme.accent }
                            Text { anchors.verticalCenter: parent.verticalCenter; font.family: Theme.fontFamily; font.pixelSize: 17 * root.u; font.bold: true; color: Theme.textPrimary; text: hb.text }
                        }
                        MouseArea { id: hbMouse; anchors.fill: parent; onClicked: hb.clicked() }
                    }
                    HeadButton { icon: "swap_horiz"; text: "並べ替え"; onClicked: { root.hide(); root.editRequested() } }
                    HeadButton { icon: "settings"; text: "設定"; onClicked: { root.hide(); root.settingsRequested() } }
                }
            }

            // ---- 音量・明るさ ----
            Row {
                id: levels
                anchors { left: parent.left; top: head.bottom; topMargin: 10 * root.u; bottom: stats.visible ? stats.top : parent.bottom; bottomMargin: stats.visible ? 14 * root.u : 0 }
                width: 270 * root.u
                LevelSlider {
                    width: levels.width / 2; height: levels.height
                    label: "音量"; icon: audioSettings.masterVolume === 0 ? "volume_off" : "volume_up"
                    value: audioSettings.masterVolume
                    onMoved: (v) => audioSettings.masterVolume = v
                    onReleased: systemSound.play("click")
                }
                LevelSlider {
                    width: levels.width / 2; height: levels.height
                    label: "明るさ"; icon: "brightness_medium"
                    from: brightnessController.minimum
                    value: brightnessController.brightness
                    onMoved: (v) => brightnessController.brightness = v
                }
            }

            // ---- タイル ----
            Item {
                id: tiles
                anchors { left: levels.right; leftMargin: 14 * root.u; right: parent.right; top: levels.top; bottom: notice.top; bottomMargin: 12 * root.u }
                readonly property var ids: QuickActions.visibleOf(uiSettings.quickTiles)
                readonly property real gap: 11 * root.u
                Repeater {
                    model: tiles.ids.length
                    QuickTile {
                        required property int index
                        actionId: tiles.ids[index] || ""
                        width: (tiles.width - 3 * tiles.gap) / 4
                        height: (tiles.height - tiles.gap) / 2
                        x: (index % 4) * (width + tiles.gap)
                        y: Math.floor(index / 4) * (height + tiles.gap)
                        onRan: if (item.nav || actionId === "notices" || actionId === "reverseView") root.hide()
                        onDetailOpened: root.hide()
                    }
                }
                Text {
                    visible: tiles.ids.length === 0
                    anchors.centerIn: parent
                    font.family: Theme.fontFamily; font.pixelSize: 19 * root.u; color: Theme.textSecondary
                    text: "「並べ替え」で、ここに置くものを選べます"
                }
            }

            // ---- お知らせ: 注意・警告 → 新しい版 → 未読の通知、の順に 1 行だけ。押すと開く ----
            Rectangle {
                id: notice
                anchors { left: tiles.left; right: parent.right; bottom: levels.bottom }
                height: 74 * root.u
                radius: Theme.radius + 4
                readonly property var alerts: AlertRules.activeList
                readonly property bool isUpdate: alerts.length === 0 && QuickActions.stateOf("update").dot === true
                readonly property int unread: notifications.history.unreadCount
                readonly property color tone: AlertRules.activeWarnings > 0 ? Theme.error : alerts.length > 0 ? Theme.warn : Theme.accent
                color: Theme.mix(Theme.background, tone, noticeMouse.pressed ? 0.3 : alerts.length > 0 ? 0.14 : 0)
                border.width: 1
                border.color: alerts.length > 0 ? tone : Theme.panelBorder
                MaterialIcon {
                    id: noticeIcon
                    anchors { left: parent.left; leftMargin: 18 * root.u; verticalCenter: parent.verticalCenter }
                    name: notice.alerts.length > 0 ? "warning" : notice.isUpdate ? "system_update" : "notifications"
                    size: 32 * root.u
                    color: notice.tone
                }
                Text {
                    anchors { left: noticeIcon.right; leftMargin: 14 * root.u; right: noticeArrow.left; rightMargin: 10 * root.u; verticalCenter: parent.verticalCenter }
                    elide: Text.ElideRight
                    font.family: Theme.fontFamily; font.pixelSize: 20 * root.u
                    font.bold: notice.alerts.length > 0
                    color: notice.alerts.length > 0 || notice.isUpdate || notice.unread > 0 ? Theme.textPrimary : Theme.textSecondary
                    text: notice.alerts.length > 0 ? notice.alerts[0].title + (notice.alerts.length > 1 ? " ほか " + (notice.alerts.length - 1) + " 件" : "")
                        : notice.isUpdate ? "新しい版があります" : notice.unread > 0 ? "未読のお知らせが " + notice.unread + " 件あります" : "お知らせはありません"
                }
                MaterialIcon {
                    id: noticeArrow
                    anchors { right: parent.right; rightMargin: 14 * root.u; verticalCenter: parent.verticalCenter }
                    name: "chevron_right"; size: 30 * root.u; color: Theme.textSecondary
                }
                MouseArea {
                    id: noticeMouse
                    anchors.fill: parent
                    onClicked: { root.hide(); QuickActions.run(notice.isUpdate ? "update" : "notices") }
                }
            }

            SystemStatsStrip {
                id: stats
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                unit: root.u
                visible: systemStats.showInMenu
            }
        }

        // ---- 下の端: 上へ払うと閉じる ----
        MouseArea {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: 30 * root.u
            preventStealing: true
            property real from: 0
            onPressed: (m) => from = mapToItem(root, m.x, m.y).y
            onPositionChanged: (m) => {
                if (!pressed) return
                slide.stop()
                root.reveal = Math.max(0, Math.min(1, 1 - (from - mapToItem(root, m.x, m.y).y) / panel.height))
            }
            onReleased: if (root.reveal < 0.85) root.hide(); else { root.target = 1; slide.restart() }
            onCanceled: { root.target = 1; slide.restart() }
            onClicked: root.hide()
            Rectangle { anchors.centerIn: parent; width: 90 * root.u; height: 7 * root.u; radius: height / 2; color: Theme.panelBorder }
        }
    }
}
