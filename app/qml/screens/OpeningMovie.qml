// 起動画面のオープニング。黒の背景の中央にあるロゴ(BootLogo と同じ位置)から始まり、空が広がって、道を車が走り、
// キャラクターが跳び出し、ロゴが左に出て終わる。終わったあとも、閉じられるまで最後の場面のまま小さく動き続ける。
//
//  - 動画ファイルではなく、画像を Animator で動かす。Animator は描画のスレッドで動くので、裏でメイン画面を作っていて
//    画面のスレッドが止まっている間も、動きが止まらない(動画の再生と違い、デコードの負荷も無い)。
//    そのため、動きの中では Animator 以外(PauseAnimation・ScriptAction・NumberAnimation など)を混ぜないこと。
//    混ぜると、その並び全体が画面のスレッドで進むようになる。待ちは Wait(見えない部品を動かすだけの Animator)で作る。
//    もう 1 つ、並びの途中から始まる OpacityAnimator は、画面のスレッドが止まっていると効かない(Qt 6 で確認)。
//    出す・消すは大きさ(ScaleAnimator)で行い、濃さを変えるとき(空の背景)は、最初から動かして途中まで変わらない曲線にする
//  - 長さは shortVersion で変える(標準 約 5 秒 / 短め 約 3 秒)。場面の順番は同じで、時刻だけが違う(times)
//  - 音(systemSound の起動音「オープニング」)は、この時刻に合わせて作ってある(resources/sounds/opening/)。
//    times を変えたら、音も作り直すこと
//  - 背景は昼(空色)と夜(夜空)があり、night で切り替わる(途中で変わっても、なめらかに切り替える)
//  - 画像は extras/ の絵をもとに、周りの余白を切って縮めたもの(resources/images/opening/)
import QtQuick
import OpenCruise

