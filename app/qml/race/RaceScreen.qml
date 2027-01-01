// レースモード(試験的な機能。設定 > カメラ・レース > レースモードでオンにすると、「レース」をボタンに選べる)。
//  上: 戻る・画面の切り替え(タイマー / カメラ / 加速計測)・記録・計測の開始 / 終了(加速計測では、試験走行・ウィジェットの編集)。その上にシフトライト
//  タイマー(RaceTimerView)とカメラ(RaceCameraView)は同じ計測を違う見せ方で出す。加速計測(RaceRangeView)は別の計測
// 計測は C++ の race(RaceMode)が行い、画面を閉じても続く。自動の録画は、カメラ画面の録画(cameraStudio)を「レース」のシーンで使う。
import QtQuick
import OpenCruise

Rectangle {
    id: root
    color: "transparent"   // 背景は Main.qml の ThemeBackground
    signal back()
    readonly property string screenId: "race"

    readonly property real u: Theme.uiScale
    property int tab: 0               // 0 = タイマー / 1 = カメラ / 2 = 加速計測
    readonly property bool active: race.state !== "idle"
    readonly property string sceneName: "レース"

    // ---------------------------------------------------------------- 録画のシーン
    // 「レース」のシーン(カメラ・ラップと差・コースの軌跡・回転数・速度・G)。無ければ、今のシーンのカメラを引き継いで作る
    function useRaceScene() {
        if (cameraStudio.recording) return   // 自分で始めた録画のシーンは変えない
        const list = cameraStudio.sceneList
        const now = cameraStudio.currentScene
        if (list[now] && list[now].name === sceneName) return
        if (race.sceneBefore < 0) race.sceneBefore = now
        const i = list.findIndex(s => s.name === sceneName)
        if (i >= 0) { cameraStudio.currentScene = i; return }
        let cam = null
        try { cam = (JSON.parse(cameraStudio.sceneJson || "[]") || []).find(x => x.kind === "camera") || null } catch (e) { cam = null }
        const gauge = (id, metric, shape, x, y, w, h) => Object.assign({ id: id, kind: "gauge", shape: shape, x: x, y: y, w: w, h: h, color: "#ffffff", accent: "#ff8a00", background: true },
                                                                      CameraStudioFeeder.itemDefaults(metric))
        const base = Object.assign({}, cam || { kind: "camera", deviceId: "", fill: true, mirror: false }, { id: "i1", x: 0, y: 0, w: 1, h: 1 })
        cameraStudio.addScene(sceneName, JSON.stringify([base,
            { id: "i2", kind: "timer", shape: "lap", x: 0.02, y: 0.03, w: 0.28, h: 0.22, color: "#ffffff", accent: "#ff8a00", background: true },
            { id: "i3", kind: "track", x: 0.83, y: 0.03, w: 0.15, h: 0.267, span: 0, color: "#ffffff", accent: "#ff8a00", background: true },
            gauge("i4", "rpm", "hbar", 0.27, 0.87, 0.46, 0.11), gauge("i5", "speed", "number", 0.84, 0.76, 0.14, 0.22),
            { id: "i6", kind: "gmeter", x: 0.02, y: 0.66, w: 0.18, h: 0.32, max: 1, color: "#ffffff", accent: "#ff8a00", background: true }]))
    }
    function restoreScene() {
        if (race.sceneBefore < 0 || cameraStudio.recording) return
        if (race.sceneBefore < cameraStudio.sceneList.length) cameraStudio.currentScene = race.sceneBefore
        race.sceneBefore = -1
    }

    // ---------------------------------------------------------------- 計測の開始・終了
    function toggle() {
        if (active) {
            race.stop()
            if (race.ownsRecording) { race.ownsRecording = false; cameraStudio.stopRecording() }
            return
        }
        if (!motion.positionAvailable) { notifications.show("レースモード", race.demoAvailable ? "位置が分かりません。「試験走行」で動きを確かめられます" : "位置が分からないため、計測できません", 2, "timer"); return }
        if (!race.start()) { notifications.show("レースモード", "先に、スタートラインの場所を決めてください", 2, "flag"); return }
        if (race.autoRecord && cameraStudio.available && !cameraStudio.recording) {
            if (cameraStudio.devices.length === 0) { notifications.show("レースモード", "カメラが無いため、録画はせずに計ります", 0, "videocam_off"); return }
            useRaceScene()
            race.ownsRecording = true
            cameraStudio.startRecording()
        }
    }
    onTabChanged: {
        if (tab === 1) useRaceScene()
        cameraStudio.previewActive = tab === 1
    }
    Component.onDestruction: { cameraStudio.player.close(); cameraStudio.previewActive = false; if (!active) { restoreScene(); race.demo = "" } }

    // ---------------------------------------------------------------- 上の段
    RaceShiftLamps {
        id: lamps
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.margin; topMargin: 8 * root.u }
        height: 14 * root.u
    }
    Item {
        id: header
        anchors { left: parent.left; right: parent.right; top: lamps.bottom; leftMargin: Theme.margin; rightMargin: Theme.margin; topMargin: 8 * root.u }
        height: 68 * root.u
        RaceButton { id: backButton; anchors { left: parent.left; verticalCenter: parent.verticalCenter } icon: "arrow_back"; text: "戻る"; onClicked: root.back() }
        SettingsChoice {
            anchors { left: backButton.right; leftMargin: 14 * root.u; verticalCenter: parent.verticalCenter }
            model: ["タイマー", "カメラ", "加速計測"]
            currentIndex: root.tab
            onPicked: (i) => root.tab = i
        }
        Row {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            spacing: 12 * root.u
            Row {
                anchors.verticalCenter: parent.verticalCenter
                visible: cameraStudio.recording
                spacing: 6 * root.u
                Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 14 * root.u; height: width; radius: width / 2; color: "#e53935" }
                Text { anchors.verticalCenter: parent.verticalCenter; font.family: Theme.fontFamily; font.pixelSize: 18 * root.u; font.bold: true; color: Theme.textPrimary; text: "録画中" }
            }
            // 加速計測では、走行の記録の代わりに、試験走行とウィジェットの編集(計測の記録は、画面の「記録・変更」から)
            RaceButton { visible: root.tab !== 2; icon: "history"; text: "記録"; onClicked: history.open = true }
            RaceButton {
                visible: root.tab === 2 && !rangeView.editing && (race.demoAvailable || race.demo === "accel")
                icon: "science"; text: race.demo === "accel" ? "試験走行をやめる" : "試験走行"
                selected: race.demo === "accel"
                onClicked: race.demo = race.demo === "accel" ? "" : "accel"
            }
            RaceButton {
                visible: root.tab === 2
                icon: rangeView.editing ? "check" : "dashboard_customize"
                text: rangeView.editing ? "完了" : "ウィジェット"
                filled: rangeView.editing
                onClicked: rangeView.editing = !rangeView.editing
            }
            RaceButton {
                visible: root.tab !== 2 || root.active
                filled: true
                tone: root.active ? "#d93636" : "#1f8f4e"
                icon: root.active ? "stop" : "timer"
                text: root.active ? "計測終了" : "計測開始"
                onClicked: root.toggle()
            }
        }
    }

    // ---------------------------------------------------------------- 中身
    Item {
        id: body
        anchors { left: parent.left; right: parent.right; top: header.bottom; bottom: foot.top; margins: Theme.margin; topMargin: 8 * root.u; bottomMargin: 6 * root.u }
        RaceTimerView { anchors.fill: parent; visible: root.tab === 0; onOpenCourses: courses.open = true }
        RaceCameraView { anchors.fill: parent; visible: root.tab === 1 }
        RaceRangeView { id: rangeView; anchors.fill: parent; visible: root.tab === 2; overlay: root }
    }
    Text {
        id: foot
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: Theme.margin; rightMargin: Theme.margin; bottomMargin: 6 * root.u }
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideRight
        font.family: Theme.fontFamily
        font.pixelSize: 15 * root.u
        color: Theme.textSecondary
        text: race.demo !== "" ? "試験走行中: ダミーの車の数値です(実際の走行ではありません)"
            : root.tab === 2 && motion.speedMock ? "今はダミーの車速なので、記録は保存しません。サーキットなど、閉鎖された場所だけで使ってください" : "サーキットなど、閉鎖された場所だけで使ってください。公道では使わないでください。タイムは目安です"
    }

    RaceCourses { id: courses; anchors.fill: parent; z: 10 }
    RaceHistory { id: history; anchors.fill: parent; z: 10; onPlayVideo: (path) => player.open(path) }
    CameraStudioPlayer { id: player; anchors.fill: parent; z: 20 }
}
