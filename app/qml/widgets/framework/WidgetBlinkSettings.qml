// 点滅するウィジェットで共通して使う設定行。
import QtQuick
import OpenCruise

Column {
    id: root

    property var config: ({})
    signal edited(string key, var value)

    width: parent ? parent.width : implicitWidth

    SettingsRow {
        label: "点滅周期"
        description: "警告の点滅が明るい状態から暗くなり、明るく戻るまでの時間です(1 周)"
        WSStepper {
            value: Math.max(0.2, Math.min(5, Number(root.config.blinkInterval) || 0.76))
            from: 0.2
            to: 5.0
            step: 0.05
            decimals: 2
            suffix: " 秒"
            onMoved: (v) => root.edited("blinkInterval", v)
        }
    }
    SettingsRow {
        label: "滑らかに点滅"
        description: "オンは明るさをなめらかに変え、オフは明るい状態と暗い状態を切り替えます"
        SettingsSwitch {
            checked: root.config.blinkSmooth !== false
            onToggled: (v) => root.edited("blinkSmooth", v)
        }
    }
}
