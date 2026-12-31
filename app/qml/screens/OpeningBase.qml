// オープニングの土台。どのムービー(OpeningCutIn・OpeningSky・OpeningGauge・OpeningNightDrive)も、これを広げて作る。
//   SplashScreen は、ready を待って start()、画面を押されたら skip()、ended で次へ進む。
//
// ムービーは動画ファイルではなく、画像を Animator で動かす。Animator は描画のスレッドで動くので、裏でメイン画面を作っていて
// 画面のスレッドが止まっている間も、動きが止まらない(動画の再生と違い、デコードの負荷も無い)。作るときの決まり:
//  - 並び(SequentialAnimation など)の中に、Animator 以外(PauseAnimation・ScriptAction・NumberAnimation など)を混ぜない。
//    混ぜると、その並び全体が画面のスレッドで進むようになる。待ちは、見えない部品を動かすだけの Animator(各ファイルの Wait)で作る
//  - 並びの途中から始まる OpacityAnimator は、画面のスレッドが止まっていると効かない(Qt 6 で確認)。
//    出す・消すは大きさ(ScaleAnimator)で行うか、最初から動かして途中まで変わらない曲線(lateCurve)にする
//  - 最初の 1 枚は、起動画面と同じ「黒の背景 + 中央のロゴ(BootLogo)」にする(Linux の起動画面から途切れずにつながるように)
import QtQuick

Item {
    id: base
    property bool shortVersion: false       // 短め(約 3 秒)。標準は約 5 秒
    property bool night: false              // 夜の表示(昼夜で変えるムービーだけが使う)
    property int endMs: shortVersion ? 3000 : 5000
    property color statusColor: "#8c95a3"   // 下に出す「今の処理の内容」の文字の色(背景に合わせる)
    property var sources: []                // 始める前に読み終わっているべき画像
    readonly property bool ready: sources.length > 0 && sources.every(i => i.status === Image.Ready)
    readonly property bool failed: sources.some(i => i.status === Image.Error)
    property bool running: false            // start() を呼んだ(動きは、これを合図に始める)
    property bool finished: false           // 最後の場面を出し終わった(または飛ばした)
    signal ended()

    function start() {
        if (running) return
        running = true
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
    Timer { id: endTimer; interval: base.endMs; onTriggered: base.finish() }

    readonly property real unit: Math.min(width / 1280, height / 720)
    readonly property string img: "../../resources/images/opening/"
    clip: true

    // hold ミリ秒は変わらず、そのあと move ミリ秒で変わる曲線(easing.bezierCurve 用。duration は hold + move にする)
    function lateCurve(hold, move) {
        const h = hold / (hold + move), r = 1 - h
        return [h / 3, 0, h * 2 / 3, 0, h, 0, h + r / 3, 0.2, h + r * 2 / 3, 0.8, 1, 1]
    }
}
