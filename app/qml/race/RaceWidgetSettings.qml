// 加速計測用のウィジェットの設定。kind(ウィジェットの種類)で、出す行を変える。
import QtQuick
import OpenCruise

WidgetSettingsBase {
    id: root
    property string kind: ""

    SettingsRow {
        visible: root.kind === "raceGraph" || root.kind === "raceSplits"
        label: root.kind === "raceGraph" ? "最速の線を重ねる" : "最速との差を表示"
        description: root.kind === "raceGraph" ? "" : "オフにすると、通過したタイムだけになり、文字が大きくなります"
        SettingsSwitch { checked: root.config.showBest !== false; onToggled: (v) => root.edit("showBest", v) }
    }
    SettingsRow {
        visible: root.kind === "raceRangeDelta"
        label: "バーの幅"
        description: "バーがいっぱいになる、最速との差"
        SettingsChoice {
            readonly property var values: [0.5, 1, 2]
            model: ["0.5 秒", "1 秒", "2 秒"]
            currentIndex: Math.max(0, values.indexOf(root.config.range || 1))
            onPicked: (i) => root.edit("range", values[i])
        }
    }
    SettingsRow {
        visible: root.kind === "raceG"
        label: "外側の円"
        description: "円がいっぱいになる G。小さくすると、弱い加減速も大きく動きます"
        SettingsChoice {
            readonly property var values: [0.5, 1, 1.5]
            model: ["0.5 G", "1 G", "1.5 G"]
            currentIndex: Math.max(0, values.indexOf(root.config.maxG || 1))
            onPicked: (i) => root.edit("maxG", values[i])
        }
    }
}
