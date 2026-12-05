// ガイド線の形(奥行き感・幅・長さ)の調整。バックカメラ画面のパネルと設定画面の両方で使う。
// 値は reverseCamera に直接書く(どちらから変えても同じ設定)。
import QtQuick
import OpenCruise

Column {
    id: root
    readonly property real unit: Theme.uiScale
    spacing: 12 * unit

    component Line: Row {
        id: line
        readonly property real unit: Theme.uiScale   // インラインコンポーネントは外側の id を参照できない
        property string label: ""
        property alias stepper: st
        property real value: 0
        property real from: 0
        property real to: 100
        property real step: 10
        signal moved(real v)
        spacing: 16 * line.unit
        Text {
            width: 150 * line.unit
            anchors.verticalCenter: parent.verticalCenter
            font.family: Theme.fontFamily
            font.pixelSize: 22 * line.unit
            font.bold: true
            color: Theme.textPrimary
            text: line.label
        }
        WSStepper {
            id: st
            anchors.verticalCenter: parent.verticalCenter
            value: line.value; from: line.from; to: line.to; step: line.step
            onMoved: (v) => line.moved(v)
        }
    }

    Line { label: "奥行き感"; value: reverseCamera.guideDepth; from: 0; to: 100; step: 10
           onMoved: (v) => reverseCamera.guideDepth = v }
    Line { label: "幅"; value: reverseCamera.guideWidth; from: 50; to: 150; step: 5
           onMoved: (v) => reverseCamera.guideWidth = v }
    Line { label: "長さ"; value: reverseCamera.guideLength; from: 50; to: 150; step: 5
           onMoved: (v) => reverseCamera.guideLength = v }

    ActionButton {
        text: "標準に戻す"
        onClicked: reverseCamera.resetGuideShape()
    }
}
