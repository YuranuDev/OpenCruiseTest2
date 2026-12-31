// オープニング「カットイン」。中央のロゴから始まり、斜めの帯が画面を横切って、顔・手・車の 3 枚のコマが順に入る。
// コマが抜けると、放射状の光の中にキャラクターが大きく現れて、ロゴが手前から貼り付いて終わる。
//  - 場面の時刻は times(標準・短め)。背景と道の色は、昼夜(night)で変わる
//  - 画像は extras/ の絵をもとに作ったもの(resources/images/opening/)。動きの作り方の決まりは OpeningBase
import QtQuick
import OpenCruise

OpeningBase {
    id: root
    sources: [skyDay, skyNight, bust, title, car, faceImg, handImg, carImg, rays]
    statusColor: night ? "#dfe6ff" : "#3d5a94"
    // 場面の時刻(ms。start() から)。wipe: 帯 / cut: 1 枚目のコマ(gap おきに次) / out: コマが抜ける / chara: キャラクター / title: ロゴ
    readonly property var times: shortVersion ? { wipe: 250, cut: 480, gap: 170, out: 1250, chara: 1330, title: 1650 }
                                              : { wipe: 450, cut: 850, gap: 330, out: 2450, chara: 2560, title: 3050 }
    readonly property color deep: night ? "#26388a" : "#8cc9fb"
    // 動きの中の「待ち」(何も表示しない部品 clock を動かすだけ。OpeningBase の説明)
    Item { id: clock }
    component Wait: ScaleAnimator { target: clock; from: 0; to: 1 }
    component Pic: Image { asynchronous: true; smooth: true; mipmap: true }

    // ---- 斜めの帯(左から右へ、白 → ピンク → 青 の順に画面をおおう) ----
    component Band: Rectangle {
        width: root.width * 1.7; height: root.height * 2.2
        y: -root.height * 0.6; x: -root.width * 2.2
        rotation: 12; antialiasing: true
    }
    readonly property real bandRest: -root.width * 0.35
    Band { id: band1; color: "#ffffff" }
    Band { id: band2; color: "#ffa9c0" }
    Band { id: band3; color: root.deep }

    // ---- 空と、放射状の光 ----
    Item {
        id: sky
        anchors.fill: parent
        opacity: 0
        Pic { id: skyDay; anchors.fill: parent; fillMode: Image.PreserveAspectCrop; source: root.img + "sky_day.png"; visible: skyNight.opacity < 1 }
        Pic { id: skyNight; anchors.fill: parent; fillMode: Image.PreserveAspectCrop; source: root.img + "sky_night.png"
              opacity: root.night ? 1 : 0; visible: opacity > 0 }
    }
    Item {
        id: raysBox
        width: root.width * 1.75; height: width
        x: root.width * 0.70 - width / 2; y: root.height * 0.46 - height / 2
        scale: 0
        Pic { id: rays; anchors.fill: parent; source: root.img + "rays.png"; opacity: root.night ? 0.55 : 1
              RotationAnimator on rotation { from: 0; to: 360; duration: 60000; loops: Animation.Infinite; running: root.running } }
    }

    // ---- 斜めの道と車(最後の場面) ----
    Item {
        id: road
        width: root.width * 1.2; height: root.height * 0.15
        x: -root.width * 1.4; y: root.height * 0.835
        rotation: -4
        Rectangle { anchors.fill: parent; color: root.night ? "#6f86d6" : "#7fa9ec"; antialiasing: true }
        Rectangle { width: parent.width; height: 6 * root.unit; color: "#ffffff"; antialiasing: true }
        Rectangle { width: parent.width; height: 6 * root.unit; color: "#ffffff"; anchors.bottom: parent.bottom; antialiasing: true }
        Row {
            id: dashes
            readonly property real step: Math.round(150 * root.unit)
            anchors.verticalCenter: parent.verticalCenter
            spacing: step * 0.45
            Repeater { model: 11; Rectangle { width: dashes.step * 0.55; height: 9 * root.unit; radius: height / 2; color: "#ffffff"; antialiasing: true } }
            XAnimator on x { from: 0; to: -dashes.step; duration: 360; loops: Animation.Infinite; running: root.running }
        }
        Item {
            id: carMove
            width: 190 * root.unit; height: width * 190 / 300
            x: -width * 2; y: parent.height * 0.62 - height
            Pic { id: car; anchors.fill: parent; source: root.img + "car.png" }
        }
    }

    // ---- キャラクター(色の影を 2 枚、少しずらして重ねる) ----
    component Chara: Pic {
        readonly property real rest: root.width * 0.335
        width: root.height * 1.20; height: width * 900 / 800
        x: root.width * 1.15; y: root.height * 0.045
    }
    Chara { id: shadeP; source: root.img + "shade_pink.png" }
    Chara { id: shadeB; source: root.img + "shade_blue.png" }
    Item {
        id: charaMove
        width: bust.width; height: bust.height; x: root.width * 1.15; y: root.height * 0.045
        Pic {
            id: bust; width: root.height * 1.20; height: width * 900 / 800; source: root.img + "bust.png"
            SequentialAnimation {
                running: root.running; loops: Animation.Infinite
                YAnimator { target: bust; from: 0; to: 8 * root.unit; duration: 1200; easing.type: Easing.InOutSine }
                YAnimator { target: bust; from: 8 * root.unit; to: 0; duration: 1200; easing.type: Easing.InOutSine }
            }
        }
    }

    // ---- 3 枚のコマ(斜めの枠。中の絵は、まっすぐのままゆっくり流れる) ----
    component Cut: Item {
        id: cut
        property real cx: 0
        property color back: "#ffffff"
        default property alias inner: holder.data
        width: root.width * 0.375; height: root.height * 1.5
        x: cx - width / 2
        readonly property real restY: -root.height * 0.25
        Rectangle {
            id: frame
            anchors.fill: parent; rotation: 12; antialiasing: true; color: "#ffffff"
            Rectangle {
                anchors.fill: parent; anchors.margins: 7 * root.unit; anchors.leftMargin: 7 * root.unit; color: cut.back; clip: true
                Pic { width: Math.max(parent.width, parent.height) * 1.3; height: width; anchors.centerIn: parent; source: root.img + "dots.png"; fillMode: Image.Tile; opacity: 0.9 }
                Item { id: holder; anchors.centerIn: parent; width: root.width * 0.375; height: root.height; rotation: -12 }
            }
        }
    }
    Cut {
        id: cut1; cx: root.width * 0.165; back: "#ffc2d1"; y: -root.height * 2.2
        Item { id: pan1; width: parent.width; height: parent.height
            Pic { id: faceImg; readonly property real k: root.height / 720 * 1.42; source: root.img + "bust.png"
                  width: 800 * k; height: 900 * k; x: parent.width / 2 - 345 * k; y: parent.height * 0.47 - 215 * k } }
    }
    Cut {
        id: cut2; cx: root.width * 0.50; back: "#a9d8ff"; y: root.height * 1.8
        Item { id: pan2; width: parent.width; height: parent.height
            Pic { id: handImg; readonly property real k: root.height / 720 * 1.75; source: root.img + "bust.png"
                  width: 800 * k; height: 900 * k; x: parent.width * 0.56 - 690 * k; y: parent.height * 0.50 - 560 * k } }
    }
    Cut {
        id: cut3; cx: root.width * 0.835; back: "#ffe08a"; y: -root.height * 2.2
        Item { id: pan3; width: parent.width; height: parent.height
            Item {
                width: root.width * 0.9; height: root.height * 0.2; anchors.horizontalCenter: parent.horizontalCenter; y: parent.height * 0.52
                Rectangle { anchors.fill: parent; color: "#7fa9ec" }
                Rectangle { width: parent.width; height: 6 * root.unit; color: "#ffffff" }
                Rectangle { width: parent.width; height: 6 * root.unit; color: "#ffffff"; anchors.bottom: parent.bottom }
                Row {
                    id: dashes3
                    spacing: 80 * root.unit; anchors.verticalCenter: parent.verticalCenter
                    Repeater { model: 9; Rectangle { width: 100 * root.unit; height: 12 * root.unit; radius: height / 2; color: "#ffffff" } }
                    XAnimator on x { from: 0; to: -180 * root.unit; duration: 260; loops: Animation.Infinite; running: root.running }
                }
            }
            Pic { id: carImg; source: root.img + "car.png"; width: 330 * root.unit; height: width * 190 / 300
                  x: (parent.width - width) / 2; y: parent.height * 0.64 - height
                  SequentialAnimation {
                      running: root.running; loops: Animation.Infinite
                      YAnimator { target: carImg; from: root.height * 0.64 - carImg.height; to: root.height * 0.64 - carImg.height - 7 * root.unit; duration: 130 }
                      YAnimator { target: carImg; from: root.height * 0.64 - carImg.height - 7 * root.unit; to: root.height * 0.64 - carImg.height; duration: 130 }
                  } }
        }
    }

    // ---- 広がる輪と星(ロゴが貼り付いた瞬間) ----
    readonly property real tx: width * 0.255
    readonly property real ty: height * 0.40
    Rectangle {
        id: ring
        width: root.width * 1.9; height: width; radius: width / 2; x: root.tx - width / 2; y: root.ty - width / 2
        color: "transparent"; border.color: "#ffffff"; border.width: 70 * root.unit; antialiasing: true; scale: 0
    }
    Repeater {
        id: stars
        model: {
            const list = [], kinds = ["star_yellow", "star_pink", "sparkle", "star_blue"]
            for (let i = 0; i < 16; ++i) list.push({ a: i * 22.5 + (i % 3) * 5, d: 330 + (i * 83) % 190, s: 30 + (i * 41) % 36, kind: kinds[i % 4], delay: (i % 3) * 35 })
            return list
        }
        Pic {
            id: star
            required property var modelData
            readonly property real px: root.tx - width / 2
            readonly property real py: root.ty - height / 2
            readonly property real rad: modelData.a * Math.PI / 180
            width: Math.round(modelData.s * root.unit); height: width; x: px; y: py; scale: 0
            source: root.img + modelData.kind + ".png"
            SequentialAnimation {
                running: root.running
                Wait { duration: root.times.title + 190 + star.modelData.delay }
                ParallelAnimation {
                    XAnimator { target: star; from: star.px; to: star.px + Math.cos(star.rad) * star.modelData.d * root.unit * 1.2; duration: 1000; easing.type: Easing.OutCubic }
                    YAnimator { target: star; from: star.py; to: star.py + Math.sin(star.rad) * star.modelData.d * root.unit; duration: 1000; easing.type: Easing.OutCubic }
                    RotationAnimator { target: star; from: 0; to: 240; duration: 1000; easing.type: Easing.OutCubic }
                    SequentialAnimation {
                        ScaleAnimator { target: star; from: 0; to: 1; duration: 260; easing.type: Easing.OutBack }
                        Wait { duration: 400 }
                        ScaleAnimator { target: star; from: 1; to: 0; duration: 340; easing.type: Easing.InBack }
                    }
                }
            }
        }
    }

    // ---- ロゴ(手前から貼り付く) ----
    Item {
        id: titleBox
        width: title.width; height: title.height; x: root.tx - width / 2; y: root.ty - height / 2; scale: 0
        Pic { id: title; height: Math.round(Math.min(root.height * 0.72, root.width * 0.45 * 820 / 854)); width: Math.round(height * 854 / 820); source: root.img + "logo.png" }
    }

    // 始まりのロゴ(BootLogo は中央に固定なので、動かすのは外側の firstBox)
    Item { id: firstBox; width: root.width; height: root.height; BootLogo { id: firstLogo } }

    // ==== 動き ====
    ParallelAnimation {
        running: root.running
        SequentialAnimation {
            Wait { duration: root.times.wipe - 180 }
            ScaleAnimator { target: firstLogo; from: 1; to: 0.9; duration: 180; easing.type: Easing.OutQuad }
            ScaleAnimator { target: firstLogo; from: 0.9; to: 1.08; duration: 130; easing.type: Easing.OutQuad }
            ParallelAnimation {     // 帯と一緒に、右へ飛んでいく
                XAnimator { target: firstBox; from: 0; to: root.width * 0.95; duration: 260; easing.type: Easing.InCubic }
                RotationAnimator { target: firstLogo; from: 0; to: 24; duration: 260; easing.type: Easing.InCubic }
            }
        }
        SequentialAnimation { Wait { duration: root.times.wipe }       XAnimator { target: band1; from: -root.width * 2.2; to: root.bandRest; duration: 360; easing.type: Easing.InOutQuad } }
        SequentialAnimation { Wait { duration: root.times.wipe + 80 }  XAnimator { target: band2; from: -root.width * 2.2; to: root.bandRest; duration: 360; easing.type: Easing.InOutQuad } }
        SequentialAnimation { Wait { duration: root.times.wipe + 160 } XAnimator { target: band3; from: -root.width * 2.2; to: root.bandRest; duration: 360; easing.type: Easing.InOutQuad } }
        // コマ: 上・下・上から入って、反対側へ抜ける。中の絵は少しずつ流れる
        SequentialAnimation {
            Wait { duration: root.times.cut }
            YAnimator { target: cut1; from: -root.height * 2.2; to: cut1.restY; duration: 260; easing.type: Easing.OutCubic }
            Wait { duration: root.times.out - root.times.cut - 260 }
            YAnimator { target: cut1; from: cut1.restY; to: root.height * 1.8; duration: 280; easing.type: Easing.InCubic }
        }
        SequentialAnimation {
            Wait { duration: root.times.cut + root.times.gap }
            YAnimator { target: cut2; from: root.height * 1.8; to: cut2.restY; duration: 260; easing.type: Easing.OutCubic }
            Wait { duration: root.times.out + 60 - root.times.cut - root.times.gap - 260 }
            YAnimator { target: cut2; from: cut2.restY; to: -root.height * 2.2; duration: 280; easing.type: Easing.InCubic }
        }
        SequentialAnimation {
            Wait { duration: root.times.cut + root.times.gap * 2 }
            YAnimator { target: cut3; from: -root.height * 2.2; to: cut3.restY; duration: 260; easing.type: Easing.OutCubic }
            Wait { duration: root.times.out + 120 - root.times.cut - root.times.gap * 2 - 260 }
            YAnimator { target: cut3; from: cut3.restY; to: root.height * 1.8; duration: 280; easing.type: Easing.InCubic }
        }
        SequentialAnimation { Wait { duration: root.times.cut } XAnimator { target: pan1; from: -26 * root.unit; to: 14 * root.unit; duration: root.times.out - root.times.cut + 400 } }
        SequentialAnimation { Wait { duration: root.times.cut + root.times.gap } XAnimator { target: pan2; from: 30 * root.unit; to: -10 * root.unit; duration: root.times.out - root.times.cut + 200 } }
    }
    OpacityAnimator {      // 帯が通り切ったら、うしろを空に替える(コマの裏で済ませる)
        running: root.running
        target: sky; from: 0; to: 1; duration: root.times.wipe + 900
        easing.type: Easing.BezierSpline
        easing.bezierCurve: root.lateCurve(root.times.wipe + 560, 340)
    }
    ParallelAnimation {
        running: root.running
        SequentialAnimation { Wait { duration: root.times.out } ScaleAnimator { target: raysBox; from: 0; to: 1; duration: 600; easing.type: Easing.OutCubic } }
        SequentialAnimation { Wait { duration: root.times.chara }       XAnimator { target: shadeP; from: root.width * 1.15; to: shadeP.rest - 24 * root.unit; duration: 380; easing.type: Easing.OutCubic } }
        SequentialAnimation { Wait { duration: root.times.chara + 70 }  XAnimator { target: shadeB; from: root.width * 1.15; to: shadeB.rest + 22 * root.unit; duration: 400; easing.type: Easing.OutCubic } }
        SequentialAnimation { Wait { duration: root.times.chara + 140 } XAnimator { target: charaMove; from: root.width * 1.15; to: shadeP.rest; duration: 460; easing.type: Easing.OutBack; easing.overshoot: 0.9 } }
        SequentialAnimation { Wait { duration: root.times.chara + 160 } XAnimator { target: road; from: -root.width * 1.4; to: -root.width * 0.1; duration: 420; easing.type: Easing.OutCubic } }
        SequentialAnimation { Wait { duration: root.times.chara + 420 } XAnimator { target: carMove; from: -carMove.width * 2; to: root.width * 0.30; duration: 900; easing.type: Easing.OutCubic } }
        SequentialAnimation {
            Wait { duration: root.times.title }
            ScaleAnimator { target: titleBox; from: 2.8; to: 0.92; duration: 200; easing.type: Easing.InQuad }
            ScaleAnimator { target: titleBox; from: 0.92; to: 1.05; duration: 130; easing.type: Easing.OutQuad }
            ScaleAnimator { target: titleBox; from: 1.05; to: 1; duration: 150; easing.type: Easing.InOutQuad }
        }
        SequentialAnimation { Wait { duration: root.times.title } RotationAnimator { target: titleBox; from: -10; to: 0; duration: 300; easing.type: Easing.OutQuad } }
        SequentialAnimation { Wait { duration: root.times.title + 190 } ScaleAnimator { target: ring; from: 0; to: 1.3; duration: 620; easing.type: Easing.OutQuad } }
    }
}
