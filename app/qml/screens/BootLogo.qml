// 起動画面・終了画面の中央に出すロゴ(OpenCruise)。
// 起動画面(SplashScreen)・終了画面(ShutdownScreen)・Linux の起動画面(Plymouth。--export-splash で書き出す)で、
// 同じ大きさ・同じ位置に出すため、大きさの決め方をここにまとめる(縦横比は保つ。縦は画面の 6 割、横は画面の半分まで)。
import QtQuick

Image {
    readonly property real aspect: 854 / 820     // 元の画像の縦横比
    source: "../../resources/images/opening/logo.png"
    width: Math.round(Math.min(parent.width * 0.5, parent.height * 0.6 * aspect))
    height: Math.round(width / aspect)
    anchors.centerIn: parent
    fillMode: Image.PreserveAspectFit
    smooth: true
    mipmap: true            // 縮小して使うので、ぎざぎざにならないように
    asynchronous: false     // 最初の 1 枚から出せるように、描く前に読み込んでおく
}
