// ウィジェットの警告表示で使う点滅。periodSeconds は明るい→暗い→明るいの 1 周の長さ。
import QtQuick

Item {
    id: root

    property bool active: false
    property real periodSeconds: 0.76
    property bool smooth: true
    property real lowValue: 0.35
    property bool brightPhase: true
    readonly property real safePeriodSeconds: Math.max(0.2, Math.min(5, Number(periodSeconds) || 0.76))
    readonly property int halfCycleMs: Math.round(safePeriodSeconds * 500)
    property real value: active && !brightPhase ? lowValue : 1.0

    width: 0
    height: 0
    visible: false

    onActiveChanged: brightPhase = true

    Behavior on value {
        enabled: root.active && root.smooth
        NumberAnimation {
            duration: root.halfCycleMs
            easing.type: Easing.InOutSine
        }
    }

    Timer {
        interval: root.halfCycleMs
        repeat: true
        running: root.active
        onTriggered: root.brightPhase = !root.brightPhase
    }
}
