// レース画面の「カメラ」: カメラの映像を大きく出し、タイム・ベストとの差・コースの図・速度・回転数・G を重ねる。
// カメラは、カメラ画面のシーン(録画と同じ)の、いちばん後ろのカメラを使う。
import QtQuick
import QtMultimedia
import OpenCruise
import "RaceText.js" as Txt

Rectangle {
    id: root
    color: "#101216"
    radius: Theme.radius
    clip: true
    readonly property real u: Theme.uiScale
    property real shown: 0
    property var held: null
    readonly property var cameraItem: {
        try { return (JSON.parse(cameraStudio.sceneJson || "[]") || []).find(i => i.kind === "camera") || null } catch (e) { return null }
    }
    readonly property string cameraId: cameraItem ? cameraItem.id : ""
    readonly property string cameraState: cameraItem ? cameraStudio.cameraStates[cameraItem.deviceId || ""] || "off" : "none"

    Timer { interval: 33; repeat: true; running: root.visible && race.state === "running"; onTriggered: root.shown = race.elapsed() }
    Timer { id: holdTimer; interval: 4000; onTriggered: root.held = null }
    Connections {
        target: race
        function onLapFinished(number, time, best, valid) { root.held = { number: number, time: time, best: best }; holdTimer.restart() }
        function onStateChanged() { root.held = null; root.shown = 0 }
    }
    property string attached: ""
    function attach() {
        const want = visible ? cameraId : ""
        if (attached === want) return
        if (attached !== "") cameraStudio.detachPreview(attached, video.videoSink)
        attached = want
        if (want !== "") cameraStudio.attachPreview(want, video.videoSink)
    }
    onVisibleChanged: attach()
    onCameraIdChanged: attach()
    Component.onCompleted: attach()
    Component.onDestruction: if (attached !== "") cameraStudio.detachPreview(attached, video.videoSink)

    VideoOutput { id: video; anchors.fill: parent; fillMode: VideoOutput.PreserveAspectCrop }
    Column {
        anchors.centerIn: parent
        visible: root.cameraState !== "active"
        spacing: 8 * root.u
        MaterialIcon { anchors.horizontalCenter: parent.horizontalCenter; name: "videocam_off"; size: 60 * root.u; color: "#9aa0a6" }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            font.family: Theme.fontFamily; font.pixelSize: 21 * root.u; color: "#9aa0a6"
            text: root.cameraState === "starting" ? "カメラを起動中…" : root.cameraState === "missing" ? "カメラが見つかりません" : root.cameraState === "error" ? "カメラを開けません" : "カメラの映像がありません"
        }
    }
    component Shade: Rectangle { color: Qt.rgba(0, 0, 0, 0.5); radius: 12 * root.u }

    // 左上: タイム
    Shade {
        id: timeBox
        anchors { left: parent.left; top: parent.top; margins: 16 * root.u }
        width: Math.min(400 * root.u, parent.width * 0.4)
        height: 178 * root.u
        color: root.held && root.held.best ? Qt.rgba(0.4, 0.18, 0.7, 0.72) : Qt.rgba(0, 0, 0, 0.5)
        Text {
            anchors { left: parent.left; top: parent.top; margins: 12 * root.u }
            font.family: Theme.fontFamily; font.pixelSize: 21 * root.u; font.bold: true; color: "#ffffff"
            text: root.held ? "LAP " + root.held.number + (root.held.best ? "  ベスト更新" : "") : race.state === "running" ? "LAP " + race.lapNumber : race.state === "waiting" ? "スタート待ち" : "計測前"
        }
        NumberText {
            anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 40 * root.u; margins: 12 * root.u }
            height: 68 * root.u
            bold: true; fit: true; pixelSize: 120; color: "#ffffff"
            text: root.held ? Txt.lap(root.held.time, 2) : race.state === "running" ? Txt.lap(root.shown, 2) : Txt.lap(-1)
        }
        RaceDelta {
            visible: root.held === null
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 12 * root.u }
            height: 54 * root.u
            onVideo: true
            textColor: "#ffffff"
            trackColor: Qt.rgba(1, 1, 1, 0.22)
        }
    }
    // 右上: コースの図
    Shade {
        anchors { right: parent.right; top: parent.top; margins: 16 * root.u }
        width: Math.min(230 * root.u, parent.width * 0.24); height: width
        RaceMap { anchors.fill: parent; lineColor: "#e8ebf0"; bandColor: Qt.rgba(0, 0, 0, 0.35) }
    }
    // 左下: G
    Shade {
        anchors { left: parent.left; bottom: parent.bottom; margins: 16 * root.u }
        width: 160 * root.u; height: 182 * root.u
        RaceGBall { anchors { fill: parent; margins: 10 * root.u } lineColor: Qt.rgba(1, 1, 1, 0.45); textColor: "#ffffff" }
    }
    // 右下: 速度・回転数
    Shade {
        id: speedBox
        anchors { right: parent.right; bottom: parent.bottom; margins: 16 * root.u }
        width: 290 * root.u; height: 146 * root.u
        readonly property real rpm: VehicleSignals.has("rpm") ? VehicleSignals.value("rpm") : 0
        NumberText {
            anchors { left: parent.left; right: kmh.left; top: parent.top; margins: 10 * root.u }
            height: 92 * root.u
            horizontalAlignment: Text.AlignRight
            bold: true; fit: true; pixelSize: 120; color: "#ffffff"
            text: VehicleSignals.has("speed") ? Math.round(VehicleSignals.value("speed")) : "--"
        }
        Text { id: kmh; anchors { right: parent.right; rightMargin: 14 * root.u; top: parent.top; topMargin: 70 * root.u } font.family: Theme.fontFamily; font.pixelSize: 19 * root.u; color: "#ffffff"; text: "km/h" }
        Rectangle {
            anchors { left: parent.left; right: rpmText.left; bottom: parent.bottom; margins: 14 * root.u; bottomMargin: 18 * root.u }
            height: 12 * root.u; radius: height / 2; color: Qt.rgba(1, 1, 1, 0.22)
            Rectangle {
                width: parent.width * Math.min(1, speedBox.rpm / (race.shiftTo * 1.1)); height: parent.height; radius: parent.radius
                color: speedBox.rpm >= race.shiftTo ? "#ff5c5c" : speedBox.rpm >= race.shiftFrom ? "#ffb74d" : "#5aa9ff"
            }
        }
        Text { id: rpmText; anchors { right: parent.right; rightMargin: 14 * root.u; bottom: parent.bottom; bottomMargin: 13 * root.u } width: 84 * root.u; horizontalAlignment: Text.AlignRight; font.family: Theme.numberFontFamily; font.pixelSize: 18 * root.u; font.bold: true; color: "#ffffff"; text: Math.round(speedBox.rpm / 10) * 10 + " rpm" }
    }
}
