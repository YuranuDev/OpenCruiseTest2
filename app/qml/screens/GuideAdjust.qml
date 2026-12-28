// アシスト線を手で合わせる画面(バックカメラの映像の上に重ねる)。
//  - 地面に置いた目印(幅と距離が分かる長方形)の 4 つの角に、つまみを指でドラッグして合わせる
//  - 指で角が隠れないよう、つまみは角から外側へ離して置き、指の動きの分だけ角を動かす(押した所へは飛ばない)。
//    1 目盛りずつの微調整は、選んだ角を矢印ボタンで動かす
//  - 目印の大きさ・距離・車幅などは下の段の「長さ」で決める。ハンドルを切ったときの線は「試す」で確かめる
//  - 変えたものはすぐ反映する。「やめる」で始める前に戻す
import QtQuick
import OpenCruise

Item {
    id: root
    property rect videoRect: Qt.rect(0, 0, width, height)
    property bool active: false
    // 試しに切っているハンドルの角度(線の描画に使う。0 = まっすぐ)
    property real testWheel: 0
    signal closed()

    readonly property real u: Theme.uiScale
    readonly property var guide: reverseCamera.guide
    property var before: ({})
    property int selected: 0
    property string page: "corner"    // corner / length / test

    visible: active
    function begin() { before = reverseCamera.guide; selected = 0; page = "corner"; testWheel = 0; active = true }
    function finish(keep) {
        if (!active) return
        if (!keep) reverseCamera.restoreGuide(before)
        testWheel = 0
        active = false
        closed()
    }
    function px(i) { return videoRect.x + Number(guide.quad[i * 2]) * videoRect.width }
    function py(i) { return videoRect.y + Number(guide.quad[i * 2 + 1]) * videoRect.height }
    function moveCorner(i, x, y, store) {
        const q = guide.quad.map(Number)
        // つまみが画面の外へ行って戻せなくなるのを防ぐ(角は画面の中)
        q[i * 2] = (Math.max(0, Math.min(width, x)) - videoRect.x) / videoRect.width
        q[i * 2 + 1] = (Math.max(0, Math.min(height, y)) - videoRect.y) / videoRect.height
        reverseCamera.setGuideQuad(q, store)
    }
    readonly property var names: ["手前の左", "手前の右", "奥の右", "奥の左"]

    MouseArea { anchors.fill: parent }

    // 目印の長方形(点線の代わりに細い線)
    Canvas {
        id: frame
        anchors.fill: parent
        readonly property string key: JSON.stringify(root.guide.quad) + root.selected + root.videoRect + root.active
        onKeyChanged: if (root.active) requestPaint()
        onPaint: {
            const c = getContext("2d")
            c.reset()
            c.lineWidth = 2
            c.strokeStyle = "rgba(255,255,255,0.9)"
            c.beginPath()
            for (let i = 0; i < 4; ++i) { if (i) c.lineTo(root.px(i), root.py(i)); else c.moveTo(root.px(i), root.py(i)) }
            c.closePath()
            c.stroke()
            for (let i = 0; i < 4; ++i) {   // 角の十字
                const x = root.px(i), y = root.py(i), r = 11 * root.u
                for (const [col, w] of [["rgba(0,0,0,0.7)", 5], [i === root.selected ? "#40c4ff" : "#ffffff", 2]]) {
                    c.strokeStyle = col
                    c.lineWidth = w
                    c.beginPath()
                    c.moveTo(x - r, y); c.lineTo(x + r, y); c.moveTo(x, y - r); c.lineTo(x, y + r)
                    c.stroke()
                }
            }
        }
    }

    // つまみ
    Repeater {
        model: 4
        Item {
            id: knob
            required property int index
            readonly property real size: 72 * root.u
            // 角から外側(左右)へ離す。画面の端では内側へ
            readonly property real side: index === 0 || index === 3 ? -1 : 1
            readonly property real cx: {
                const x = root.px(index) + side * 78 * root.u
                return x < size / 2 || x > root.width - size / 2 ? root.px(index) - side * 78 * root.u : x
            }
            readonly property real cy: Math.max(panel.y + panel.height + size / 2 + 4, Math.min(root.height - size / 2 - 4, root.py(index)))
            x: cx - size / 2
            y: cy - size / 2
            width: size
            height: size
            visible: root.page === "corner"
            Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: Qt.rgba(0.07, 0.08, 0.1, knobMouse.pressed ? 0.35 : 0.6)
                border.width: root.selected === knob.index ? 4 : 2
                border.color: root.selected === knob.index ? "#40c4ff" : "#ffffff"
                MaterialIcon { anchors.centerIn: parent; name: "open_with"; size: Math.round(38 * root.u); color: "#ffffff" }
            }
            MouseArea {
                id: knobMouse
                anchors.fill: parent
                anchors.margins: -6 * root.u
                preventStealing: true
                property point start
                property point corner
                onPressed: (m) => {
                    root.selected = knob.index
                    start = knobMouse.mapToItem(root, m.x, m.y)
                    corner = Qt.point(root.px(knob.index), root.py(knob.index))
                }
                onPositionChanged: (m) => {
                    if (!pressed) return
                    const p = knobMouse.mapToItem(root, m.x, m.y)
                    root.moveCorner(knob.index, corner.x + p.x - start.x, corner.y + p.y - start.y, false)
                }
                onReleased: reverseCamera.setGuideQuad(root.guide.quad, true)
                onCanceled: reverseCamera.setGuideQuad(root.guide.quad, true)
            }
        }
    }

    component PButton: Rectangle {
        id: b
        property string text: ""
        property string icon: ""
        property bool on: false
        property bool repeat: false
        signal clicked()
        readonly property real u: Theme.uiScale
        height: 56 * u
        width: Math.max(height, row.implicitWidth + 28 * u)
        radius: Theme.radius
        color: bm.pressed ? Qt.rgba(1, 1, 1, 0.35) : on ? Qt.rgba(0.25, 0.77, 1, 0.35) : Qt.rgba(1, 1, 1, 0.12)
        border.width: on ? 2 : 1
        border.color: on ? "#40c4ff" : Qt.rgba(1, 1, 1, 0.4)
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 6 * b.u
            MaterialIcon { visible: b.icon !== ""; anchors.verticalCenter: parent.verticalCenter; name: b.icon; size: Math.round(28 * b.u); color: "#ffffff" }
            Text { visible: b.text !== ""; anchors.verticalCenter: parent.verticalCenter; font.family: Theme.fontFamily; font.pixelSize: Math.round(20 * b.u); font.bold: true; color: "#ffffff"; text: b.text }
        }
        MouseArea { id: bm; anchors.fill: parent; onPressed: b.clicked(); onPressAndHold: if (b.repeat) rep.start(); onReleased: rep.stop(); onCanceled: rep.stop() }
        Timer { id: rep; interval: 60; repeat: true; onTriggered: b.clicked() }
    }
    component Num: Column {
        id: n
        property string label: ""
        property string key: ""
        property real step: 0.05
        property real from: 0
        property real to: 10
        readonly property real u: Theme.uiScale
        readonly property real value: Number(reverseCamera.guide[key])
        spacing: 4 * u
        function add(d) { reverseCamera.setGuideValue(key, Math.max(from, Math.min(to, Math.round((value + d) / step) * step))) }
        Text { font.family: Theme.fontFamily; font.pixelSize: Math.round(16 * n.u); color: "#d8d8d8"; text: n.label }
        Row {
            spacing: 6 * n.u
            PButton { icon: "remove"; repeat: true; onClicked: n.add(-n.step) }
            Text {
                width: 92 * n.u; height: 56 * n.u
                horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                font.family: Theme.numberFontFamily; font.pixelSize: Math.round(24 * n.u); font.bold: true; color: "#ffffff"
                text: n.value.toFixed(2) + " m"
            }
            PButton { icon: "add"; repeat: true; onClicked: n.add(n.step) }
        }
    }

    // ---- 操作の段。角と重ならないよう、上(ふつうは空が映る所)にまとめる ----
    Rectangle {
        id: top
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.margin }
        height: 72 * root.u
        radius: Theme.radius + 4
        color: Qt.rgba(0.07, 0.08, 0.1, 0.82)
        border.color: Qt.rgba(1, 1, 1, 0.35)
        MouseArea { anchors.fill: parent }
        Row {
            anchors { left: parent.left; leftMargin: 10 * root.u; verticalCenter: parent.verticalCenter }
            spacing: 8 * root.u
            PButton { icon: "open_with"; text: "角を合わせる"; on: root.page === "corner"; onClicked: { root.page = "corner"; root.testWheel = 0 } }
            PButton { icon: "straighten"; text: "長さ"; on: root.page === "length"; onClicked: { root.page = "length"; root.testWheel = 0 } }
            PButton { icon: "mdi:steering"; text: "切って試す"; on: root.page === "test"; onClicked: root.page = "test" }
        }
        Row {
            anchors { right: parent.right; rightMargin: 10 * root.u; verticalCenter: parent.verticalCenter }
            spacing: 8 * root.u
            PButton { icon: "restart_alt"; text: "標準"; onClicked: reverseCamera.resetGuide() }
            PButton { icon: "close"; text: "やめる"; onClicked: root.finish(false) }
            PButton { icon: "check"; text: "完了"; on: true; onClicked: root.finish(true) }
        }
    }
    Rectangle {
        id: hintBox
        anchors { horizontalCenter: parent.horizontalCenter; top: top.bottom; topMargin: 6 * root.u }
        width: Math.min(parent.width - 2 * Theme.margin, hint.implicitWidth + 32 * root.u)
        height: hint.implicitHeight + 14 * root.u
        radius: height / 2
        color: Qt.rgba(0.07, 0.08, 0.1, 0.7)
        Text {
            id: hint
            anchors.centerIn: parent
            width: Math.min(implicitWidth, root.width - 2 * Theme.margin - 32 * root.u)
            elide: Text.ElideRight
            font.family: Theme.fontFamily
            font.pixelSize: Math.round(17 * root.u)
            color: "#ffffff"
            text: root.page === "corner" ? "車の後ろの地面に、幅 " + Number(root.guide.markWidth).toFixed(2) + " m・手前 " + Number(root.guide.near).toFixed(2)
                                           + " m・奥 " + Number(root.guide.far).toFixed(2) + " m の目印を置き、十字を 4 つの角に合わせます"
                : root.page === "length" ? "距離はバンパーから測ります。目印の幅・距離は、地面に置いた物の実際の長さにしてください"
                : "左右に動かして、線の曲がり方を確かめます(実際のハンドルとは関係ありません)"
        }
    }

    Rectangle {
        id: panel
        anchors { horizontalCenter: parent.horizontalCenter; top: hintBox.bottom; topMargin: 6 * root.u }
        width: Math.min(parent.width - 2 * Theme.margin, content.width + 28 * root.u)
        height: content.height + 18 * root.u
        radius: Theme.radius + 4
        color: Qt.rgba(0.07, 0.08, 0.1, 0.72)
        border.color: Qt.rgba(1, 1, 1, 0.35)
        MouseArea { anchors.fill: parent }
        Item {
            id: content
            anchors.centerIn: parent
            width: root.page === "corner" ? cornerRow.width : root.page === "length" ? lengthRow.width : testRow.width
            height: root.page === "length" ? lengthRow.height : cornerRow.height
            // 微調整
            Row {
                id: cornerRow
                visible: root.page === "corner"
                spacing: 8 * root.u
                Repeater {
                    model: 4
                    PButton { required property int index; text: root.names[index]; on: root.selected === index; onClicked: root.selected = index }
                }
                Item { width: 10 * root.u; height: 1 }
                Repeater {
                    model: [{ i: "keyboard_arrow_left", x: -1, y: 0 }, { i: "keyboard_arrow_up", x: 0, y: -1 },
                            { i: "keyboard_arrow_down", x: 0, y: 1 }, { i: "keyboard_arrow_right", x: 1, y: 0 }]
                    PButton {
                        required property var modelData
                        icon: modelData.i
                        repeat: true
                        onClicked: root.moveCorner(root.selected, root.px(root.selected) + modelData.x, root.py(root.selected) + modelData.y, true)
                    }
                }
            }
            Flow {
                id: lengthRow
                visible: root.page === "length"
                width: Math.min(root.width - 80 * root.u, 3 * 260 * root.u)
                spacing: 14 * root.u
                Num { label: "目印の幅"; key: "markWidth"; from: 0.3; to: 4 }
                Num { label: "手前までの距離"; key: "near"; from: 0; to: 5 }
                Num { label: "奥までの距離"; key: "far"; from: 0.3; to: 10 }
                Num { label: "線の幅(車幅)"; key: "carWidth"; from: 1; to: 2.6 }
                Num { label: "線を引く距離"; key: "maxDist"; step: 0.5; from: 1; to: 6 }
                Num { label: "後輪の軸からバンパー"; key: "overhang"; from: 0; to: 2 }
            }
            Row {
                id: testRow
                visible: root.page === "test"
                spacing: 12 * root.u
                PButton { icon: "center_focus_strong"; text: "中央"; onClicked: root.testWheel = 0 }
                Item {
                    id: slider
                    width: Math.min(620 * root.u, root.width - 330 * root.u)
                    height: 56 * root.u
                    Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: 8 * root.u; radius: height / 2; color: Qt.rgba(1, 1, 1, 0.3) }
                    Rectangle {
                        width: 48 * root.u; height: width; radius: width / 2; color: "#40c4ff"
                        anchors.verticalCenter: parent.verticalCenter
                        x: (root.testWheel + 540) / 1080 * (slider.width - width)
                    }
                    MouseArea {
                        anchors.fill: parent
                        preventStealing: true
                        function put(mx) { root.testWheel = Math.round(Math.max(0, Math.min(1, (mx - 24 * root.u) / (slider.width - 48 * root.u))) * 1080 - 540) }
                        onPressed: (m) => put(m.x)
                        onPositionChanged: (m) => { if (pressed) put(m.x) }
                    }
                }
                Text {
                    width: 120 * root.u; height: 56 * root.u; verticalAlignment: Text.AlignVCenter
                    font.family: Theme.numberFontFamily; font.pixelSize: Math.round(22 * root.u); font.bold: true; color: "#ffffff"
                    text: (root.testWheel === 0 ? "" : root.testWheel > 0 ? "右 " : "左 ") + Math.abs(root.testWheel) + "°"
                }
            }
        }
    }
}
