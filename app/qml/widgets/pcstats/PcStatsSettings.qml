// PC 統計ウィジェット(PcStatsWidget)の設定: 表示する項目の選択とバーの有無。
// 項目の並びは常に WidgetRegistry.pcStatMetrics の順(CPU → GPU → メモリ)。取れない項目は、表示すると「--」になる。
import QtQuick
import OpenCruise

WidgetSettingsBase {
    id: root

    // 項目 1 つを入れる・外す。保存する並びは定義の順に揃える
    function setItem(id, on) {
        const cur = Array.isArray(root.config.items) ? root.config.items : []
        const next = on ? cur.concat([id]) : cur.filter(k => k !== id)
        root.edit("items", WidgetRegistry.pcStatMetrics.map(m => m.id).filter(k => next.indexOf(k) >= 0))
    }

    WidgetSettingsGroup {
        title: "表示"
        icon: "list"

        Repeater {
            model: WidgetRegistry.pcStatMetrics
            SettingsRow {
                required property var modelData
                label: modelData.title
                SettingsSwitch {
                    checked: Array.isArray(root.config.items) && root.config.items.indexOf(modelData.id) >= 0
                    onToggled: (v) => root.setItem(modelData.id, v)
                }
            }
        }
        SettingsRow {
            label: "バーを表示"
            description: "オフにすると名前と数値だけになり、小さいサイズでも文字が大きくなります。周波数はバーがありません"
            SettingsSwitch {
                checked: root.config.showBars !== false
                onToggled: (v) => root.edit("showBars", v)
            }
        }
    }
}