Item {
    id: root

    property bool shortVersion: false
    property bool night: false
    // 画像がそろった(start() を呼んでよい)/ 画像を読めなかった(オープニングなしで進む)
    readonly property bool ready: sources.every(i => i.status === Image.Ready)
    readonly property bool failed: sources.some(i => i.status === Image.Error)
    readonly property var sources: [skyDay, skyNight, tachie, title, car]
    property bool running: false     // start() を呼んだ
    property bool finished: false    // 最後の場面を出し終わった(または飛ばした)
    signal ended()

    // 場面の時刻(ms。start() から)。burst: 空が広がる / road: 道と車 / jump: キャラクター / title: ロゴ / end: 終わり
    readonly property var times: shortVersion ? { burst: 250, road: 650, jump: 850, title: 1400, end: 3000 }
                                              : { burst: 500, road: 1000, jump: 1850, title: 2650, end: 5000 }

    function start() {
        if (running) return
        running = true
        burstMove.start(); skyShow.start(); roadMove.start(); jumpMove.start(); titleMove.start()
        for (let i = 0; i < stars.count; ++i) stars.itemAt(i).go()
        endTimer.start()
    }
    // 飛ばす。終わったことにするだけで、動きはそのまま続ける(注意事項の画面がすぐ上に重なる。起動の待ちが残っていれば、
    // 最後の場面まで動いて待つ)
    function skip() {
        if (finished) return
        endTimer.stop()
        finish()
    }
    function finish() { finished = true; ended() }
    Timer { id: endTimer; interval: root.times.end; onTriggered: root.finish() }

    readonly property real unit: Math.min(width / 1280, height / 720)
    clip: true

    // 動きの中の「待ち」(何も表示しない部品 clock を動かすだけ。ファイル先頭の説明)
    Item { id: clock }
    component Wait: ScaleAnimator { target: clock; from: 0; to: 1 }

    // ---- 空(中央から円が広がり、そのあと背景の画像になる) ----
    readonly property real reach: Math.ceil(Math.hypot(width, height) * 1.04)
    component Wave: Rectangle {
        width: root.reach; height: root.reach; radius: root.reach / 2
        anchors.centerIn: parent
        antialiasing: true
        scale: 0
    }
    Wave { id: wave1; color: "#ffffff" }
    Wave { id: wave2; color: "#ffb8c8" }
    Wave { id: wave3; color: root.night ? "#2a3d8f" : "#bfe1fd" }
    Item {
        id: sky
        anchors.fill: parent
        opacity: 0
        // 少し大きめに置いて、ゆっくり流す(走っている感じ)
        Item {
            id: skyDrift
            width: parent.width * 1.08; height: parent.height * 1.08
            y: -parent.height * 0.04
            Image { id: skyDay; anchors.fill: parent; fillMode: Image.PreserveAspectCrop; asynchronous: true
                    source: "../../resources/images/opening/sky_day.png"
                    visible: skyNight.opacity < 1 }   // 重ねたまま全体を薄く出すと、夜空に昼の色が透けるので
            Image { id: skyNight; anchors.fill: parent; fillMode: Image.PreserveAspectCrop; asynchronous: true
                    source: "../../resources/images/opening/sky_night.png"
                    opacity: root.night ? 1 : 0
                    visible: opacity > 0
                    Behavior on opacity { enabled: root.running; NumberAnimation { duration: 500 } } }
        }
        XAnimator { target: skyDrift; from: 0; to: -root.width * 0.08; duration: 24000; running: root.running }
    }

    // ---- 道(左から伸びる)と、流れる白線 ----
    Item {
        id: road
        width: parent.width; height: Math.round(root.height * 0.125)
        y: Math.round(root.height * 0.79)
        x: -width * 1.05
        clip: true       // 流れる白線が、道の外にはみ出さないように
        Rectangle { anchors.fill: parent; color: root.night ? "#6f86d6" : "#8fb4ee" }
        Rectangle { width: parent.width; height: Math.max(2, 5 * root.unit); color: "#ffffff" }
        Rectangle { width: parent.width; height: Math.max(2, 5 * root.unit); color: "#ffffff"; anchors.bottom: parent.bottom }
        Row {
            id: dashes
            readonly property real step: Math.round(150 * root.unit)
            anchors.verticalCenter: parent.verticalCenter
            spacing: step * 0.45
            Repeater {
                model: Math.ceil(root.width / Math.max(1, dashes.step)) + 2
                Rectangle { width: dashes.step * 0.55; height: 9 * root.unit; radius: height / 2; color: "#ffffff" }
            }
            XAnimator on x { from: 0; to: -dashes.step; duration: 420; loops: Animation.Infinite; running: root.running }
        }
    }

    // ---- 車(左から走ってきて、道の上を走り続ける) ----
    Item {
        id: carMove
        width: Math.round(200 * root.unit); height: Math.round(width * 190 / 300)
        y: road.y + road.height * 0.60 - height
        x: -width * 1.6
        readonly property real restX: Math.round(root.width * 0.485)
        Image {
            id: car
            width: parent.width; height: parent.height
            source: "../../resources/images/opening/car.png"
            asynchronous: true; smooth: true; mipmap: true
            SequentialAnimation {
                running: root.running; loops: Animation.Infinite
                YAnimator { target: car; from: 0; to: -4 * root.unit; duration: 170; easing.type: Easing.InOutSine }
                YAnimator { target: car; from: -4 * root.unit; to: 0; duration: 170; easing.type: Easing.InOutSine }
            }
        }
    }

    // ---- 星(空が広がるとき中央から、ロゴが出るときロゴから飛び散る) ----
    Repeater {
        id: stars
        // cx, cy: 出る場所(画面に対する割合)/ late: ロゴと一緒に出る / a: 向き(度)/ d: 飛ぶ距離 / s: 大きさ
        model: {
            const list = [], kinds = ["star_yellow", "star_pink", "sparkle", "star_blue"]
            for (let i = 0; i < 14; ++i)
                list.push({ late: false, cx: 0.5, cy: 0.5, a: i * 360 / 14 + (i % 3) * 7, d: 330 + (i * 97) % 250, s: 34 + (i * 41) % 34, kind: kinds[i % 4], delay: (i % 3) * 40 })
            for (let i = 0; i < 12; ++i)
                list.push({ late: true, cx: 0.29, cy: 0.42, a: i * 30 + (i % 2) * 9, d: 300 + (i * 71) % 120, s: 26 + (i * 37) % 26, kind: kinds[(i + 1) % 4], delay: (i % 2) * 50 })
            return list
        }
        Image {
            id: star
            required property var modelData
            readonly property real px: root.width * modelData.cx - width / 2
            readonly property real py: root.height * modelData.cy - height / 2
            readonly property real rad: modelData.a * Math.PI / 180
            readonly property int wait: (modelData.late ? root.times.title + 140 : root.times.burst + 60) + modelData.delay
            function go() { fly.start() }
            width: Math.round(modelData.s * root.unit); height: width
            x: px; y: py
            scale: 0
            source: "../../resources/images/opening/" + modelData.kind + ".png"
            asynchronous: true; smooth: true; mipmap: true
            SequentialAnimation {
                id: fly
                Wait { duration: star.wait }
                ParallelAnimation {
                    XAnimator { target: star; from: star.px; to: star.px + Math.cos(star.rad) * star.modelData.d * root.unit * 1.25; duration: 950; easing.type: Easing.OutCubic }
                    YAnimator { target: star; from: star.py; to: star.py + Math.sin(star.rad) * star.modelData.d * root.unit; duration: 950; easing.type: Easing.OutCubic }
                    RotationAnimator { target: star; from: 0; to: star.modelData.late ? -200 : 260; duration: 950; easing.type: Easing.OutCubic }
                    SequentialAnimation {
                        ScaleAnimator { target: star; from: 0; to: 1; duration: 300; easing.type: Easing.OutBack }
                        Wait { duration: 300 }
                        ScaleAnimator { target: star; from: 1; to: 0; duration: 350; easing.type: Easing.InBack }
                    }
                }
            }
        }
    }

    // ---- きらめき(空の上でゆっくり点滅する) ----
    Item {
        anchors.fill: parent
        Repeater {
            model: [ { x: 0.06, y: 0.14, s: 40, t: 900 }, { x: 0.52, y: 0.10, s: 34, t: 1100 }, { x: 0.93, y: 0.20, s: 46, t: 1000 },
                     { x: 0.55, y: 0.46, s: 26, t: 1250 }, { x: 0.95, y: 0.60, s: 30, t: 850 }, { x: 0.03, y: 0.60, s: 28, t: 1150 } ]
            Image {
                id: twinkle
                required property var modelData
                x: root.width * modelData.x - width / 2; y: root.height * modelData.y - height / 2
                width: Math.round(modelData.s * root.unit); height: width
                source: "../../resources/images/opening/sparkle.png"
                asynchronous: true; smooth: true; mipmap: true
                scale: 0
                SequentialAnimation {
                    running: root.running
                    Wait { duration: root.times.burst + 700 }
                    SequentialAnimation {
                        loops: Animation.Infinite
                        ScaleAnimator { target: twinkle; from: 0; to: 1; duration: twinkle.modelData.t; easing.type: Easing.InOutSine }
                        ScaleAnimator { target: twinkle; from: 1; to: 0; duration: twinkle.modelData.t; easing.type: Easing.InOutSine }
                    }
                }
            }
        }
    }

    // ---- ロゴ(左。弾むように出る) ----
    Item {
        id: titleBox
        width: title.width; height: title.height
        x: Math.round(root.width * 0.29 - width / 2); y: Math.round(root.height * 0.395 - height / 2)
        scale: 0
        Image {
            id: title
            readonly property real aspect: 854 / 820
            height: Math.round(Math.min(root.height * 0.72, root.width * 0.46 / aspect)); width: Math.round(height * aspect)
            source: "../../resources/images/opening/logo.png"
            asynchronous: true; smooth: true; mipmap: true
        }
    }

    // ---- キャラクター(右下から跳び出し、そのあとゆっくり浮き沈みする) ----
    Item {
        id: tachieMove
        width: Math.round(height * 585 / 1180); height: Math.round(root.height * 1.0)
        x: Math.round(Math.min(root.width * 0.77 - width / 2, root.width - width * 1.02))
        readonly property real restY: -Math.round(root.height * 0.005)
        y: root.height * 1.1
        transformOrigin: Item.Bottom
        Image {
            id: tachie
            width: parent.width; height: parent.height
            source: "../../resources/images/opening/tachie.png"
            asynchronous: true; smooth: true; mipmap: true
            SequentialAnimation {
                running: root.running; loops: Animation.Infinite
                YAnimator { target: tachie; from: 0; to: 9 * root.unit; duration: 1100; easing.type: Easing.InOutSine }
                YAnimator { target: tachie; from: 9 * root.unit; to: 0; duration: 1100; easing.type: Easing.InOutSine }
            }
        }
    }

    // ---- 始まりのロゴ(起動画面のロゴと同じ位置・大きさ。ふくらんで、消える) ----
    BootLogo { id: firstLogo }

    // ==== 動き(どれも start() から。Animator と Wait だけで作る) ====
    ParallelAnimation {
        id: burstMove
        SequentialAnimation {
            Wait { duration: root.times.burst - 200 }
            ScaleAnimator { target: firstLogo; from: 1; to: 0.88; duration: 200; easing.type: Easing.OutQuad }
            ScaleAnimator { target: firstLogo; from: 0.88; to: 1.2; duration: 170; easing.type: Easing.OutQuad }
            ParallelAnimation {
                ScaleAnimator { target: firstLogo; from: 1.2; to: 0; duration: 240; easing.type: Easing.InBack }
                RotationAnimator { target: firstLogo; from: 0; to: 14; duration: 240; easing.type: Easing.InQuad }
            }
        }
        SequentialAnimation {
            Wait { duration: root.times.burst }
            ScaleAnimator { target: wave1; from: 0; to: 1; duration: 420; easing.type: Easing.OutQuad }
        }
        SequentialAnimation {
            Wait { duration: root.times.burst + 80 }
            ScaleAnimator { target: wave2; from: 0; to: 1; duration: 420; easing.type: Easing.OutQuad }
        }
        SequentialAnimation {
            Wait { duration: root.times.burst + 160 }
            ScaleAnimator { target: wave3; from: 0; to: 1; duration: 420; easing.type: Easing.OutQuad }
        }
    }
    // 円が広がりきるまで 0 のままで、そのあと 0.35 秒で背景の画像を出す(start() と同時に始める。ファイル先頭の説明)
    OpacityAnimator {
        id: skyShow
        target: sky; from: 0; to: 1
        duration: root.times.burst + 830
        readonly property real hold: (root.times.burst + 480) / duration
        readonly property real rest: 1 - hold
        easing.type: Easing.BezierSpline
        easing.bezierCurve: [hold / 3, 0, hold * 2 / 3, 0, hold, 0, hold + rest / 3, 0.33, hold + rest * 2 / 3, 0.67, 1, 1]
    }
    ParallelAnimation {
        id: roadMove
        SequentialAnimation {
            Wait { duration: root.times.road }
            XAnimator { target: road; from: -road.width * 1.05; to: 0; duration: 420; easing.type: Easing.OutCubic }
        }
        SequentialAnimation {
            Wait { duration: root.times.road + 180 }
            XAnimator { target: carMove; from: -carMove.width * 1.6; to: carMove.restX; duration: root.shortVersion ? 1000 : 1500; easing.type: Easing.OutCubic }
        }
    }
    ParallelAnimation {
        id: jumpMove
        SequentialAnimation {
            Wait { duration: root.times.jump }
            YAnimator { target: tachieMove; from: root.height * 1.1; to: tachieMove.restY; duration: 620; easing.type: Easing.OutBack; easing.overshoot: 1.1 }
        }
        SequentialAnimation {
            Wait { duration: root.times.jump }
            RotationAnimator { target: tachieMove; from: 14; to: 0; duration: 760; easing.type: Easing.OutBack }
        }
    }
    ParallelAnimation {
        id: titleMove
        SequentialAnimation {
            Wait { duration: root.times.title }
            ScaleAnimator { target: titleBox; from: 0; to: 1; duration: 560; easing.type: Easing.OutBack; easing.overshoot: 2.2 }
        }
        SequentialAnimation {
            Wait { duration: root.times.title }
            RotationAnimator { target: titleBox; from: -16; to: 0; duration: 620; easing.type: Easing.OutBack; easing.overshoot: 2.2 }
        }
    }
}
