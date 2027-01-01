// あいさつウィジェットの設定: 配置・名前。(枠は全ウィジェット共通の設定)名前そのものは 設定 > 画面と見た目 > 文字・ユーザー で変える。
import QtQuick
import OpenCruise

WidgetSettingsBase {
    id: root

    SettingsRow {
        label: "配置"
        SettingsChoice {
            model: ["左寄せ", "中央"]
            currentIndex: root.config.align === "center" ? 1 : 0
            onPicked: (i) => root.edit("align", i === 1 ? "center" : "left")
        }
    }
    SettingsRow {
        label: "名前を付ける"
        description: "ユーザー名は 設定 > 画面と見た目 > 文字・ユーザー で変更できます"
        SettingsSwitch {
            checked: root.config.showName !== false
            onToggled: (v) => root.edit("showName", v)
        }
    }
}
