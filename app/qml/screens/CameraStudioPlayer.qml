// 録画した動画の再生と、写真の表示(カメラ画面の「録画ファイル」から開く。画面いっぱいに重ねる)。
//  - 再生 / 一時停止・10 秒戻る/進む・コマ送り・速さ・頭出し(つまみ)・前後のファイル。映像を押すと再生 / 一時停止
//  - 車のデータ(CSV)があれば、今の場面の車速・回転数などと、軌跡の上の位置を出す
//  - 走っている間(5 km/h 以上)は映像を出さない(ダミーの車速のときは止めない)
// 再生は C++ の cameraStudio.player(StudioPlayer)が行う。
import QtQuick
import QtMultimedia
import OpenCruise

Rectangle {
    id: root
    visible: path !== ""
    color: "#000000"
    property string path: ""
    readonly property real u: Theme.uiScale
    readonly property var player: cameraStudio.player
    readonly property var files: cameraStudio.recordings.filter(r => !r.recording)
    readonly property int index: { for (let i = 0; i < files.length; ++i) if (files[i].path === path) return i; return -1 }
    readonly property var entry: index >= 0 ? files[index] : null
    readonly property bool photo: entry !== null && entry.photo
    // 走行中か(本物の車速が分かるときだけ)
    readonly property bool driving: motion.speedAvailable && !motion.speedMock && motion.speedKmh >= 5
    property bool showData: true
    property real dragging: -1        // つまみを動かしている間の位置 [秒](動かしていなければ -1)

    function open(p) {
        path = p
        dragging = -1
        if (photo) { player.close(); return }
        if (player.open(p) && !driving) player.play()
    }
    function close() { player.close(); path = "" }
    function move(dir) {      // 一覧は新しい順なので、「次」は新しい方へ
        const n = index - dir
        if (n >= 0 && n < files.length) open(files[n].path)
    }
    onDrivingChanged: if (driving) player.pause()
    Component.onDestruction: player.setVideoSink(null)
    onEntryChanged: if (path !== "" && entry === null) close()   // 消された

    function timeText(sec) {
        const s = Math.max(0, Math.floor(sec))
        return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0")
    }

    MouseArea { anchors.fill: parent }   // 下の画面へタッチを通さない

    Item {
        id: view
        anchors { left: parent.left; right: parent.right; top: topBar.bottom; bottom: controls.top }
        VideoOutput {
            id: video
            // データを出している間は、映像に重ねずに横へ並べる
            anchors { fill: parent; rightMargin: dataBox.visible ? dataBox.width + 20 * root.u : 0 }
            visible: !root.photo && !root.driving
            Component.onCompleted: root.player.setVideoSink(video.videoSink)
        }
        Image {
            anchors.fill: parent
            visible: root.photo && !root.driving
            source: visible && root.entry ? root.entry.url : ""
            fillMode: Image.PreserveAspectFit
            asynchronous: true
        }
        MouseArea { anchors.fill: parent; enabled: !root.photo && !root.driving; onClicked: root.player.toggle() }
        Column {
            anchors.centerIn: parent
            spacing: 10 * root.u
            visible: root.driving || (!root.photo && root.player.state === "error")
            MaterialIcon { anchors.horizontalCenter: parent.horizontalCenter; name: root.driving ? "directions_car" : "error"; size: 64 * root.u; color: "#c0c4ca" }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                font.family: Theme.fontFamily; font.pixelSize: 24 * root.u; font.bold: true; color: "#ffffff"
                text: root.driving ? "走行中は表示しません(停車すると見られます)" : "この動画を再生できません"
            }
        }

        // ---- 車のデータ ----
        Rectangle {
            id: dataBox
            visible: root.showData && !root.photo && !root.driving && root.player.hasData
            anchors { right: parent.right; top: parent.top; margins: 10 * root.u }
            width: 230 * root.u
            height: dataCol.height + 24 * root.u
            radius: Theme.radius
            color: Qt.rgba(0, 0, 0, 0.6)
            border.color: Qt.rgba(1, 1, 1, 0.25)
            readonly property var v: root.player.values
            function num(id, dec) { return v[id] === undefined ? "--" : Number(v[id]).toFixed(dec) }
            Column {
                id: dataCol
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 * root.u }
                spacing: 6 * root.u
                Canvas {
                    id: map
                    visible: root.player.track.length > 1
                    width: parent.width
                    height: visible ? width * 0.8 : 0
                    readonly property var pts: root.player.track
                    readonly property string key: JSON.stringify([pts.length, width, dataBox.v.lat || 0, dataBox.v.lon || 0])
                    onKeyChanged: requestPaint()
                    onPaint: {
                        const c = getContext("2d")
                        c.reset()
                        const s = Math.min(width, height) * 0.86
                        const px = (p) => (width - s) / 2 + p.x * s, py = (p) => (height - s) / 2 + p.y * s
                        c.lineWidth = 3 * root.u
                        c.lineJoin = "round"
                        c.strokeStyle = "#ffffff"
                        c.beginPath()
                        for (let i = 0; i < pts.length; ++i) { if (i) c.lineTo(px(pts[i]), py(pts[i])); else c.moveTo(px(pts[i]), py(pts[i])) }
                        c.stroke()
                        const p = root.player.trackPoint
                        if (p.x === undefined) return
                        c.fillStyle = "#ff8a00"
                        c.strokeStyle = "#000000"
                        c.lineWidth = 2
                        c.beginPath()
                        c.arc(px(p), py(p), 7 * root.u, 0, 2 * Math.PI)
                        c.fill()
                        c.stroke()
                    }
                }
                Repeater {
                    model: [{ id: "speed", t: "速度", u: "km/h", d: 0 }, { id: "rpm", t: "回転数", u: "rpm", d: 0 }, { id: "boost", t: "ターボ圧", u: "bar", d: 2 },
                            { id: "coolant", t: "水温", u: "℃", d: 0 }, { id: "longG", t: "前後 G", u: "G", d: 2 }, { id: "latG", t: "左右 G", u: "G", d: 2 }]
                    Item {
                        required property var modelData
                        width: dataCol.width
                        height: 26 * root.u
                        visible: dataBox.v[modelData.id] !== undefined
                        Text { anchors { left: parent.left; verticalCenter: parent.verticalCenter } font.family: Theme.fontFamily; font.pixelSize: 16 * root.u; color: "#cfd3d8"; text: modelData.t }
                        Text { anchors { right: parent.right; verticalCenter: parent.verticalCenter } font.family: Theme.numberFontFamily; font.pixelSize: 20 * root.u; font.bold: true; color: "#ffffff"
                               text: dataBox.num(modelData.id, modelData.d) + " " + modelData.u }
                    }
                }
            }
        }
    }

    component PlayButton: Rectangle {
        id: b
        property string icon: ""
        property string text: ""
        property bool on: false
        property bool off: false
        property real size: 64
        signal clicked()
        readonly property real u: Theme.uiScale
        height: size * u
        width: Math.max(height, row.implicitWidth + 28 * u)
        radius: height / 2
        opacity: off ? 0.35 : 1
        color: bm.pressed ? Qt.rgba(1, 1, 1, 0.35) : on ? Qt.rgba(1, 1, 1, 0.25) : Qt.rgba(1, 1, 1, 0.1)
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 6 * b.u
            MaterialIcon { visible: b.icon !== ""; anchors.verticalCenter: parent.verticalCenter; name: b.icon; size: b.height * 0.56; color: "#ffffff" }
            Text { visible: b.text !== ""; anchors.verticalCenter: parent.verticalCenter; font.family: Theme.fontFamily; font.pixelSize: 20 * b.u; font.bold: true; color: "#ffffff"; text: b.text }
        }
        MouseArea { id: bm; anchors.fill: parent; enabled: !b.off; onClicked: b.clicked() }
    }

    Item {
        id: topBar
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10 * root.u }
        height: 60 * root.u
        PlayButton { id: backButton; size: 60; icon: "arrow_back"; text: "一覧へ"; onClicked: root.close() }
        Text {
            anchors { left: backButton.right; leftMargin: 18 * root.u; right: topRight.left; rightMargin: 12 * root.u; verticalCenter: parent.verticalCenter }
            elide: Text.ElideMiddle
            font.family: Theme.fontFamily; font.pixelSize: 21 * root.u; color: "#ffffff"
            text: root.entry ? root.entry.file + "   " + root.entry.date : ""
        }
        Row {
            id: topRight
            anchors.right: parent.right
            spacing: 8 * root.u
            PlayButton { size: 60; visible: root.player.hasData && !root.photo; icon: "analytics"; text: "データ"; on: root.showData; onClicked: root.showData = !root.showData }
            PlayButton { size: 60; icon: "chevron_left"; off: root.index < 0 || root.index >= root.files.length - 1; onClicked: root.move(-1) }
            PlayButton { size: 60; icon: "chevron_right"; off: root.index <= 0; onClicked: root.move(1) }
        }
    }

    Item {
        id: controls
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 12 * root.u }
        height: root.photo ? 0 : 128 * root.u
        visible: !root.photo
        // 頭出し
        Item {
            id: bar
            anchors { left: nowText.right; right: endText.left; leftMargin: 14 * root.u; rightMargin: 14 * root.u; top: parent.top }
            height: 48 * root.u
            readonly property real len: Math.max(0.1, root.player.duration)
            readonly property real pos: root.dragging >= 0 ? root.dragging : root.player.position
            Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: 10 * root.u; radius: height / 2; color: Qt.rgba(1, 1, 1, 0.25)
                Rectangle { width: parent.width * Math.min(1, bar.pos / bar.len); height: parent.height; radius: height / 2; color: Theme.accentFill } }
            Rectangle { width: 32 * root.u; height: width; radius: width / 2; color: "#ffffff"; anchors.verticalCenter: parent.verticalCenter
                        x: Math.min(1, bar.pos / bar.len) * (bar.width - width) }
            MouseArea {
                anchors.fill: parent
                enabled: root.player.duration > 0 && !root.driving
                preventStealing: true
                property real sent: 0
                function at(x) { return Math.max(0, Math.min(1, x / width)) * bar.len }
                onPressed: (m) => { root.dragging = at(m.x); sent = Date.now(); root.player.seek(root.dragging, false) }
                onPositionChanged: (m) => {
                    if (!pressed) return
                    root.dragging = at(m.x)
                    if (Date.now() - sent > 150) { sent = Date.now(); root.player.seek(root.dragging, false) }   // 動かしている間は荒く追う
                }
                onReleased: { root.player.seek(root.dragging, true); root.dragging = -1 }
                onCanceled: root.dragging = -1
            }
        }
        Text { id: nowText; anchors { left: parent.left; verticalCenter: bar.verticalCenter } width: 76 * root.u; horizontalAlignment: Text.AlignRight
               font.family: Theme.numberFontFamily; font.pixelSize: 21 * root.u; color: "#ffffff"; text: root.timeText(bar.pos) }
        Text { id: endText; anchors { right: parent.right; verticalCenter: bar.verticalCenter } width: 76 * root.u
               font.family: Theme.numberFontFamily; font.pixelSize: 21 * root.u; color: "#ffffff"; text: root.player.duration > 0 ? root.timeText(root.player.duration) : "--:--" }
        Row {
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
            spacing: 12 * root.u
            enabled: !root.driving && root.player.state !== "error"
            opacity: enabled ? 1 : 0.4
            PlayButton { icon: "replay_10"; onClicked: root.player.seek(root.player.position - 10, true) }
            PlayButton { icon: "skip_previous"; text: "コマ"; onClicked: root.player.step(-1) }
            PlayButton { size: 72; on: true; icon: root.player.state === "playing" ? "pause" : root.player.state === "ended" ? "replay" : "play_arrow"; onClicked: root.player.toggle() }
            PlayButton { icon: "skip_next"; text: "コマ"; onClicked: root.player.step(1) }
            PlayButton { icon: "forward_10"; onClicked: root.player.seek(root.player.position + 10, true) }
            PlayButton {
                readonly property var rates: [1, 2, 4, 0.5]
                icon: "speed"
                text: root.player.rate + "倍"
                on: root.player.rate !== 1
                onClicked: root.player.rate = rates[(rates.indexOf(root.player.rate) + 1) % rates.length]
            }
        }
    }
}
