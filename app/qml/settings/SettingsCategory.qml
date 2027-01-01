// 設定画面の「ジャンル」1 件ぶんの定義。SettingsScreen の categories に並べる。
//   SettingsCategory { key: "display"; group: "look"; icon: "monitor"; title: "画面"; words: "akarusa gamen"; page: SettingsPageDisplay {} }
// key はほかの画面から直接開くときの名前(QuickActions の page)、group は SettingsScreen の groups の id、
// icon は Material Icons のアイコン名、title は上のタブの名前、words は検索で当てる別の言い方(ローマ字・英語。空白区切り)、
// page にはタブの下に表示するページ(SettingsPage を土台にした部品)を指定する。
import QtQuick

QtObject {
    property string key: ""
    property string group: ""
    property string icon: ""
    property string title: ""
    property string words: ""
    // 表示するページ。選択されたときに生成される(未選択のジャンルは生成されない)
    property Component page: null
}
