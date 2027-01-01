// レース画面の「タイマー」: 大きなラップタイムとベストとの差、区間タイム、コースの図、速度・回転数・G、ラップの一覧。
// 走りきった直後の数秒は、その周のタイムを出したままにする(コーナーを抜けてから見ても分かるように)。
import QtQuick
import OpenCruise
import "RaceText.js" as Txt

Item {
    id: root
    signal openCourses()
    readonly property real u: Theme.uiScale
    readonly property real gap: 12 * u
    readonly property bool idle: race.state === "idle"
    property real shown: 0            // 今の周の経過 [秒]
    property var held: null           // 走りきった直後に出しておく周

    Timer { interval: 33; repeat: true; running: root.visible && race.state === "running"; onTriggered: root.shown = race.elapsed() }
    Timer { id: holdTimer; interval: 4000; onTriggered: root.held = null }
    Connections {
        target: race
        function onLapFinished(number, time, best, valid) {
            const prev = race.laps.length > 1 ? race.laps[1].time : -1
            root.held = { number: number, time: time, best: best, valid: valid, diff: prev > 0 ? time - prev : NaN }
            holdTimer.restart()
        }
        function onStateChanged() { root.held = null; root.shown = 0 }
    }
    readonly property var sectorView: held && race.laps.length > 0
        ? race.laps[0].sectors.map((t, i) => ({ time: t, mark: race.laps[0].marks[i] })) : race.sectors
    function markColor(m) { return m === "best" ? "#b06cff" : m === "up" ? Theme.ok : m === "down" ? Theme.warn : Theme.textPrimary }

    // ---------------------------------------------------------------- 左: タイム
    Panel {
        id: timePanel
        anchors { left: parent.left; top: parent.top }
        width: (root.width - root.gap) * 0.64
        height: (root.height - 2 * root.gap) * 0.54
        radius: Theme.radius + 6
        tint: root.held && root.held.best ? "#b06cff" : Theme.accent
        tintAmount: root.held ? (root.held.best ? 0.22 : 0.08) : 0

        Text {
            id: lapLabel
            anchors { left: parent.left; top: parent.top; margins: 18 * root.u }
            font.family: Theme.fontFamily
            font.pixelSize: 30 * root.u
            font.bold: true
            color: Theme.accent
            text: root.held ? "LAP " + root.held.number : race.state === "running" ? "LAP " + race.lapNumber : race.state === "waiting" ? "スタート待ち" : "計測前"
        }
        Text {
            anchors { left: lapLabel.right; leftMargin: 14 * root.u; baseline: lapLabel.baseline }
            font.family: Theme.fontFamily
            font.pixelSize: 21 * root.u
            font.bold: true
            visible: root.held !== null
            color: root.held && root.held.best ? Theme.mix("#b06cff", Theme.textPrimary, 0.25) : Theme.textSecondary
            text: !root.held ? "" : !root.held.valid ? "参考タイム(区間を通っていないか、位置が途切れました)" : root.held.best ? "ベスト更新" : isNaN(root.held.diff) ? "" : "前の周より " + Txt.diff(root.held.diff)
        }
        Text {
            anchors { right: parent.right; top: parent.top; margins: 18 * root.u; topMargin: 22 * root.u }
            width: parent.width * 0.42
            visible: root.held === null
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideRight
            font.family: Theme.fontFamily
            font.pixelSize: 20 * root.u
            color: Theme.textSecondary
            text: race.courseIndex >= 0 ? race.courseName : "コース未設定"
        }
        NumberText {
            id: time
            anchors { left: parent.left; right: parent.right; top: lapLabel.bottom; margins: 18 * root.u; topMargin: 0 }
            height: parent.height * (root.idle ? 0.27 : 0.5)
            horizontalAlignment: Text.AlignHCenter
            bold: true
            fit: true
            pixelSize: 400
            color: race.state === "running" || root.held ? Theme.textPrimary : Theme.textSecondary
            text: root.held ? Txt.lap(root.held.time, 2) : race.state === "running" ? Txt.lap(root.shown, 2) : Txt.lap(root.idle ? race.bestTime : -1, 2)
        }
        RaceDelta {
            visible: !root.idle
            anchors { left: parent.left; right: parent.right; top: time.bottom; bottom: parent.bottom; margins: 22 * root.u; topMargin: 0 }
        }
        // 計測前: 次にすること
        Column {
            id: guide
            visible: root.idle
            anchors { left: parent.left; right: parent.right; margins: 18 * root.u }
            y: time.y + time.height + (parent.height - time.y - time.height - height) / 2 - 4 * root.u
            readonly property real k: Math.min(1, timePanel.height / (280 * root.u))   // バーが下にあって低いときは、少し詰める
            spacing: 14 * root.u * k * k
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                font.family: Theme.fontFamily
                font.pixelSize: 20 * root.u * guide.k
                color: Theme.textPrimary
                text: !motion.positionAvailable ? (race.demoAvailable ? "位置が分かりません(GPS の通信はまだありません)。「試験走行」で動きを確かめられます" : "位置が分かりません(GPS の通信はまだありません)")
                    : race.courseIndex < 0 ? "スタートラインの上で「ここをスタートに」を押してください"
                    : "「計測開始」を押して、スタートラインを通ると計り始めます" + (race.bestTime > 0 ? "(上はベスト)" : "")
            }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 12 * root.u
                RaceButton { height: 58 * root.u * guide.k; icon: "route"; text: "コース"; onClicked: root.openCourses() }
                RaceButton {
                    height: 58 * root.u * guide.k
                    icon: "flag"; text: "ここをスタートに"
                    visible: race.demo !== "circuit"
                    dimmed: !motion.positionAvailable
                    onClicked: {
                        if (race.createCourseHere()) notifications.show("レースモード", race.courseName + " を作りました。スタートラインは今の位置です", 1, "flag")
                        else notifications.show("レースモード", "位置が分からないため、決められません", 2, "flag")
                    }
                }
                RaceButton {
                    height: 58 * root.u * guide.k
                    icon: "science"; text: race.demo === "circuit" ? "試験走行をやめる" : "試験走行"
                    selected: race.demo === "circuit"
                    visible: race.demoAvailable || race.demo === "circuit"
                    onClicked: race.demo = race.demo === "circuit" ? "" : "circuit"
                }
            }
        }
    }

    // ---------------------------------------------------------------- 左: 区間
    Row {
        id: sectorRow
        anchors { left: parent.left; top: timePanel.bottom; topMargin: root.gap }
        width: timePanel.width
        height: (root.height - 2 * root.gap) * 0.17
        spacing: root.gap
        Repeater {
            model: 3
            Panel {
                id: box
                required property int index
                readonly property var s: root.sectorView[index] || ({ time: -1, mark: "" })
                readonly property bool now: !root.held && race.state === "running" && race.sector === index
                width: (sectorRow.width - 2 * root.gap) / 3
                height: sectorRow.height
                radius: Theme.radius + 4
                tint: root.markColor(s.mark)
                tintAmount: s.time > 0 && s.mark !== "" ? 0.24 : 0
                border.width: now ? 2 : 1
                border.color: now ? Theme.accent : Theme.panelBorder
                Text {
                    anchors { left: parent.left; top: parent.top; margins: 12 * root.u }
                    font.family: Theme.fontFamily
                    font.pixelSize: 18 * root.u
                    font.bold: true
                    color: box.now ? Theme.accent : Theme.textSecondary
                    text: "区間 " + (box.index + 1)
                }
                NumberText {
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 12 * root.u }
                    height: parent.height * 0.56
                    horizontalAlignment: Text.AlignRight
                    bold: true; fit: true; pixelSize: 90
                    color: box.s.time > 0 ? Theme.textPrimary : Theme.textSecondary
                    text: Txt.sec(box.s.time)
                }
            }
        }
    }

    // ---------------------------------------------------------------- 左下: 速度・回転数・G
    Row {
        id: lower
        anchors { left: parent.left; top: sectorRow.bottom; bottom: parent.bottom; topMargin: root.gap }
        width: timePanel.width
        spacing: root.gap
        component Meter: Panel {
            id: meter
            property string title: ""
            property string unitText: ""
            property string value: "--"
            property real frac: 0
            property color barColor: Theme.accent
            width: (lower.width - 2 * root.gap) / 3
            height: lower.height
            radius: Theme.radius + 4
            Text {
                id: meterTitle
                anchors { left: parent.left; top: parent.top; margins: 12 * root.u }
                font.family: Theme.fontFamily; font.pixelSize: 18 * root.u; font.bold: true
                color: Theme.textSecondary
                text: meter.title
            }
            Text {
                id: meterUnit
                anchors { right: parent.right; rightMargin: 14 * root.u; baseline: meterValue.baseline }
                font.family: Theme.fontFamily; font.pixelSize: 18 * root.u
                color: Theme.textSecondary
                text: meter.unitText
            }
            NumberText {
                id: meterValue
                anchors { left: parent.left; right: meterUnit.left; top: meterTitle.bottom; bottom: bar.top; margins: 6 * root.u; leftMargin: 12 * root.u }
                horizontalAlignment: Text.AlignRight
                bold: true; fit: true; pixelSize: 160
                text: meter.value
            }
            Rectangle {
                id: bar
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 14 * root.u }
                height: 8 * root.u; radius: height / 2
                color: Theme.mix(Theme.panelBorder, Theme.panel, 0.3)
                Rectangle { width: parent.width * Math.max(0, Math.min(1, meter.frac)); height: parent.height; radius: parent.radius; color: meter.barColor }
            }
        }
        Meter {
            title: "速度"; unitText: "km/h"
            value: VehicleSignals.has("speed") ? Math.round(VehicleSignals.value("speed")) : "--"
            frac: VehicleSignals.has("speed") ? VehicleSignals.value("speed") / 180 : 0
        }
        Meter {
            readonly property real rpm: VehicleSignals.has("rpm") ? VehicleSignals.value("rpm") : 0
            readonly property real gear: VehicleSignals.has("gear") ? VehicleSignals.value("gear") : 0
            title: gear >= 1 ? "回転数  " + Math.round(gear) + " 速" : "回転数"; unitText: "rpm"
            value: VehicleSignals.has("rpm") ? Math.round(rpm / 10) * 10 : "--"
            frac: rpm / (race.shiftTo * 1.1)
            barColor: rpm >= race.shiftTo ? Theme.error : rpm >= race.shiftFrom ? Theme.warn : Theme.accent
        }
        Panel {
            width: (lower.width - 2 * root.gap) / 3
            height: lower.height
            radius: Theme.radius + 4
            RaceGBall { anchors { fill: parent; margins: 10 * root.u } }
        }
    }

    // ---------------------------------------------------------------- 右: コースの図とラップの一覧
    Panel {
        id: mapPanel
        anchors { right: parent.right; top: parent.top; left: timePanel.right; leftMargin: root.gap }
        height: (root.height - root.gap) * 0.52
        radius: Theme.radius + 6
        RaceMap { anchors { fill: parent; margins: 8 * root.u } }
        Row {
            anchors { left: parent.left; bottom: parent.bottom; margins: 12 * root.u }
            visible: race.hasGhost
            spacing: 6 * root.u
            Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 14 * root.u; height: width; radius: width / 2; color: "transparent"; border.width: 3 * root.u; border.color: Theme.mix(Theme.textSecondary, "#ffffff", 0.7) }
            Text { anchors.verticalCenter: parent.verticalCenter; font.family: Theme.fontFamily; font.pixelSize: 16 * root.u; color: Theme.textSecondary; text: "ベストの周" }
        }
    }
    Panel {
        anchors { right: parent.right; left: mapPanel.left; top: mapPanel.bottom; topMargin: root.gap; bottom: parent.bottom }
        radius: Theme.radius + 6
        Row {
            id: sums
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 * root.u }
            Column {
                width: parent.width / 2
                Text { font.family: Theme.fontFamily; font.pixelSize: 16 * root.u; color: Theme.textSecondary; text: "ベスト" }
                NumberText { bold: true; pixelSize: 28 * root.u; text: Txt.lap(race.bestTime, 2); color: race.bestTime > 0 ? Theme.textPrimary : Theme.textSecondary; width: implicitWidth; height: implicitHeight }
            }
            Column {
                width: parent.width / 2
                Text { font.family: Theme.fontFamily; font.pixelSize: 16 * root.u; color: Theme.textSecondary; text: "区間ベストの合計" }
                NumberText { bold: true; pixelSize: 28 * root.u; text: Txt.lap(race.idealTime, 2); color: race.idealTime > 0 ? Theme.textPrimary : Theme.textSecondary; width: implicitWidth; height: implicitHeight }
            }
        }
        Rectangle { id: line; anchors { left: parent.left; right: parent.right; top: sums.bottom; margins: 14 * root.u; topMargin: 8 * root.u } height: 1; color: Theme.panelBorder }
        Text {
            anchors.centerIn: lapList
            visible: race.laps.length === 0
            font.family: Theme.fontFamily; font.pixelSize: 17 * root.u; color: Theme.textSecondary
            text: "走りきった周がここに並びます"
        }
        ListView {
            id: lapList
            anchors { left: parent.left; right: parent.right; top: line.bottom; bottom: parent.bottom; margins: 14 * root.u; topMargin: 6 * root.u }
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: race.laps
            delegate: Item {
                id: lapRow
                required property var modelData
                width: lapList.width
                height: 36 * root.u
                Text {
                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                    font.family: Theme.numberFontFamily; font.pixelSize: 19 * root.u; color: Theme.textSecondary
                    text: lapRow.modelData.number
                }
                NumberText {
                    anchors { left: parent.left; leftMargin: 44 * root.u; verticalCenter: parent.verticalCenter }
                    width: implicitWidth; height: implicitHeight
                    bold: true; pixelSize: 24 * root.u
                    color: !lapRow.modelData.valid ? Theme.textSecondary : lapRow.modelData.best ? Theme.mix("#b06cff", Theme.textPrimary, 0.2) : Theme.textPrimary
                    text: Txt.lap(lapRow.modelData.time, 2)
                }
                Text {
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    font.family: Theme.fontFamily; font.pixelSize: 18 * root.u
                    color: lapRow.modelData.best ? Theme.mix("#b06cff", Theme.textPrimary, 0.2) : Theme.textSecondary
                    text: !lapRow.modelData.valid ? "参考" : lapRow.modelData.best ? "ベスト" : race.bestTime > 0 ? Txt.diff(lapRow.modelData.time - race.bestTime) : ""
                }
            }
        }
    }
}
