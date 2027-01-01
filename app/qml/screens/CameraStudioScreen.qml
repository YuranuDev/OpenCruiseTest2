// カメラ画面(バーの「カメラ」)。OBS のように、カメラ・日時・車の値・文字・ゲージなどを 1 枚の画面に置いて、そのまま録画する。
//  左: 録画される画面(シーン)のプレビュー。物を押すと選び、ドラッグで動かし、右下の角で大きさを変える。
//      下の段で、シーンの切り替え(録画中もできる)・ラップ・録音のオン/オフ・写真
//  右: 「配置」= シーン・物の追加・一覧・選んだ物の設定 /「録画ファイル」= 本体の録画・写真の一覧(押すと再生・表示)・
//      USB メモリへの書き出し・取り外し
// ゲージ・グラフ・G・タイマー・軌跡(kind が gauge / graph / gmeter / timer / track)は、C++ の StudioOverlayItem が録画と同じ絵を出す。
//  上: 戻る・録画ボタン(押すたびに 開始 / 停止)・録画の形式
// シーンは cameraStudio.sceneJson(C++ が保存し、録画の合成に使う)。動画の形式・保存先は 設定 > カメラ・レース > カメラ・録画。
// 画面を閉じても録画は続く(止めるときはこの画面か、バーの「録画中」から戻って止める)。
import QtQuick
import QtMultimedia
import OpenCruise

