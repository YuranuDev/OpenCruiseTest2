// 通知履歴パネル。ベルボタン(NotificationBell)で開閉する。Main.qml に 1 つだけ置く(全画面を覆い、外側タップで閉じる)。
// 履歴に載るのは、ポップアップが操作されずに消えた通知だけ(NotificationManager を参照)。新しい順。
// 注意・警告の状態(AlertRules)が出ている間は、いちばん上に「いま出ている注意・警告」を並べる(今の値つき。直ると消える)。
// ベルの横の注意・警告のマークと同じ内容で、「すべて削除」では消えない。
import QtQuick
import OpenCruise

Item {
    id: root
    property int edge: 2             // バーの位置(1 = 左 / 2 = 右 / 3 = 下)
    visible: opacity > 0
    opacity: notifications.historyOpen ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 180 } }

    function levelColor(level) {
        switch (level) {
        case 1: return Theme.ok
        case 2: return Theme.warn
        case 3: return Theme.error
        default: return Theme.accent
        }
    }

    // いま出ている注意・警告の値を、開いている間だけ 0.5 秒ごとに書き換える
    property int liveTick: 0
    Timer {
        interval: 500; repeat: true
        running: notifications.historyOpen && AlertRules.activeList.length > 0
        onTriggered: ++root.liveTick
    }
    // 開くたびに、いちばん上(いま出ている注意・警告)から見せる
    Connections {
        target: notifications
        function onHistoryOpenChanged() { if (notifications.historyOpen) list.positionViewAtBeginning() }
    }

    // 外側は暗くして、タップで閉じる
    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 0.45
        MouseArea {
            anchors.fill: parent
            onClicked: notifications.historyOpen = false
        }
    }

    Rectangle {
        id: card
        // ベルのあるバーの側に寄せる(左・右のバーは上、下のバーは左下)
        x: root.edge === 2 ? parent.width - width - Theme.margin : Theme.margin
        y: root.edge === 3 ? parent.height - height - Theme.margin : Theme.margin
        width: Math.min(parent.width - 2 * Theme.margin, 540)
        height: Math.min(parent.height - 2 * Theme.margin, 620)
        radius: Theme.radius
        color: Theme.panel
        border.width: 1
        border.color: Theme.panelBorder

        // カード内のタップは外側へ伝えない(閉じてしまわないように)
        MouseArea { anchors.fill: parent }

        Item {
            id: head
            anchors { top: parent.top; left: parent.left; right: parent.right; margins: 16 }
            height: 52

            Text {
                anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                font.family: Theme.fontFamily
                text: "通知履歴"
                color: Theme.textPrimary
                font.pixelSize: 26
                font.bold: true
            }
            Row {
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                spacing: 10
                ActionButton {
                    visible: notifications.history.count > 0
                    text: "すべて削除"
                    onClicked: notifications.history.clear()
                }
                ActionButton {
                    text: "閉じる"
                    onClicked: notifications.historyOpen = false
                }
            }
        }

        ListView {
            id: list
            anchors { top: head.bottom; topMargin: 12; left: parent.left; right: parent.right; bottom: parent.bottom
                      leftMargin: 16; rightMargin: 16; bottomMargin: 16 }
            model: notifications.history
            spacing: 10
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            readonly property real titleFontSize: Math.max(17, Math.min(21, width * 0.04))
            readonly property real timeFontSize: Math.max(14, Math.min(17, width * 0.032))
            readonly property real messageFontSize: Math.max(15, Math.min(19, width * 0.036))

            // いま出ている注意・警告(履歴と一緒にスクロールする)
            header: Column {
                id: activeColumn
                width: ListView.view.width
                visible: AlertRules.activeList.length > 0
                height: visible ? implicitHeight : 0
                spacing: 10
                bottomPadding: 10

                Text {
                    font.family: Theme.fontFamily
                    text: "いま出ている注意・警告"
                    color: Theme.textSecondary
                    font.pixelSize: list.messageFontSize
                    font.bold: true
                }
                Repeater {
                    model: AlertRules.activeList
                    Rectangle {
                        id: activeItem
                        required property var modelData
                        readonly property color tone: modelData.level === "warn" ? Theme.error : Theme.warn
                        width: activeColumn.width
                        height: activeRow.implicitHeight + 24
                        radius: Theme.radius
                        color: Theme.mix(Theme.panel, tone, 0.14)     // 履歴と見分けられるように、地の色を付ける
                        border.width: 2
                        border.color: tone

                        Row {
                            id: activeRow
                            x: 14; y: 12
                            width: parent.width - 28
                            spacing: 12
                            MaterialIcon {
                                anchors.verticalCenter: parent.verticalCenter
                                name: "warning"
                                size: 34
                                color: activeItem.tone
                            }
                            Column {
                                width: parent.width - 34 - 12
                                spacing: 2
                                Item {
                                    width: parent.width
                                    height: activeTitle.implicitHeight
                                    Text {
                                        id: activeTitle
                                        anchors { left: parent.left; right: activeTime.left; rightMargin: 10 }
                                        font.family: Theme.fontFamily
                                        text: activeItem.modelData.title
                                        color: Theme.textPrimary
                                        font.pixelSize: list.titleFontSize
                                        font.bold: true
                                        wrapMode: Text.WordWrap
                                        maximumLineCount: 2
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        id: activeTime
                                        anchors { right: parent.right; baseline: activeTitle.baseline }
                                        font.family: Theme.fontFamily
                                        text: Qt.formatTime(new Date(activeItem.modelData.since), "HH:mm") + " から"
                                        color: Theme.textSecondary
                                        font.pixelSize: list.timeFontSize
                                    }
                                }
                                Text {
                                    font.family: Theme.fontFamily
                                    width: parent.width
                                    text: { root.liveTick; return AlertRules.liveText(activeItem.modelData.rule) }
                                    visible: text !== ""
                                    color: Theme.textPrimary
                                    font.pixelSize: list.messageFontSize
                                    wrapMode: Text.WordWrap
                                    maximumLineCount: 4
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }
                }
                Text {
                    visible: notifications.history.count > 0
                    topPadding: 6
                    font.family: Theme.fontFamily
                    text: "これまでの通知"
                    color: Theme.textSecondary
                    font.pixelSize: list.messageFontSize
                    font.bold: true
                }
            }

            delegate: Rectangle {
                width: ListView.view.width
                height: row.implicitHeight + 24
                radius: Theme.radius
                color: Theme.background
                border.width: 1
                border.color: root.levelColor(level)

                Row {
                    id: row
                    x: 14; y: 12
                    width: parent.width - 28
                    spacing: 12

                    MaterialIcon {
                        name: icon
                        size: 32
                        color: root.levelColor(level)
                    }
                    Column {
                        width: parent.width - 32 - 12
                        spacing: 2
                        Row {
                            width: parent.width
                            Text {
                                font.family: Theme.fontFamily
                                width: parent.width - timeLabel.implicitWidth - 10
                                text: title
                                color: Theme.textPrimary
                                font.pixelSize: list.titleFontSize
                                font.bold: true
                                elide: Text.ElideRight
                            }
                            Item { width: 10; height: 1 }
                            Text {
                                id: timeLabel
                                font.family: Theme.fontFamily
                                text: timeText
                                color: Theme.textSecondary
                                font.pixelSize: list.timeFontSize
                            }
                        }
                        Text {
                            font.family: Theme.fontFamily
                            width: parent.width
                            visible: message.length > 0
                            text: message
                            color: Theme.textSecondary
                            font.pixelSize: list.messageFontSize
                            wrapMode: Text.WordWrap
                            maximumLineCount: 4
                            elide: Text.ElideRight
                        }
                    }
                }
            }
        }

        Text {
            anchors.centerIn: list
            visible: notifications.history.count === 0 && AlertRules.activeList.length === 0
            font.family: Theme.fontFamily
            text: "通知はありません"
            color: Theme.textSecondary
            font.pixelSize: 20
        }
    }
}
