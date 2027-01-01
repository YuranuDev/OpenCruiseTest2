// バー: どの画面でも同じ場所に出ている、時刻・お知らせ・画面を移るボタン・音量の列(設定「画面と見た目 > 画面 > バーの位置」で 左 / 右 / 下)。
//   左・右: 上から 時刻 → 状態とベル → ボタン → 音量。 下: 左から同じ順。
//   ボタンは uiSettings.barActions(QuickActions の id。8 個まで)。長押しで、ボタンを選ぶ画面(ActionPicker)。
//   時刻を押すとクイックパネル。音量は、押すとスライダー(VolumeOsd)、上下に払うとその場で変わる。
//   警告音が鳴っている間は、音量の場所が「警告を止める」(赤)に変わる。
// Main.qml の rotor の中に置く。各画面はこの分だけ狭くなる(重ならない)。
import QtQuick
import OpenCruise

Rectangle {
    id: root
    /// 置く側: 1 = 左 / 2 = 右 / 3 = 下
    property int edge: 2
    /// 今の画面(QuickActions の id。そのボタンを選んだ色にする)
    property string screenId: "home"
    /// 画面を移るボタンを使えるか(バックカメラが出ている間は、音量だけにする)
    property bool navEnabled: true
    signal clockClicked()
    signal volumeClicked()
    signal volumeStep(int dir)
    signal editRequested()

    readonly property bool atBottom: edge === 3
    readonly property real u: Theme.uiScale
    readonly property real pad: 8 * u
    readonly property real gap: 5 * u
    readonly property var actions: QuickActions.visibleOf(uiSettings.barActions)
    readonly property bool alarm: WarningAlarm.soundingCount > 0

    color: Theme.panel
    // 画面の中身の側の線
    Rectangle {
        color: Theme.panelBorder
        x: root.edge === 1 ? root.width - width : 0
        y: 0
        width: root.atBottom ? root.width : 1
        height: root.atBottom ? 1 : root.height
    }
    MouseArea { anchors.fill: parent }   // 隙間のタッチを、下の画面へ通さない

    // ---------------------------------------------------------------- 時刻・状態
    Item {
        id: info
        x: root.pad
        y: root.atBottom ? 0 : root.pad
        width: root.atBottom ? 148 * root.u : root.width - 2 * root.pad
        height: root.atBottom ? root.height : 84 * root.u
        Text {
            id: time
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.verticalCenter; bottomMargin: -4 * root.u }
            font.family: Theme.numberFontFamily
            font.pixelSize: 36 * root.u
            font.bold: true
            color: timeMouse.pressed ? Theme.accent : Theme.textPrimary
            text: clock.timeText
        }
        MouseArea {
            id: timeMouse
            anchors { left: parent.left; right: parent.right; top: parent.top; bottom: status.top }
            onClicked: root.clockClicked()
        }
        // スマホ・Wi-Fi の状態と、ベル。注意・警告のマークが出ている間は、場所を空けるため状態を隠す
        Row {
            id: status
            anchors { horizontalCenter: parent.horizontalCenter; top: time.bottom; topMargin: -2 * root.u }
            height: 38 * root.u
            spacing: 7 * root.u
            readonly property bool marks: AlertRules.activeList.length > 0
            MaterialIcon {
                visible: !status.marks
                anchors.verticalCenter: parent.verticalCenter
                size: 23 * root.u
                name: androidAuto.stateKey === "streaming" ? "mdi:cellphone-play"
                      : (androidAuto.stateKey === "connected" || androidAuto.stateKey === "connecting") ? "mdi:cellphone-link"
                      : androidAuto.stateKey === "waiting" ? "mdi:cellphone-link-off" : "mdi:cellphone-remove"
                color: Theme.stateColor(androidAuto.stateKey)
                MouseArea {
                    anchors { fill: parent; margins: -7 * root.u }
                    onClicked: notifications.show("Android Auto: " + androidAuto.stateText, androidAuto.detailText, 0, parent.name, 4000)
                }
            }
            MaterialIcon {
                visible: !status.marks && wifi.available
                anchors.verticalCenter: parent.verticalCenter
                size: 23 * root.u
                name: wifi.connectedSsid !== "" ? "wifi" : "wifi_off"
                color: Theme.textSecondary
            }
            NotificationBell { anchors.verticalCenter: parent.verticalCenter; size: 36 * root.u }
        }
    }

    // ---------------------------------------------------------------- 画面を移るボタン
    Item {
        id: buttons
        x: root.atBottom ? info.x + info.width + root.gap : root.pad
        y: root.atBottom ? root.pad : info.y + info.height + root.gap
        width: root.atBottom ? volume.x - x - root.gap * 2 : root.width - 2 * root.pad
        height: root.atBottom ? root.height - 2 * root.pad : volume.y - y - root.gap
        opacity: root.navEnabled ? 1 : 0.35
        enabled: root.navEnabled
        readonly property int count: root.actions.length
        // 左・右: 1 つの高さは 86 まで。下: 1 つの幅は 190 まで(少ないときは中央に寄せる)
        readonly property real cell: count === 0 ? 0 : root.atBottom ? Math.min(190 * root.u, (width - (count - 1) * root.gap) / count)
                                                                    : Math.min(86 * root.u, (height - (count - 1) * root.gap) / count)
        readonly property real start: root.atBottom ? (width - count * cell - (count - 1) * root.gap) / 2 : 0
        Repeater {
            model: buttons.count   // 数だけを渡す(状態が変わるたびに、押しているボタンを作り直さない)
            Rectangle {
                id: btn
                required property int index
                readonly property string actionId: root.actions[index] || ""
                readonly property var item: QuickActions.find(actionId) || ({ title: "", icon: "" })
                readonly property var st: actionId !== "" ? QuickActions.stateOf(actionId) : ({})
                // 画面のボタンは、今その画面にいるか。ほかは、動いているか(録画中・計測中・消音中など)
                readonly property bool here: actionId === root.screenId
                readonly property bool lit: here || (st.on === true && (st.alert === true || actionId === "race" || actionId === "mute" || actionId === "reverseView"))
                readonly property color tone: st.alert === true ? Theme.error : Theme.accent
                x: root.atBottom ? buttons.start + index * (buttons.cell + root.gap) : 0
                y: root.atBottom ? 0 : index * (buttons.cell + root.gap)
                width: root.atBottom ? buttons.cell : buttons.width
                height: root.atBottom ? buttons.height : buttons.cell
                radius: Theme.radius + 4
                color: Theme.mix(Theme.panel, tone, mouse.pressed ? 0.35 : lit ? 0.16 : 0)
                border.width: lit || mouse.pressed ? 2 : 0
                border.color: tone
                opacity: st.off === true && !here ? 0.45 : 1
                scale: mouse.pressed ? 0.97 : 1
                Behavior on scale { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
                Column {
                    anchors.centerIn: parent
                    width: parent.width - 6 * root.u
                    spacing: 1 * root.u
                    MaterialIcon {
                        anchors.horizontalCenter: parent.horizontalCenter
                        name: btn.st.icon || btn.item.icon
                        size: Math.min(36 * root.u, btn.height * 0.44)
                        color: btn.tone
                    }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        font.family: Theme.fontFamily
                        font.pixelSize: Math.min((root.atBottom ? 18 : 16.5) * root.u, btn.height * 0.24)
                        font.bold: true
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: 9
                        elide: Text.ElideRight
                        color: Theme.textPrimary
                        text: btn.st.title || btn.item.title
                    }
                }
                // 新しい版があるなどの印
                Rectangle {
                    visible: btn.st.dot === true
                    anchors { right: parent.right; top: parent.top; margins: 10 * root.u }
                    width: 12 * root.u; height: width; radius: width / 2
                    color: Theme.warn
                }
                MouseArea {
                    id: mouse
                    anchors.fill: parent
                    pressAndHoldInterval: 600
                    onClicked: QuickActions.run(btn.actionId)
                    onPressAndHold: root.editRequested()
                }
            }
        }
    }

    // ---------------------------------------------------------------- 音量(警告音が鳴っている間は「警告を止める」)
    Rectangle {
        id: volume
        width: root.atBottom ? 122 * root.u : root.width - 2 * root.pad
        height: root.atBottom ? root.height - 2 * root.pad : 84 * root.u
        x: root.atBottom ? root.width - width - root.pad : root.pad
        y: root.height - height - root.pad
        radius: Theme.radius + 4
        property real blink: 1
        SequentialAnimation on blink {
            running: root.alarm
            loops: Animation.Infinite
            NumberAnimation { to: 0.45; duration: 380; easing.type: Easing.InOutSine }
            NumberAnimation { to: 1.0; duration: 380; easing.type: Easing.InOutSine }
            onRunningChanged: if (!running) volume.blink = 1
        }
        color: root.alarm ? Theme.mix(Theme.panel, Theme.error, volMouse.pressed ? 1 : 0.4 + 0.6 * blink)
                          : Theme.mix(Theme.background, Theme.accent, volMouse.pressed ? 0.3 : 0)
        border.width: root.alarm ? 2 : 1
        border.color: root.alarm ? Theme.error : Theme.panelBorder
        Column {
            anchors.centerIn: parent
            width: parent.width - 6 * root.u
            MaterialIcon {
                anchors.horizontalCenter: parent.horizontalCenter
                name: root.alarm ? "notifications_off" : audioSettings.masterVolume === 0 ? "volume_off" : audioSettings.masterVolume < 50 ? "volume_down" : "volume_up"
                size: 32 * root.u
                color: root.alarm ? "#ffffff" : audioSettings.masterVolume === 0 ? Theme.textSecondary : Theme.accent
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                font.family: root.alarm ? Theme.fontFamily : Theme.numberFontFamily
                font.pixelSize: (root.alarm ? 16 : 24) * root.u
                font.bold: true
                color: root.alarm ? "#ffffff" : Theme.textPrimary
                text: root.alarm ? "警告を止める" : audioSettings.masterVolume
            }
        }
        MouseArea {
            id: volMouse
            anchors.fill: parent
            preventStealing: true
            property real from: 0
            property bool moved: false
            property bool wasAlarm: false
            onPressed: (m) => { from = m.y; moved = false; wasAlarm = root.alarm }
            // 上へ払うと大きく、下へ払うと小さく(指を置いたまま続けて変えられる)
            onPositionChanged: (m) => {
                if (!pressed || wasAlarm) return
                const step = 16 * root.u
                while (Math.abs(m.y - from) >= step) {
                    const dir = m.y < from ? 1 : -1
                    from -= dir * step
                    moved = true
                    root.volumeStep(dir)
                }
            }
            onReleased: if (!moved) { if (wasAlarm) WarningAlarm.acknowledgeAll(); else root.volumeClicked() }
        }
    }
}
