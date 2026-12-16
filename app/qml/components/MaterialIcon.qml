// アイコンを表示する部品。name にアイコン名を渡す。
//   - "usb" や "directions_car" など: Google の Material Icons(app/resources/fonts/MaterialIcons-Regular.ttf、Apache License 2.0)。
//     名前は https://fonts.google.com/icons で探せる(合字で表示する)。
//   - "mdi:oil-temperature" のように "mdi:" を付けると: Pictogrammers の Material Design Icons
//     (app/resources/fonts/materialdesignicons-webfont.ttf、Apache License 2.0)。警告灯に近い車のアイコンが多い。
//     名前は https://pictogrammers.com/library/mdi/ で探せる(文字コードは MdiCodes.js で引く)。
//   - "text:O2" のように "text:" を付けると: その文字を太字で出す(アイコンフォントに無い記号。O2 センサーなど)。
import QtQuick
import "MdiCodes.js" as Mdi
import OpenCruise

Text {
    property string name: ""
    property int size: 24

    readonly property bool isMdi: name.startsWith("mdi:")
    readonly property bool isText: name.startsWith("text:")

    FontLoader {
        id: iconFont
        source: isMdi ? "../../resources/fonts/materialdesignicons-webfont.ttf" : "../../resources/fonts/MaterialIcons-Regular.ttf"
    }

    text: isText ? name.substring(5) : isMdi ? Mdi.glyph(name.substring(4)) : name
    font.family: isText ? Theme.fontFamily : iconFont.name
    // 文字は、アイコンと同じくらいの見た目の大きさになるよう小さめにする(2〜3 文字が size の幅に収まる)
    font.pixelSize: isText ? Math.round(size * (name.length - 5 > 2 ? 0.46 : 0.6)) : size
    font.bold: isText
    // 文字のときは、アイコンと同じ正方形の場所の中央に置く(並べたときに位置がずれないように)
    width: isText ? Math.max(size, implicitWidth) : implicitWidth
    height: isText ? size : implicitHeight
    horizontalAlignment: isText ? Text.AlignHCenter : Text.AlignLeft
    verticalAlignment: isText ? Text.AlignVCenter : Text.AlignTop
    color: Theme.textPrimary
    // 字形が読み込まれるまで、アイコン名の文字列がちらつかないようにする
    opacity: isText || iconFont.status === FontLoader.Ready ? 1 : 0
}