Rectangle {
    id: root
    color: "transparent"   // 背景は Main.qml の ThemeBackground
    signal back()
    readonly property string screenId: "camera"

    readonly property real unit: Theme.uiScale
    property var scene: []
    property string selectedId: ""
    property int tab: 0                // 0 = 配置 / 1 = 録画ファイル
    readonly property var selected: { for (const i of scene) if (i.id === selectedId) return i; return null }
    property date now: new Date()

    // ---------------------------------------------------------------- シーンの読み書き
    function defaultScene() {
        return [
            { id: "i1", kind: "camera", x: 0, y: 0, w: 1, h: 1, deviceId: "", fill: true, mirror: false },
            { id: "i2", kind: "datetime", x: 0.02, y: 0.88, w: 0.42, h: 0.08, text: "yyyy/MM/dd HH:mm:ss", color: "#ffffff", background: true, align: 0 },
            { id: "i3", kind: "vehicle", x: 0.62, y: 0.88, w: 0.36, h: 0.08, text: "speed", color: "#ffffff", background: true, align: 2 }
        ]
    }
    // ひな形のシーン。今のシーンのカメラ(いちばん後ろのもの)を引き継ぐ
    function gauge(id, metric, shape, x, y, w, h, more) {
        return Object.assign({ id: id, kind: "gauge", shape: shape, x: x, y: y, w: w, h: h, color: "#ffffff", accent: "#ff8a00", background: true },
                             CameraStudioFeeder.itemDefaults(metric), more || {})
    }
    function templateScene(kind) {
        const cam = scene.find(i => i.kind === "camera")
        const base = Object.assign({}, cam || { kind: "camera", deviceId: "", fill: true, mirror: false }, { id: "i1", x: 0, y: 0, w: 1, h: 1 })
        const time = { id: "i2", kind: "datetime", x: 0.02, y: 0.03, w: 0.3, h: 0.055, text: "yyyy/MM/dd HH:mm:ss", color: "#ffffff", background: true, align: 0 }
        const track = { id: "i3", kind: "track", x: 0.84, y: 0.03, w: 0.14, h: 0.25, span: 0, color: "#ffffff", accent: "#ff8a00", background: true }
        if (kind === "drive")
            return [base, time, track,
                    gauge("i4", "speed", "dial", 0.79, 0.62, 0.2, 0.36), gauge("i5", "rpm", "dial", 0.64, 0.72, 0.145, 0.26),
                    gauge("i6", "coolant", "hbar", 0.02, 0.88, 0.2, 0.1)]
        return [base, track,
                { id: "i2", kind: "timer", shape: "lap", x: 0.02, y: 0.03, w: 0.26, h: 0.2, color: "#ffffff", accent: "#ff8a00", background: true },
                gauge("i4", "rpm", "hbar", 0.27, 0.87, 0.46, 0.11), gauge("i5", "speed", "number", 0.84, 0.76, 0.14, 0.22),
                { id: "i6", kind: "gmeter", x: 0.02, y: 0.66, w: 0.18, h: 0.32, max: 0.5, color: "#ffffff", accent: "#ff8a00", background: true }]
    }
    function load() {
        let list = []
        try { list = JSON.parse(cameraStudio.sceneJson || "[]") } catch (e) { list = [] }
        scene = Array.isArray(list) ? list : []
    }
    function save() { cameraStudio.sceneJson = JSON.stringify(scene) }
    function newId() { let n = 1; while (scene.some(i => i.id === "i" + n)) ++n; return "i" + n }
    function add(kind) {
        const id = newId()
        const n = scene.length
        const o = 0.04 * (n % 5)   // 重ならないよう少しずつずらす
        let item
        if (kind === "camera") item = { id: id, kind: kind, x: 0.55 - o, y: 0.05 + o, w: 0.4, h: 0.4, deviceId: "", fill: true, mirror: false }
        else if (kind === "datetime") item = { id: id, kind: kind, x: 0.03 + o, y: 0.05 + o, w: 0.42, h: 0.08, text: "yyyy/MM/dd HH:mm:ss", color: "#ffffff", background: true, align: 0 }
        else if (kind === "vehicle") item = { id: id, kind: kind, x: 0.03 + o, y: 0.2 + o, w: 0.34, h: 0.08, text: "speed", showLabel: true, color: "#ffffff", background: true, align: 0 }
        else if (kind === "gauge") item = gauge(id, "speed", "dial", 0.05 + o, 0.55 - o, 0.22, 0.22 * stage.aspect)
        else if (kind === "graph") item = Object.assign({ id: id, kind: kind, x: 0.03 + o, y: 0.6 - o, w: 0.4, h: 0.28, span: 30, color: "#ffffff", accent: "#ff8a00", background: true },
                                                        CameraStudioFeeder.itemDefaults("speed"))
        else if (kind === "gmeter") item = { id: id, kind: kind, x: 0.72 - o, y: 0.55 - o, w: 0.2, h: 0.36, max: 0.5, color: "#ffffff", accent: "#ff8a00", background: true }
        else if (kind === "timer") item = { id: id, kind: kind, shape: "elapsed", x: 0.35 + o, y: 0.04 + o, w: 0.18, h: 0.1, color: "#ffffff", accent: "#ff8a00", background: true }
        else if (kind === "track") item = { id: id, kind: kind, x: 0.76 - o, y: 0.05 + o, w: 0.2, h: 0.34, span: 0, color: "#ffffff", accent: "#ff8a00", background: true }
        else item = { id: id, kind: "text", x: 0.03 + o, y: 0.35 + o, w: 0.4, h: 0.08, text: "テキスト", color: "#ffffff", background: true, align: 0 }
        scene = scene.concat([item])
        selectedId = id
        save()
    }
    function update(id, changes) {
        scene = scene.map(i => i.id === id ? Object.assign({}, i, changes) : i)
        save()
    }
    function remove(id) {
        scene = scene.filter(i => i.id !== id)
        if (selectedId === id) selectedId = ""
        save()
    }
    function raise(id, dir) {
        const list = scene.slice()
        const i = list.findIndex(x => x.id === id)
        const j = i + dir
        if (i < 0 || j < 0 || j >= list.length) return
        const t = list[i]; list[i] = list[j]; list[j] = t
        scene = list
        save()
    }
    function itemName(item) {
        if (!item) return ""
        if (item.kind === "camera") {
            if (!item.deviceId) return "カメラ(自動)"
            for (const d of cameraStudio.devices) if (d.id === item.deviceId) return "カメラ: " + d.name
            return "カメラ(見つかりません)"
        }
        if (item.kind === "datetime") return "日時"
        if (item.kind === "vehicle") { const m = CameraStudioFeeder.metricInfo(item.text || "speed"); return "車の値: " + (m ? m.title : item.text) }
        if (item.kind === "gauge") return "ゲージ: " + (item.title || "")
        if (item.kind === "graph") return "グラフ: " + (item.title || "")
        if (item.kind === "gmeter") return "G メーター"
        if (item.kind === "timer") return item.shape === "lap" ? "タイマー(ラップ)" : "タイマー(録画の経過)"
        if (item.kind === "track") return "走った軌跡"
        return "文字: " + (item.text || "")
    }
    function itemIcon(kind) {
        return ({ camera: "videocam", datetime: "schedule", vehicle: "looks_one", gauge: "speed", graph: "show_chart", gmeter: "my_location",
                  timer: "timer", track: "route" })[kind] || "title"
    }
    function isPainted(kind) { return kind === "gauge" || kind === "graph" || kind === "gmeter" || kind === "timer" || kind === "track" }
    readonly property bool hasLap: scene.some(i => i.kind === "timer" && i.shape === "lap")
    function timeText(sec) {
        const s = Math.floor(sec)
        const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, ss = s % 60
        return (h > 0 ? h + ":" + String(m).padStart(2, "0") : String(m)) + ":" + String(ss).padStart(2, "0")
    }
    function sizeText(bytes) {
        if (bytes >= 1024 * 1024 * 1024) return (bytes / 1024 / 1024 / 1024).toFixed(1) + " GB"
        return Math.max(1, Math.round(bytes / 1024 / 1024)) + " MB"
    }
    function errorText(code) {
        return code === "unavailable" || code === "noencoder" ? "この環境では録画できません(H.264 のエンコーダーが見つかりません)"
             : code === "nousb" ? "書き込める USB メモリが見つかりません"
             : code === "full" ? "空き容量が足りないため、録画を止めました"
             : code === "write" ? "書き込みに失敗したため、録画を止めました(USB メモリを抜いた・いっぱいなど)"
             : code === "folder" ? "保存先に書き込めません"
             : code === "pipeline" ? "録画を始められませんでした(ログに詳細があります)"
             : ""
    }

    Component.onCompleted: {
        if (cameraStudio.sceneJson === "") { scene = defaultScene(); save() } else load()
        cameraStudio.previewActive = true
    }
    Component.onDestruction: { cameraStudio.player.close(); cameraStudio.previewActive = false }
    Connections {
        target: cameraStudio
        function onSceneJsonChanged() {
            if (JSON.stringify(root.scene) === cameraStudio.sceneJson) return
            root.load()
            if (root.selected === null) root.selectedId = ""
        }
        function onPhotoSaved(file) {
            if (file === "") { notifications.show("写真", "写真を保存できませんでした", 2, "photo_camera"); return }
            flash.restart()
            notifications.show("写真", file.split("/").pop() + " を保存しました", 1, "photo_camera")
        }
        function onAudioChanged() {
            if (cameraStudio.audioState === root.lastAudio) return
            root.lastAudio = cameraStudio.audioState
            if (root.lastAudio === "nomic") notifications.show("録音", "マイクを使えないため、音なしで録画します", 2, "mic_off")
        }
        function onRecordingChanged() {
            const msg = root.errorText(cameraStudio.recordError)
            if (msg !== "" && root.lastError !== cameraStudio.recordError) notifications.show("録画", msg, 2, "videocam")
            root.lastError = cameraStudio.recordError
        }
        function onExportChanged() {
            const s = cameraStudio.exportState
            if (s === root.lastExport) return
            root.lastExport = s
            if (s === "done") notifications.show("書き出し", cameraStudio.exportDetail + " 個を USB メモリへ書き出しました", 1, "usb")
            else if (s === "error") notifications.show("書き出し", cameraStudio.exportDetail === "full" ? "USB メモリの空きが足りません"
                                                                  : cameraStudio.exportDetail === "nothing" ? "書き出すファイルがありません"
                                                                  : "書き出しに失敗しました", 2, "usb")
        }
    }
    property string lastError: ""
    property string lastExport: ""
    property string lastAudio: "off"
    Timer { interval: 500; running: true; repeat: true; onTriggered: root.now = new Date() }

    // ---------------------------------------------------------------- ヘッダー
    Item {
        id: header
        anchors { top: parent.top; left: parent.left; right: parent.right; margins: Theme.margin }
        height: 80 * root.unit

        Rectangle {
            id: backButton
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            width: backRow.width + 48 * root.unit
            height: 68 * root.unit
            radius: Theme.radius + 2
            color: Theme.mix(Theme.panel, Theme.accentFill, backMouse.pressed ? 0.45 : 0)
            border.width: backMouse.pressed ? 2 : 1
            border.color: backMouse.pressed ? Theme.accent : Theme.panelBorder
            Row {
                id: backRow
                anchors.centerIn: parent
                spacing: 10 * root.unit
                MaterialIcon { anchors.verticalCenter: parent.verticalCenter; name: "arrow_back"; size: 38 * root.unit; color: Theme.accent }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    font.family: Theme.fontFamily
                    text: "戻る"
                    color: Theme.textPrimary
                    font.pixelSize: 28 * root.unit
                    font.bold: true
                }
            }
            MouseArea { id: backMouse; anchors.fill: parent; onClicked: root.back() }
        }
        Column {
            anchors { left: backButton.right; leftMargin: 24 * root.unit; verticalCenter: parent.verticalCenter }
            Text {
                font.family: Theme.fontFamily
                text: "カメラ"
                color: Theme.textPrimary
                font.pixelSize: 34 * root.unit
                font.bold: true
            }
            Text {
                font.family: Theme.fontFamily
                text: cameraStudio.videoWidth + "×" + cameraStudio.videoHeight + " " + cameraStudio.videoFps + "fps ・ "
                      + (cameraStudio.storageMode === 1 ? "USB メモリに保存" : "本体に保存")
                color: Theme.textSecondary
                font.pixelSize: 18 * root.unit
            }
        }

        // 録画ボタン(押すたびに開始 / 停止)
        Rectangle {
            id: recButton
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            width: recRow.width + 56 * root.unit
            height: 68 * root.unit
            radius: height / 2
            readonly property bool rec: cameraStudio.recording
            color: rec ? Theme.mix("#c62828", "#000000", recMouse.pressed ? 0.25 : 0)
                       : Theme.mix(Theme.panel, "#c62828", recMouse.pressed ? 0.35 : 0)
            border.width: 2
            border.color: rec ? "#ff5252" : (cameraStudio.available ? "#e53935" : Theme.panelBorder)
            opacity: cameraStudio.available || rec ? 1 : 0.55
            Row {
                id: recRow
                anchors.centerIn: parent
                spacing: 12 * root.unit
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 26 * root.unit; height: width
                    radius: recButton.rec ? 4 * root.unit : width / 2
                    color: recButton.rec ? "#ffffff" : "#e53935"
                    SequentialAnimation on opacity {
                        running: recButton.rec
                        loops: Animation.Infinite
                        NumberAnimation { to: 0.35; duration: 600 }
                        NumberAnimation { to: 1; duration: 600 }
                        onRunningChanged: if (!running) parent.opacity = 1
                    }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    font.family: Theme.fontFamily
                    text: recButton.rec ? "停止  " + root.timeText(cameraStudio.recordSeconds) : "録画"
                    color: recButton.rec ? "#ffffff" : Theme.textPrimary
                    font.pixelSize: 28 * root.unit
                    font.bold: true
                }
            }
            MouseArea {
                id: recMouse
                anchors.fill: parent
                onClicked: {
                    if (cameraStudio.recording) cameraStudio.stopRecording()
                    else if (!cameraStudio.available) notifications.show("録画", root.errorText("noencoder"), 2, "videocam")
                    else { root.lastError = ""; cameraStudio.startRecording() }
                }
            }
        }
    }

    // ---------------------------------------------------------------- 左: シーンのプレビュー
    Item {
        id: stage
        anchors { top: header.bottom; bottom: parent.bottom; left: parent.left; right: side.left
                  margins: Theme.margin; topMargin: 4 }

        readonly property real aspect: cameraStudio.videoWidth / Math.max(1, cameraStudio.videoHeight)
        Rectangle {
            id: canvas
            readonly property real fitW: Math.min(stage.width, (stage.height - tools.height - hint.height - 16 * root.unit) * stage.aspect)
            width: fitW
            height: fitW / stage.aspect
            anchors.horizontalCenter: parent.horizontalCenter
            color: "#000000"
            border.width: cameraStudio.recording ? 3 : 1
            border.color: cameraStudio.recording ? "#e53935" : Theme.panelBorder
            clip: true

            // 何もないところを押したら選択を外す
            MouseArea { anchors.fill: parent; onClicked: root.selectedId = "" }

            Repeater {
                // 数だけを model にして、物が変わってもカメラの表示を作り直さない(中身は scene[index] を読む)
                model: root.scene.length
                delegate: Item {
                    id: cell
                    required property int index
                    readonly property var item: root.scene[index] || ({})
                    readonly property bool isSelected: item.id === root.selectedId
                    x: (item.x || 0) * canvas.width
                    y: (item.y || 0) * canvas.height
                    width: Math.max(8, (item.w || 0.2) * canvas.width)
                    height: Math.max(8, (item.h || 0.1) * canvas.height)
                    z: index
                    // ドラッグ・大きさ変更で切れた位置・大きさの束縛を戻す(シーンを書き換えた後)
                    function rebind() {
                        x = Qt.binding(() => (cell.item.x || 0) * canvas.width)
                        y = Qt.binding(() => (cell.item.y || 0) * canvas.height)
                        width = Qt.binding(() => Math.max(8, (cell.item.w || 0.2) * canvas.width))
                        height = Qt.binding(() => Math.max(8, (cell.item.h || 0.1) * canvas.height))
                    }

                    // ---- カメラ ----
                    Loader {
                        anchors.fill: parent
                        active: cell.item.kind === "camera"
                        sourceComponent: Item {
                            id: camBox
                            readonly property string itemId: cell.item.id || ""
                            readonly property string camState: cameraStudio.cameraStates[cell.item.deviceId || ""] || "off"
                            property string attachedId: ""
                            function reattach() {
                                if (attachedId !== "") cameraStudio.detachPreview(attachedId, video.videoSink)
                                attachedId = itemId
                                if (itemId !== "") cameraStudio.attachPreview(itemId, video.videoSink)
                            }
                            onItemIdChanged: reattach()
                            Component.onCompleted: reattach()
                            Component.onDestruction: if (attachedId !== "") cameraStudio.detachPreview(attachedId, video.videoSink)
                            Rectangle { anchors.fill: parent; color: "#181a1e" }
                            VideoOutput {
                                id: video
                                anchors.fill: parent
                                fillMode: cell.item.fill === false ? VideoOutput.PreserveAspectFit : VideoOutput.PreserveAspectCrop
                                transform: Scale { origin.x: video.width / 2; xScale: cell.item.mirror ? -1 : 1 }
                            }
                            Column {
                                anchors.centerIn: parent
                                visible: camBox.camState !== "active"
                                spacing: 6 * root.unit
                                MaterialIcon {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    name: camBox.camState === "starting" ? "hourglass_empty" : "videocam_off"
                                    size: Math.min(48 * root.unit, camBox.height * 0.3)
                                    color: "#9aa0a6"
                                }
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: Math.min(implicitWidth, camBox.width - 12)
                                    horizontalAlignment: Text.AlignHCenter
                                    wrapMode: Text.Wrap
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Math.max(10, Math.min(18 * root.unit, camBox.height * 0.1))
                                    color: "#9aa0a6"
                                    text: camBox.camState === "starting" ? "カメラを起動中…"
                                        : camBox.camState === "missing" ? "カメラが見つかりません"
                                        : camBox.camState === "error" ? "カメラを開けません" : "NO SIGNAL"
                                }
                            }
                        }
                    }

                    // ---- ゲージ・グラフ・G・タイマー・軌跡(録画と同じ部品が描く) ----
                    Loader {
                        anchors.fill: parent
                        active: root.isPainted(cell.item.kind)
                        sourceComponent: StudioOverlayItem { studio: cameraStudio; item: cell.item }
                    }

                    // ---- 文字(日時・車の値・文字)。録画の合成(C++)と同じく、枠の高さの 7 割で、横に入らなければ縮める ----
                    Rectangle {
                        visible: label.visible && cell.item.background !== false && label.text !== ""
                        readonly property real pad: label.font.pixelSize * 0.3
                        x: Math.max(0, label.x + (cell.item.align === 1 ? (label.width - label.contentWidth) / 2
                                                  : cell.item.align === 2 ? label.width - label.contentWidth : 0) - pad)
                        width: Math.min(cell.width, label.contentWidth + pad * 2)
                        y: (cell.height - height) / 2
                        height: Math.min(cell.height, label.contentHeight + pad)
                        radius: pad
                        color: Qt.rgba(0, 0, 0, 0.45)
                    }
                    Text {
                        id: label
                        visible: cell.item.kind !== "camera" && !root.isPainted(cell.item.kind)
                        anchors { fill: parent; leftMargin: font.pixelSize * 0.3; rightMargin: font.pixelSize * 0.3 }
                        horizontalAlignment: cell.item.align === 1 ? Text.AlignHCenter : cell.item.align === 2 ? Text.AlignRight : Text.AlignLeft
                        verticalAlignment: Text.AlignVCenter
                        font.family: Theme.fontFamily
                        font.bold: true
                        font.pixelSize: Math.max(6, cell.height * 0.7)
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: 6
                        color: cell.item.color || "#ffffff"
                        text: cell.item.kind === "datetime" ? Qt.formatDateTime(root.now, cell.item.text || "yyyy/MM/dd HH:mm:ss")
                            : cell.item.kind === "vehicle" ? (CameraStudioFeeder.revision, CameraStudioFeeder.text(cell.item))
                            : cell.item.kind === "text" ? (cell.item.text || "") : ""
                    }

                    // ---- 選択・移動・大きさ ----
                    Rectangle {
                        anchors.fill: parent
                        color: "transparent"
                        border.width: cell.isSelected ? 3 : 1
                        border.color: cell.isSelected ? Theme.accent : Qt.rgba(1, 1, 1, cameraStudio.recording ? 0 : 0.25)
                    }
                    MouseArea {
                        id: moveArea
                        anchors.fill: parent
                        drag.target: cell.isSelected ? cell : null
                        drag.minimumX: -cell.width * 0.5
                        drag.maximumX: canvas.width - cell.width * 0.5
                        drag.minimumY: -cell.height * 0.5
                        drag.maximumY: canvas.height - cell.height * 0.5
                        drag.threshold: 6
                        onPressed: root.selectedId = cell.item.id
                        onReleased: {
                            if (Math.abs(cell.x - (cell.item.x || 0) * canvas.width) < 1 && Math.abs(cell.y - (cell.item.y || 0) * canvas.height) < 1) return
                            root.update(cell.item.id, { x: Number((cell.x / canvas.width).toFixed(4)), y: Number((cell.y / canvas.height).toFixed(4)) })
                            cell.rebind()
                        }
                    }
                    Rectangle {
                        visible: cell.isSelected
                        anchors { right: parent.right; bottom: parent.bottom }
                        width: 40 * root.unit; height: width
                        color: Theme.accent
                        radius: 6 * root.unit
                        MaterialIcon { anchors.centerIn: parent; name: "open_in_full"; size: parent.width * 0.7; color: "#000000"; rotation: 90 }
                        MouseArea {
                            anchors.fill: parent
                            property point start
                            property real startW
                            property real startH
                            onPressed: (mouse) => { start = mapToItem(canvas, mouse.x, mouse.y); startW = cell.width; startH = cell.height }
                            onPositionChanged: (mouse) => {
                                const p = mapToItem(canvas, mouse.x, mouse.y)
                                cell.width = Math.max(24, Math.min(canvas.width - cell.x, startW + p.x - start.x))
                                cell.height = Math.max(16, Math.min(canvas.height - cell.y, startH + p.y - start.y))
                            }
                            onReleased: {
                                root.update(cell.item.id, { w: Number((cell.width / canvas.width).toFixed(4)), h: Number((cell.height / canvas.height).toFixed(4)) })
                                cell.rebind()
                            }
                        }
                    }
                }
            }
        }
        // 写真を撮ったときの一瞬の白い光
        Rectangle {
            id: flashBox
            anchors.fill: canvas
            color: "#ffffff"
            opacity: 0
            visible: opacity > 0
            NumberAnimation { id: flash; target: flashBox; property: "opacity"; from: 0.8; to: 0; duration: 320 }
        }

        // ---- 下の段: シーンの切り替え・ラップ・録音・写真 ----
        Item {
            id: tools
            anchors { top: canvas.bottom; topMargin: 8 * root.unit; left: parent.left; right: parent.right }
            height: 60 * root.unit

            component ToolButton: Rectangle {
                id: tb
                property string icon: ""
                property string text: ""
                property bool on: false
                property color tone: Theme.accent
                signal clicked()
                readonly property real unit: Theme.uiScale
                height: 60 * unit
                width: Math.max(height, tbRow.implicitWidth + 26 * unit)
                radius: Theme.radius + 2
                color: Theme.mix(Theme.panel, tone, tbMouse.pressed ? 0.4 : on ? 0.2 : 0)
                border.width: on ? 2 : 1
                border.color: on ? tone : Theme.panelBorder
                Row {
                    id: tbRow
                    anchors.centerIn: parent
                    spacing: 6 * tb.unit
                    MaterialIcon { visible: tb.icon !== ""; anchors.verticalCenter: parent.verticalCenter; name: tb.icon; size: 30 * tb.unit; color: tb.tone }
                    Text { visible: tb.text !== ""; anchors.verticalCenter: parent.verticalCenter; font.family: Theme.fontFamily; font.pixelSize: 20 * tb.unit
                           font.bold: true; color: Theme.textPrimary; text: tb.text }
                }
                MouseArea { id: tbMouse; anchors.fill: parent; onClicked: tb.clicked() }
            }

            ListView {
                id: sceneTabs
                anchors { left: parent.left; right: toolButtons.left; rightMargin: 10 * root.unit; top: parent.top; bottom: parent.bottom }
                orientation: ListView.Horizontal
                spacing: 8 * root.unit
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: cameraStudio.sceneList
                currentIndex: cameraStudio.currentScene
                highlightFollowsCurrentItem: false
                onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)
                delegate: ToolButton {
                    required property var modelData
                    required property int index
                    on: index === cameraStudio.currentScene
                    icon: on ? "movie" : ""
                    text: modelData.name
                    onClicked: cameraStudio.currentScene = index
                }
            }
            Row {
                id: toolButtons
                anchors { right: parent.right; top: parent.top }
                spacing: 8 * root.unit
                ToolButton {
                    visible: root.hasLap
                    icon: "flag"
                    text: cameraStudio.lapNumber > 0 ? "ラップ " + cameraStudio.lapNumber : "計測開始"
                    onClicked: cameraStudio.lap()
                }
                ToolButton {
                    visible: cameraStudio.audioAvailable
                    on: cameraStudio.recordAudio
                    tone: cameraStudio.recording && cameraStudio.audioState === "on" ? "#e53935" : Theme.accent
                    icon: cameraStudio.recordAudio ? "mic" : "mic_off"
                    onClicked: {
                        cameraStudio.recordAudio = !cameraStudio.recordAudio
                        if (cameraStudio.recording) notifications.show("録音", "次の録画から変わります", 0, "mic")
                    }
                }
                ToolButton { icon: "photo_camera"; onClicked: cameraStudio.takePhoto() }
            }
        }
        Text {
            id: hint
            anchors { top: tools.bottom; topMargin: 6 * root.unit; left: parent.left; right: parent.right }
            elide: Text.ElideRight
            maximumLineCount: 1
            font.family: Theme.fontFamily
            font.pixelSize: 17 * root.unit
            color: Theme.textSecondary
            wrapMode: Text.Wrap
            text: cameraStudio.recording ? "● 録画中" + (cameraStudio.audioState === "on" ? "(録音あり)" : "(音なし)") + ": " + cameraStudio.recordFile.split("/").pop()
                                           + "(画面を閉じても続きます)"
                                         : "物を押して選び、ドラッグで動かします。右下の角で大きさを変えます"
        }
    }

    // ---------------------------------------------------------------- 右: 配置 / 録画ファイル
    Rectangle {
        id: side
        anchors { top: header.bottom; bottom: parent.bottom; right: parent.right
                  rightMargin: Theme.margin; bottomMargin: Theme.margin; topMargin: 4 }
        width: Math.min(560 * root.unit, parent.width * 0.4)
        color: "transparent"

        SettingsChoice {
            id: tabs
            anchors { top: parent.top; left: parent.left }
            maxWidth: side.width
            model: ["配置", "録画ファイル"]
            currentIndex: root.tab
            onPicked: (i) => root.tab = i
        }

        // ---- 配置 ----
        SettingsPage {
            visible: root.tab === 0
            anchors { top: tabs.bottom; topMargin: 8 * root.unit; left: parent.left; right: parent.right; bottom: parent.bottom }

            SettingsSection {
                title: "シーン"
                icon: "movie"
                SettingsRow {
                    label: "名前"
                    stacked: true
                    WSTextField {
                        width: side.width - 60 * root.unit
                        maxLength: 20
                        placeholder: "シーンの名前"
                        text: { const s = cameraStudio.sceneList[cameraStudio.currentScene]; return s ? s.name : "" }
                        onEdited: (t) => cameraStudio.renameScene(cameraStudio.currentScene, t)
                    }
                }
                SettingsNote { text: "シーンは、置いた物の組です。プレビューの下のボタンで切り替えます(録画中も切り替えられます)。新しいシーンを作る:" }
                Flow {
                    width: parent.width
                    spacing: 10 * root.unit
                    ActionButton { text: "＋ 今のコピー"; onClicked: root.addScene("", JSON.stringify(root.scene)) }
                    ActionButton { text: "＋ 走行"; onClicked: root.addScene("走行", JSON.stringify(root.templateScene("drive"))) }
                    ActionButton { text: "＋ ラップ・G"; onClicked: root.addScene("ラップ", JSON.stringify(root.templateScene("lap"))) }
                    ActionButton { text: "＋ 空"; onClicked: root.addScene("", "[]") }
                    ActionButton {
                        id: removeSceneButton
                        property bool sure: false
                        visible: cameraStudio.sceneList.length > 1
                        text: sure ? "もう一度押すと消します" : "このシーンを消す"
                        selected: sure
                        onClicked: {
                            if (!sure) { sure = true; return }
                            sure = false
                            cameraStudio.removeScene(cameraStudio.currentScene)
                        }
                        Timer { running: removeSceneButton.sure; interval: 3000; onTriggered: removeSceneButton.sure = false }
                    }
                }
            }
            SettingsSection {
                title: "追加"
                icon: "add"
                Flow {
                    width: parent.width
                    spacing: 10 * root.unit
                    ActionButton { text: "＋ カメラ"; onClicked: root.add("camera") }
                    ActionButton { text: "＋ 日時"; onClicked: root.add("datetime") }
                    ActionButton { text: "＋ 車の値"; onClicked: root.add("vehicle") }
                    ActionButton { text: "＋ 文字"; onClicked: root.add("text") }
                    ActionButton { text: "＋ ゲージ"; onClicked: root.add("gauge") }
                    ActionButton { text: "＋ グラフ"; onClicked: root.add("graph") }
                    ActionButton { text: "＋ G メーター"; onClicked: root.add("gmeter") }
                    ActionButton { text: "＋ タイマー"; onClicked: root.add("timer") }
                    ActionButton { text: "＋ 軌跡"; onClicked: root.add("track") }
                }
            }
            SettingsSection {
                title: "置いた物(上ほど手前)"
                icon: "layers"
                SettingsNote { visible: root.scene.length === 0; text: "まだ何もありません。上の「追加」から置きます" }
                Repeater {
                    model: root.scene.slice().reverse()
                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool sel: modelData.id === root.selectedId
                        width: parent ? parent.width : 300
                        height: 60 * root.unit
                        radius: Theme.radius
                        color: sel ? Theme.accentFill : (rowMouse.pressed ? Theme.mix(Theme.panel, Theme.accentFill, 0.3) : "transparent")
                        border.width: 1
                        border.color: sel ? Theme.accent : Theme.panelBorder
                        Row {
                            anchors { left: parent.left; leftMargin: 14 * root.unit; verticalCenter: parent.verticalCenter }
                            spacing: 12 * root.unit
                            MaterialIcon { anchors.verticalCenter: parent.verticalCenter; name: root.itemIcon(modelData.kind); size: 30 * root.unit
                                           color: sel ? Theme.textOnAccent : Theme.accent }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: side.width - 120 * root.unit
                                elide: Text.ElideRight
                                font.family: Theme.fontFamily
                                font.pixelSize: 21 * root.unit
                                color: sel ? Theme.textOnAccent : Theme.textPrimary
                                text: root.itemName(modelData)
                            }
                        }
                        MouseArea { id: rowMouse; anchors.fill: parent; onClicked: root.selectedId = modelData.id }
                    }
                }
            }
            SettingsSection {
                visible: root.selected !== null
                title: root.selected ? root.itemName(root.selected) : ""
                icon: root.selected ? root.itemIcon(root.selected.kind) : ""
                CameraStudioItemPanel {
                    item: root.selected
                    onEdited: (changes) => root.update(root.selectedId, changes)
                    onRemoveRequested: root.remove(root.selectedId)
                    onRaiseRequested: (dir) => root.raise(root.selectedId, dir)
                    onFullRequested: root.update(root.selectedId, { x: 0, y: 0, w: 1, h: 1 })
                }
            }
        }

        // ---- 録画ファイル ----
        SettingsPage {
            visible: root.tab === 1
            anchors { top: tabs.bottom; topMargin: 8 * root.unit; left: parent.left; right: parent.right; bottom: parent.bottom }

            SettingsSection {
                title: "USB メモリ"
                icon: "usb"
                SettingsNote {
                    visible: cameraStudio.usbTargets.length === 0
                    text: "書き込める USB メモリが見つかりません。挿すとここに出ます"
                }
                Repeater {
                    model: cameraStudio.usbTargets
                    delegate: Item {
                        required property var modelData
                        width: parent ? parent.width : 300
                        height: 72 * root.unit
                        Column {
                            anchors { left: parent.left; verticalCenter: parent.verticalCenter; right: ejectButton.left; rightMargin: 8 }
                            Text { font.family: Theme.fontFamily; font.pixelSize: 21 * root.unit; color: Theme.textPrimary
                                   text: (modelData.name || modelData.device); elide: Text.ElideRight; width: parent.width }
                            Text { font.family: Theme.fontFamily; font.pixelSize: 17 * root.unit; color: Theme.textSecondary
                                   text: "空き " + root.sizeText(modelData.free) + " / " + root.sizeText(modelData.total) }
                        }
                        ActionButton {
                            id: ejectButton
                            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                            text: "取り外す"
                            onClicked: {
                                if (cameraStudio.exportState === "copying" || (cameraStudio.recording && cameraStudio.storageMode === 1)) {
                                    notifications.show("USB メモリ", "書き込み中は取り外せません", 2, "usb")
                                    return
                                }
                                cameraStudio.ejectUsb(modelData.device)
                                notifications.show("USB メモリ", "取り外せるようにしました。抜いてかまいません", 0, "usb")
                            }
                        }
                    }
                }
                // 書き出しの進み具合
                Column {
                    visible: cameraStudio.exportState === "copying"
                    width: parent.width
                    spacing: 8 * root.unit
                    Text { font.family: Theme.fontFamily; font.pixelSize: 19 * root.unit; color: Theme.textPrimary
                           text: "書き出し中 " + Math.round(cameraStudio.exportProgress * 100) + "%  " + cameraStudio.exportDetail
                           width: parent.width; elide: Text.ElideRight }
                    Rectangle {
                        width: parent.width; height: 14 * root.unit; radius: height / 2
                        color: Theme.mix(Theme.panel, Theme.textSecondary, 0.25)
                        Rectangle { width: parent.width * cameraStudio.exportProgress; height: parent.height; radius: parent.radius; color: Theme.accent }
                    }
                    ActionButton { text: "書き出しをやめる"; onClicked: cameraStudio.cancelExport() }
                }
                ActionButton {
                    visible: cameraStudio.exportState !== "copying" && cameraStudio.usbTargets.length > 0 && cameraStudio.recordings.length > 0
                    text: "すべて書き出す(" + cameraStudio.recordings.length + " 個)"
                    onClicked: cameraStudio.exportRecordings([], cameraStudio.usbTargets[0].path)
                }
                SettingsNote {
                    visible: cameraStudio.storageMode === 1
                    text: "今は「最初から USB メモリに保存」です(設定 > カメラ・レース > カメラ・録画)。本体の録画は、以前に保存したものです"
                }
            }
            SettingsSection {
                title: "本体の録画・写真"
                icon: "video_library"
                SettingsNote {
                    text: cameraStudio.recordings.length === 0 ? "本体に録画・写真はありません"
                          : cameraStudio.recordings.length + " 個(本体の空き " + root.sizeText(cameraStudio.internalFree) + ")。押すと再生します"
                }
                Repeater {
                    model: cameraStudio.recordings
                    delegate: Item {
                        id: recRow
                        required property var modelData
                        property bool confirmDelete: false
                        width: parent ? parent.width : 300
                        height: 146 * root.unit
                        Timer { running: recRow.confirmDelete; interval: 4000; onTriggered: recRow.confirmDelete = false }
                        // 小さな画像と名前。押すと再生 / 表示
                        Rectangle {
                            id: thumb
                            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                            width: 192 * root.unit; height: 108 * root.unit
                            radius: 6 * root.unit
                            color: "#14161a"
                            border.width: openMouse.pressed ? 3 : 1
                            border.color: openMouse.pressed ? Theme.accent : Theme.panelBorder
                            Image {
                                anchors { fill: parent; margins: 2 }
                                source: recRow.modelData.thumb
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true
                            }
                            MaterialIcon {
                                anchors.centerIn: parent
                                name: recRow.modelData.recording ? "fiber_manual_record" : recRow.modelData.photo ? "photo" : "play_circle_filled"
                                size: 46 * root.unit
                                color: recRow.modelData.recording ? "#e53935" : "#ffffff"
                                opacity: recRow.modelData.photo && recRow.modelData.thumb !== "" ? 0 : 0.85
                            }
                        }
                        MouseArea {
                            id: openMouse
                            anchors.fill: parent
                            enabled: !recRow.modelData.recording
                            onClicked: root.openFile(recRow.modelData.path)
                        }
                        Column {
                            anchors { left: thumb.right; leftMargin: 12 * root.unit; right: parent.right; top: thumb.top }
                            Text { width: parent.width; elide: Text.ElideMiddle; font.family: Theme.fontFamily; font.pixelSize: 19 * root.unit
                                   color: Theme.textPrimary; text: recRow.modelData.file.replace("OpenCruise_", "") }
                            Text { font.family: Theme.fontFamily; font.pixelSize: 16 * root.unit; color: recRow.modelData.recording ? "#e53935" : Theme.textSecondary
                                   text: recRow.modelData.recording ? "● 録画中" : recRow.modelData.date + "  " + root.sizeText(recRow.modelData.size)
                                         + (recRow.modelData.track ? "  軌跡" : "")
                                   width: parent.width; elide: Text.ElideRight }
                        }
                        Row {
                            id: buttons
                            anchors { left: thumb.right; leftMargin: 12 * root.unit; bottom: thumb.bottom }
                            spacing: 8 * root.unit
                            visible: !recRow.modelData.recording
                            ActionButton {
                                text: "書き出す"
                                opacity: cameraStudio.usbTargets.length > 0 && cameraStudio.exportState !== "copying" ? 1 : 0.4
                                onClicked: {
                                    if (cameraStudio.usbTargets.length === 0) { notifications.show("書き出し", "USB メモリを挿してください", 2, "usb"); return }
                                    if (cameraStudio.exportState === "copying") return
                                    cameraStudio.exportRecordings([recRow.modelData.path], cameraStudio.usbTargets[0].path)
                                }
                            }
                            ActionButton {
                                text: recRow.confirmDelete ? "本当に消す" : "消す"
                                selected: recRow.confirmDelete
                                onClicked: {
                                    if (!recRow.confirmDelete) { recRow.confirmDelete = true; return }
                                    cameraStudio.deleteRecording(recRow.modelData.path)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ---------------------------------------------------------------- 再生・写真の表示(この画面いっぱいに重ねる)
    function addScene(name, json) {
        if (cameraStudio.sceneList.length >= 20) { notifications.show("シーン", "シーンは 20 個までです", 2, "movie"); return }
        selectedId = ""
        cameraStudio.addScene(name, json)
    }
    function openFile(path) {
        if (cameraStudio.recording) { notifications.show("再生", "録画中は再生できません", 2, "play_circle_filled"); return }
        viewer.open(path)
    }
    CameraStudioPlayer { id: viewer; anchors.fill: parent; z: 30 }
}
