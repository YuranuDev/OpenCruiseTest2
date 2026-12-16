// ウィジェットの色設定 1 つ分(SettingsRow { stacked: true } の中に置く)。
//   WidgetColorSetting {
//       config: root.config; key: "needleColor"; defaultValue: "theme"; options: root.colorOptions
//       onEdited: (k, v) => root.edit(k, v)
//   }
// ・ダークテーマ用(config[key]。以前からの保存先)とホワイトテーマ用(config[key + "Light"])を別々に決められる。
//   ホワイト用が空("")なら、ダーク用と同じ色を使う(「共通」)。
// ・用意した色に加えて、カスタム色(SettingsColorPicker)と、マイパレット(widgetStore.paletteJson。全ウィジェット共通)から選べる。
// 色を読む側は、ホワイトテーマ(!Theme.night)で config[key + "Light"] が空でなければそれを、それ以外は config[key] を使う
// (GaugeWidget の themedValue() を参照)。

import QtQuick
import OpenCruise

Column {
    id: root
    property var config: ({})
    property string key: ""
    property string defaultValue: "theme"
    // 用意した色({ label, value, swatch? })。値は "theme" / "panel" / "#rrggbb" / 呼ぶ側の特別な値("same" など)
    property var options: []
    signal edited(string key, var value)

    readonly property real unit: Theme.uiScale
    spacing: 10 * unit

    // 0 = ダーク / 1 = ホワイト。最初は今のテーマのタブを開く
    property int themeTab: Theme.night ? 0 : 1
    property bool customOpen: false
    property bool removing: false

    readonly property string darkValue: config && config[key] !== undefined && config[key] !== "" ? String(config[key]) : defaultValue
    readonly property string lightRaw: config && config[key + "Light"] !== undefined ? String(config[key + "Light"]) : ""

    readonly property string editKey: themeTab === 0 ? key : key + "Light"
    readonly property string currentValue: themeTab === 0 ? darkValue : lightRaw

    // ---- マイパレット(全ウィジェット共通) ----
    readonly property var myPalette: {
        try {
            const list = widgetStore.paletteJson !== "" ? JSON.parse(widgetStore.paletteJson) : []
            return Array.isArray(list) ? list.filter(c => /^#[0-9a-f]{6}$/i.test(String(c))).map(c => String(c).toLowerCase()) : []
        } catch (e) { return [] }
    }
    function savePalette(list) { widgetStore.paletteJson = list.length > 0 ? JSON.stringify(list) : "" }

    // 値 → 見本の色
    function swatchOf(value) {
        if (value === "") return darkValue !== "" ? swatchOf(darkValue) : Theme.accent
        if (value === "theme") return Theme.accent
        if (value === "panel") return Theme.panel
        for (let i = 0; i < options.length; ++i)
            if (options[i].value === value && options[i].swatch !== undefined) return options[i].swatch
        return /^#[0-9a-f]{6}$/i.test(value) ? value : Theme.accent
    }
    readonly property string currentHex: {
        const c = Qt.color(swatchOf(currentValue))
        const h = (x) => ("0" + Math.round(x * 255).toString(16)).slice(-2)
        return "#" + h(c.r) + h(c.g) + h(c.b)
    }
    readonly property bool currentIsCustom: /^#[0-9a-f]{6}$/i.test(currentValue)
        && options.every(o => String(o.value).toLowerCase() !== currentValue.toLowerCase())
        && myPalette.indexOf(currentValue.toLowerCase()) < 0

    readonly property var shownOptions: {
        let list = themeTab === 1 ? [{ label: "共通", value: "", swatch: swatchOf(darkValue) }] : []
        list = list.concat(options)
        if (currentIsCustom) list.push({ label: "カスタム", value: currentValue })
        return list
    }

    SettingsChoice {
        model: ["ダークテーマ", "ホワイトテーマ"]
        currentIndex: root.themeTab
        onPicked: (i) => { root.themeTab = i; root.removing = false }
    }

    SettingsColorPalette {
        width: root.width
        options: root.shownOptions
        selectedValue: root.currentValue
        showCheck: true
        onPicked: (v) => root.edited(root.editKey, v)
    }

    // マイパレット
    Text {
        width: root.width
        font.family: Theme.fontFamily
        font.pixelSize: 15 * root.unit
        color: root.removing ? Theme.error : Theme.textSecondary
        wrapMode: Text.Wrap
        text: root.removing ? "マイパレット: 消したい色を押してください"
            : (root.myPalette.length > 0 ? "マイパレット" : "マイパレット(まだありません。「今の色を保存」で追加できます)")
    }
    SettingsColorPalette {
        visible: root.myPalette.length > 0
        width: root.width
        swatchSize: 44
        options: root.myPalette.map((c, i) => ({ label: root.removing ? "消す" : "マイ" + (i + 1), value: c }))
        selectedValue: root.removing ? "" : root.currentValue.toLowerCase()
        showCheck: true
        onPicked: (v) => {
            if (root.removing) {
                const list = root.myPalette.filter(c => c !== v)
                root.savePalette(list)
                if (list.length === 0) root.removing = false
            } else {
                root.edited(root.editKey, v)
            }
        }
    }

    Flow {
        width: root.width
        spacing: 10 * root.unit
        ActionButton {
            text: root.customOpen ? "カスタム色を閉じる" : "カスタム色…"
            selected: root.customOpen
            onClicked: root.customOpen = !root.customOpen
        }
        ActionButton {
            text: "今の色を保存"
            onClicked: {
                const hex = root.currentHex
                if (root.myPalette.indexOf(hex) >= 0) return
                root.savePalette(root.myPalette.concat([hex]).slice(-24))   // 24 色まで(古いものから消える)
            }
        }
        ActionButton {
            visible: root.myPalette.length > 0
            text: root.removing ? "整理を終える" : "パレットを整理"
            selected: root.removing
            onClicked: root.removing = !root.removing
        }
    }

    SettingsColorPicker {
        visible: root.customOpen
        width: Math.min(root.width, implicitWidth)
        minValue: 0
        color: root.currentHex
        onPicked: (c) => root.edited(root.editKey, c)
    }
}
