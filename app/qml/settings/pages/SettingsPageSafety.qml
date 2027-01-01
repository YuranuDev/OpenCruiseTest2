// 設定「車両 > 安全装置」: 走行中に画面の操作を止める仕組み(DrivingLock)のオン・オフ。
//   切るときは、警告を出して、もう一度押したときだけ切る(うっかり切らないように)。戻すのはすぐ。
import QtQuick
import OpenCruise

SettingsPage {
    id: page
    property bool asking: false
    readonly property real u: Theme.uiScale

    SettingsSection {
        title: "走行中の安全装置"
        icon: "security"

        SettingsRow {
            label: "走行中は操作を止める"
            keepDescription: true
            description: uiSettings.drivingLock ? "5 km/h 以上で走っている間は、下の操作を使えなくします" : "解除中: 走行中も、すべての操作ができます"
            SettingsSwitch {
                checked: uiSettings.drivingLock
                onToggled: (v) => { if (v) { uiSettings.drivingLock = true; page.asking = false } else page.asking = true }
            }
        }

        // ---- 切る前の警告 ----
        Rectangle {
            visible: page.asking && uiSettings.drivingLock
            width: parent.width
            height: visible ? warnColumn.implicitHeight + 36 * page.u : 0
            radius: Theme.radius + 4
            color: Theme.mix(Theme.panel, Theme.error, 0.1)
            border.width: 2
            border.color: Theme.error
            Column {
                id: warnColumn
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18 * page.u }
                spacing: 12 * page.u
                Row {
                    spacing: 12 * page.u
                    MaterialIcon { anchors.verticalCenter: parent.verticalCenter; name: "warning"; size: 40 * page.u; color: Theme.error }
                    Text { anchors.verticalCenter: parent.verticalCenter; font.family: Theme.fontFamily; font.pixelSize: 25 * page.u; font.bold: true; color: Theme.textPrimary; text: "安全装置を解除しますか?" }
                }
                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    font.family: Theme.fontFamily; font.pixelSize: 20 * page.u; color: Theme.textPrimary
                    text: "解除すると、走行中も文字の入力や録画の再生などができるようになります。運転中に画面を見続けたり操作したりすると、事故につながるおそれがあり、法律でも禁止されています。"
                          + "走行中は同乗者だけが操作してください。"
                }
                Flow {
                    width: parent.width
                    spacing: 12 * page.u
                    RaceButton { icon: "arrow_back"; text: "解除しない"; filled: true; onClicked: page.asking = false }
                    RaceButton { icon: "lock_open"; text: "分かったうえで解除する"; tone: Theme.error; selected: true; onClicked: { page.asking = false; uiSettings.drivingLock = false } }
                }
            }
        }

        SettingsInfoRow { label: "止める操作"; value: "設定を探す文字の入力 ・ ボタンを選ぶ画面 ・ 見本を見ながら変える画面 ・ 録画の再生" }
        SettingsInfoRow {
            label: "今の状態"
            value: !motion.speedAvailable ? "車速のデータがないため、止めていません"
                 : motion.speedMock ? "ダミーの車速のため、止めていません"
                 : DrivingLock.locked ? "走行中のため、止めています" : DrivingLock.driving ? "走行中(解除中)" : "停車中"
        }
        SettingsNote { text: "アップデートは、この設定に関係なく、走行中は始めません。" }
    }
}
