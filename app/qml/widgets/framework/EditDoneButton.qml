// 編集モードの「完了」ボタン(画面の右上。初期画面と Android Auto 画面で共通)
import QtQuick
import OpenCruise

Rectangle {
    id: root
    signal clicked()
    height: 48
    width: row.implicitWidth + 40
    radius: height / 2
    color: Theme.mix(Theme.accentFill, "#000000", mouse.pressed ? 0.2 : 0)
    scale: mouse.pressed ? 0.97 : 1
    Row {
        id: row
        anchors.centerIn: parent
        spacing: 6
        MaterialIcon { anchors.verticalCenter: parent.verticalCenter; name: "check"; size: 26; color: Theme.textOnAccent }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            font.family: Theme.fontFamily
            font.pixelSize: 21
            font.bold: true
            color: Theme.textOnAccent
            text: "完了"
        }
    }
    MouseArea { id: mouse; anchors.fill: parent; onClicked: root.clicked() }
}
