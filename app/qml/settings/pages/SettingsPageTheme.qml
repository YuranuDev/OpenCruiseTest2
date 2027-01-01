// 設定「画面と見た目 > 見た目」。見本を見ながら変える画面(LookScreen)への入口。
import QtQuick
import OpenCruise

SettingsPage {
    SettingsSection {
        title: "見た目"
        icon: "palette"

        SettingsRow {
            label: "見本を見ながら変える"
            keepDescription: true
            description: "ホーム画面の見本を見ながら、背景・テーマと色・メーター・文字・バーを、昼用と夜用で変えられます"
            ActionButton {
                text: "開く"
                selected: true
                onClicked: QuickActions.run("look")
            }
        }
        SettingsInfoRow { label: "昼のテーマ"; value: themeSettings.dayProfile.style === "classic" ? "クラシック" : "シンプル" }
        SettingsInfoRow { label: "夜のテーマ"; value: themeSettings.nightProfile.style === "classic" ? "クラシック" : "シンプル" }
        SettingsNote { text: "ウィジェットの配置と飾りの画像は、ホームの「編集」で変えます。" }
    }
}
