// 配置エリア上の 1 つのウィジェットの入れ物。位置・大きさ(グリッド)、ドラッグ移動、スナップ、
// タップ/ダブルタップの振り分け、表示・消去のアニメーションを受け持つ。ウィジェットの中身は知らない。
//
// ドラッグ: 長押し(約 0.5 秒)すると編集モードに入って持ち上がり、そのままドラッグで動かせる(動かさずに離すと、選んでメニューを出す)。
// ウィジェット自身が横スワイプなどの操作を持つ場合に衝突しないため、長押しにしている。定義(WidgetRegistry)の dragStart を
// "immediate" にすると、少し動かしただけで持ち上がる。移動中は WidgetArea が配置エリアを表示し、離すと最寄りの空きマスへスナップする。
//
// 編集モード(area.editMode)のとき: 中身の操作は受けず、上に編集用の表示(editLayer)を重ねる。
//  - すべてのウィジェットに、削除(左上の ×)と、大きさのつまみ(右下)を出す
//  - 選んでいないものの中身は、area.editLook に合わせて半透明・枠だけにする(動かしている間は普通に見せる)
//  - 右下のつまみをつかんで動かすと、マス単位で大きさを変える(最小・最大サイズの範囲で、隣のウィジェットには重ならない。
//    離したときに保存)。つまんでいる間は、ほかのボタンを隠し、大きさ「3 x 2」を出す
//  - タップで選択/解除(選ぶと WidgetActionMenu が横に出る)、ダブルタップで設定、少し動かすとすぐドラッグ
//    (選択中の 1 つなら、選択中のものをまとめて動かす)
//  - 押し間違えを防ぐため: 2 つのボタンは反対の角に離して置き、ドラッグ中は出さない。
//    削除は 2 回押し(1 回目で赤い「削除」に広がり、0.4〜3 秒の間にもう一度押すと消す。押さなければ元に戻る)
import QtQuick
import OpenCruise

Item {
    id: host

    // ---- 所属先と、モデル(ListModel)の列 ----
    property Item area: null
    required property string wid
    required property string wtype
    required property int col
    required property int row
    required property int w
    required property int h
    required property var config

    readonly property var def: WidgetRegistry.find(wtype)
    // 定義の既定値に保存値を重ねた設定(ウィジェットへ渡す)
    readonly property var cfg: Object.assign({}, def ? def.defaultConfig : {}, config)

    property bool lifting: false
    property bool shown: false
    readonly property bool editing: area.editMode
    readonly property bool selected: { area.selection; return area.isSelected(wid) }
    // まとめて動かしているときの、一緒に動く側(動かしているもの以外)
    readonly property bool following: area.groupDragging && area.dragId !== wid && area.groupIds.indexOf(wid) >= 0
    readonly property var groupOffset: area.groupOffset
    onGroupOffsetChanged: if (following) { snapAnim.stop(); x = tx + groupOffset.x; y = ty + groupOffset.y }
    onFollowingChanged: if (!following) snapTo(true)
    readonly property var item: loader.item
    // 編集モードで、ボタンやつまみを出すか(追加の一覧を開いている間は、小さく縮めて見せているので出さない)
    readonly property bool handles: editing && !lifting && !area.dragging && !area.picking
    // 中身の濃さ
    readonly property real contentOpacity: !editing || selected || lifting || area.resizeId === wid ? 1
                                           : area.editLook === "frame" ? 0 : area.editLook === "half" ? 0.4 : 1

    // ---- 目標位置(グリッド → ピクセル) ----
    // 表示するマス。ドラッグ中に押しのけられている間は、仮の位置(area.tempPos)を使う
    readonly property var temp: area.tempPos[wid]
    readonly property int effCol: temp !== undefined ? temp.col : col
    readonly property int effRow: temp !== undefined ? temp.row : row
    readonly property real tx: area.cellW * effCol + area.pad
    readonly property real ty: area.cellH * effRow + area.pad
    width: area.cellW * w - 2 * area.pad
    height: area.cellH * h - 2 * area.pad
    Behavior on width { enabled: area.animReady; NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
    Behavior on height { enabled: area.animReady; NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }

    // 持ち上げ中・戻り中は他のウィジェットより手前に出す
    z: (lifting || following || snapAnim.running) ? 100 : 1

    // x / y は束縛せず、snapTo() で動かす(ドラッグ中は指に追従、離したらアニメーションでスナップ)
    function snapTo(animated) {
        if (animated && area.animReady) {
            // 行き先は、ここで入れる(to: host.tx と束縛すると、onTxChanged の中ではまだ古い値のことがあり、
            // 画面の幅が決まったときに、上段のウィジェットが画面の外に残ることがあった)
            snapX.to = tx
            snapY.to = ty
            snapAnim.restart()
        } else {
            snapAnim.stop()
            x = tx
            y = ty
        }
    }
    onTxChanged: if (!lifting && !following) snapTo(true)
    onTyChanged: if (!lifting && !following) snapTo(true)
    Component.onCompleted: { snapTo(false); shown = true }

    ParallelAnimation {
        id: snapAnim
        NumberAnimation { id: snapX; target: host; property: "x"; duration: 300; easing.type: Easing.OutBack; easing.overshoot: 0.8 }
        NumberAnimation { id: snapY; target: host; property: "y"; duration: 300; easing.type: Easing.OutBack; easing.overshoot: 0.8 }
    }

    // ---- 持ち上げ・移動・離す ----
    function beginLift() {
        if (lifting) return
        snapAnim.stop()
        lifting = true
        area.dragBegin(wid)
    }
    function dragMove(nx, ny) {
        const p = area.clampDrag(wid, nx, ny, width, height)
        x = p.x
        y = p.y
        area.dragUpdate(wid, x, y)
    }
    function endLift() {
        if (!lifting) return
        lifting = false
        area.dragEnd(wid)   // 確定した位置(col/row)がモデルに入る
        snapTo(true)        // 位置が変わらなかった場合も、元のマスへ滑らかに戻す
    }

    // ---- 消去(フェードアウトしてからモデルから外す) ----
    function playRemove() {
        shown = false
        removeTimer.start()
    }
    Timer { id: removeTimer; interval: 220; onTriggered: host.area.finishRemove(host.wid) }

    // ---- 見た目(持ち上げ・表示/消去で拡大縮小・透明度) ----
    Item {
        id: body
        anchors.fill: parent
        scale: host.lifting || host.following ? 1.04 : (host.shown ? 1.0 : 0.9)
        opacity: host.shown ? (host.lifting || host.following ? 0.94 : 1.0) : 0.0
        Behavior on scale { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 200 } }

        // 背景側の操作(ドラッグ・タップ・ダブルタップ)。ウィジェットの中身より奥に置き、中身の MouseArea を優先する
        MouseArea {
            id: ma
            anchors.fill: parent
            enabled: !host.editing || holding   // 編集モードでは editLayer が受ける(長押しで入ったときは、離すまでここで受ける)
            pressAndHoldInterval: 500
            preventStealing: host.lifting
            property bool holding: false         // 長押しで編集モードに入ってから、離すまで
            property bool moved: false
            property real lastX: 0
            property real lastY: 0
            property real pressX: 0
            property real pressY: 0
            property real gripX: 0               // つかんだ所(幅・高さに対する割合。編集モードに入ると大きさが変わるため)
            property real gripY: 0

            function grab(mx, my) { gripX = mx / width; gripY = my / height; host.beginLift() }
            function follow() {
                const p = ma.mapToItem(host.area, lastX, lastY)
                host.dragMove(p.x - gripX * host.width, p.y - gripY * host.height)
            }
            function drop() {
                const tapped = holding && !moved
                host.endLift()
                holding = false
                if (tapped && host.editing && !host.selected) host.area.tapSelect(host.wid)
            }

            onPressed: (mouse) => { lastX = pressX = mouse.x; lastY = pressY = mouse.y; holding = false; moved = false }
            onPressAndHold: {
                if (host.lifting) return
                holding = true
                host.area.editRequested()
                if (!host.editing) { holding = false; return }
                grab(lastX, lastY)
                pressX = -1
            }
            onPositionChanged: (mouse) => {
                if (holding && !moved) {
                    // 編集モードに入った時点で画面の並びが変わるので、そこからの動きだけを見る
                    if (pressX < 0) { pressX = mouse.x; pressY = mouse.y }
                    if (Math.hypot(mouse.x - pressX, mouse.y - pressY) < 10 * Theme.uiScale) return
                    moved = true
                }
                lastX = mouse.x; lastY = mouse.y
                if (!host.lifting && host.def && host.def.dragStart === "immediate"
                        && Math.hypot(mouse.x - pressX, mouse.y - pressY) > 14) grab(pressX, pressY)
                if (host.lifting) follow()
            }
            onReleased: drop()
            onCanceled: drop()
            onClicked: if (loader.item) loader.item.tapped()
            onDoubleClicked: {
                const action = loader.item ? loader.item.doubleTapAction : "settings"
                if (action === "settings") {
                    if (host.def && host.def.settings) host.area.settingsRequested(host.wid)
                } else if (action === "custom" && loader.item) {
                    loader.item.doubleTapped()
                }
            }
        }

        // ウィジェット本体は少しずつ作る(非同期)。たくさん並んでいても、作っている間に画面が止まらない
        Loader {
            id: loader
            anchors.fill: parent
            opacity: host.contentOpacity
            Behavior on opacity { NumberAnimation { duration: 180 } }
            asynchronous: true
            sourceComponent: host.def ? host.def.component : null
            // 作っている途中の数を WidgetRegistry に知らせる(起動画面に「ウィジェット n / m」と出す)
            property bool counted: false
            function count() {
                const loading = status === Loader.Loading
                if (loading && !counted) { counted = true; ++WidgetRegistry.widgetsLoading }
                else if (!loading && counted) {
                    counted = false
                    --WidgetRegistry.widgetsLoading
                    if (status === Loader.Ready) ++WidgetRegistry.widgetsLoaded
                }
            }
            onStatusChanged: count()
            Component.onCompleted: count()
            Component.onDestruction: if (counted) { counted = false; --WidgetRegistry.widgetsLoading }
        }
        Binding { target: loader.item; property: "config"; value: host.cfg; when: loader.item !== null }
        Binding { target: loader.item; property: "lifting"; value: host.lifting; when: loader.item !== null }
        Binding { target: loader.item; property: "gridW"; value: host.w; when: loader.item !== null }
        Binding { target: loader.item; property: "gridH"; value: host.h; when: loader.item !== null }
        Binding { target: loader.item; property: "widgetId"; value: host.wid; when: loader.item !== null }
        // 飾りの画像(重ね方「パネル」): 今のページのものだけ、画面上の位置とあわせて渡す
        Binding {
            target: loader.item; property: "decorStore"; when: loader.item !== null
            value: host.area.decorSource && host.area.decorSource.pageIndex === host.area.pageIndex ? host.area.decorSource : null
        }
        Binding {
            target: loader.item; property: "decorOrigin"; when: loader.item !== null && host.area.decorSource !== null
            value: Qt.point(host.area.decorOx + host.x, host.area.decorOy + host.y)
        }
        Binding { target: loader.item; property: "decorRootW"; value: host.area.decorSource ? host.area.decorSource.areaW : 1; when: loader.item !== null }
        Binding { target: loader.item; property: "decorRootH"; value: host.area.decorSource ? host.area.decorSource.areaH : 1; when: loader.item !== null }

        // 持ち上げ中の縁取り
        Rectangle {
            anchors.fill: parent
            radius: Theme.radius + 6
            color: "transparent"
            border.width: 2
            border.color: Theme.accent
            opacity: host.lifting && !host.editing ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 160 } }
        }

        // 足したばかりのとき: どこに入ったか分かるように、枠を光らせる
        Rectangle {
            anchors.fill: parent
            z: 5
            radius: Theme.radius + 6
            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.25)
            border.width: 5
            border.color: Theme.accent
            visible: host.area.flashId === host.wid
            SequentialAnimation on opacity {
                running: host.area.flashId === host.wid
                loops: Animation.Infinite
                NumberAnimation { from: 1; to: 0.15; duration: 360 }
                NumberAnimation { from: 0.15; to: 1; duration: 360 }
            }
        }

        // ---- 編集モードの表示と操作 ----
        Item {
            id: editLayer
            anchors.fill: parent
            opacity: host.editing ? 1 : 0
            visible: opacity > 0
            enabled: host.editing
            Behavior on opacity { NumberAnimation { duration: 180 } }

            readonly property real u: Theme.uiScale
            // 丸いボタンの大きさ(小さいウィジェットでも、名前・大きさの表示と重ならない範囲で、押しやすい大きさ)
            readonly property real btn: Math.max(32, 34 * u, Math.min(56 * u, Math.min(width * 0.32, height * 0.42)))
            readonly property real inset: Math.max(4, 6 * u)
            readonly property real labelH: Math.max(16, Math.min(24 * u, height * 0.22))
            // 低いウィジェット(1 マスの高さなど)では、名前・大きさを出さずにボタンだけにする(重ならないように)
            readonly property bool roomForLabels: height >= btn + labelH + 3 * inset
            // 削除の確認中(1 回目を押した後)
            property bool confirmDelete: false
            property real confirmAt: 0   // 1 回目を押した時刻。続けて素早く 2 回押しても消さない(0.4 秒あける)
            onVisibleChanged: confirmDelete = false
            Timer { id: confirmTimer; interval: 3000; onTriggered: editLayer.confirmDelete = false }

            // 中身を少し暗くして、編集中であることと選択の有無を示す
            Rectangle {
                anchors.fill: parent
                radius: Theme.radius + 6
                color: host.selected ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                                     : Qt.rgba(Theme.background.r, Theme.background.g, Theme.background.b,
                                               host.area.editLook === "normal" ? 0.2 : 0.1)
                border.width: host.selected ? 3 : 1.5
                border.color: host.selected ? Theme.accent : Theme.mix(Theme.panelBorder, Theme.textSecondary, 0.5)
                Behavior on color { ColorAnimation { duration: 120 } }
            }

            // タップで選択、ドラッグで移動(長押しは要らない)
            MouseArea {
                id: editMouse
                anchors.fill: parent
                preventStealing: host.lifting
                property real pressX: 0
                property real pressY: 0
                property real grabX: 0
                property real grabY: 0
                property bool moved: false
                onPressed: (mouse) => { pressX = mouse.x; pressY = mouse.y; moved = false; editLayer.confirmDelete = false }
                onPositionChanged: (mouse) => {
                    if (!host.lifting && Math.hypot(mouse.x - pressX, mouse.y - pressY) > 10 * editLayer.u) {
                        moved = true
                        grabX = pressX; grabY = pressY
                        host.beginLift()
                    }
                    if (host.lifting) {
                        const p = editMouse.mapToItem(host.area, mouse.x, mouse.y)
                        host.dragMove(p.x - grabX, p.y - grabY)
                    }
                }
                onReleased: host.endLift()
                onCanceled: host.endLift()
                onClicked: if (!moved) host.area.tapSelect(host.wid)
                onDoubleClicked: {
                    if (moved || !host.def || !host.def.settings) return
                    if (!host.selected) host.area.tapSelect(host.wid)
                    host.area.settingsRequested(host.wid)
                }
            }

            // 名前(左下)
            Rectangle {
                id: nameTag
                // 中身が見えているときは、名前は要らない
                visible: editLayer.roomForLabels && host.area.editLook === "frame"
                anchors { left: parent.left; bottom: parent.bottom; margins: editLayer.inset }
                height: editLayer.labelH
                width: Math.min(nameRow.implicitWidth + height * 0.7, parent.width - (resizeHandle.visible ? resizeHandle.width : 0) - 4 * editLayer.inset)
                radius: height / 2
                color: host.selected ? Theme.accent : Qt.rgba(Theme.panel.r, Theme.panel.g, Theme.panel.b, 0.92)
                border.color: host.selected ? Theme.accent : Theme.panelBorder
                clip: true
                Row {
                    id: nameRow
                    anchors { left: parent.left; leftMargin: parent.height * 0.35; verticalCenter: parent.verticalCenter }
                    spacing: 3
                    MaterialIcon {
                        visible: host.selected
                        anchors.verticalCenter: parent.verticalCenter
                        name: "check"
                        size: Math.round(nameTag.height * 0.75)
                        color: Theme.textOnAccent
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        font.family: Theme.fontFamily
                        font.pixelSize: Math.round(nameTag.height * 0.62)
                        font.bold: true
                        color: host.selected ? Theme.textOnAccent : Theme.textPrimary
                        text: String(host.cfg.titleText || "").trim() !== "" ? host.cfg.titleText : (host.def ? host.def.name : "")
                    }
                }
            }
            // 大きさ(右下)「3 x 2」
            Rectangle {
                id: sizeTag
                visible: host.area.resizeId === host.wid     // 大きさを変えている間だけ、真ん中に大きく出す
                anchors.centerIn: parent
                height: Math.min(54 * editLayer.u, parent.height * 0.6)
                width: sizeText.implicitWidth + height * 0.7
                radius: height / 2
                color: host.area.resizeId === host.wid ? Theme.accent : Qt.rgba(Theme.panel.r, Theme.panel.g, Theme.panel.b, 0.92)
                border.color: host.area.resizeId === host.wid ? Theme.accent : Theme.panelBorder
                Text {
                    id: sizeText
                    anchors.centerIn: parent
                    font.family: Theme.numberFontFamily
                    font.pixelSize: Math.round(sizeTag.height * 0.62)
                    font.bold: true
                    color: host.area.resizeId === host.wid ? Theme.textOnAccent : Theme.textPrimary
                    text: host.w + " x " + host.h
                }
            }

            // 削除(左上)。2 回押しで消す(1 回目は赤い「削除」に広がる)
            Rectangle {
                id: deleteBtn
                visible: host.handles && !host.area.resizing
                anchors { left: parent.left; top: parent.top; margins: editLayer.inset }
                height: editLayer.btn
                width: editLayer.confirmDelete ? Math.min(parent.width - 2 * editLayer.inset, deleteRow.implicitWidth + height * 0.8) : height
                radius: height / 2
                color: editLayer.confirmDelete ? Theme.error : Theme.mix(Theme.panel, Theme.error, deleteMouse.pressed ? 0.45 : 0.12)
                border.width: 2
                border.color: Theme.error
                scale: deleteMouse.pressed ? 0.92 : 1
                Behavior on width { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                clip: true
                Row {
                    id: deleteRow
                    anchors.centerIn: parent
                    spacing: 2
                    MaterialIcon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: editLayer.confirmDelete ? "delete" : "close"
                        size: Math.round(deleteBtn.height * 0.58)
                        color: editLayer.confirmDelete ? "#ffffff" : Theme.error
                    }
                    Text {
                        visible: editLayer.confirmDelete
                        anchors.verticalCenter: parent.verticalCenter
                        font.family: Theme.fontFamily
                        font.pixelSize: Math.round(deleteBtn.height * 0.42)
                        font.bold: true
                        color: "#ffffff"
                        text: "削除"
                    }
                }
                MouseArea {
                    id: deleteMouse
                    anchors.fill: parent
                    onClicked: {
                        if (editLayer.confirmDelete) {
                            if (Date.now() - editLayer.confirmAt < 400) return   // 2 度押しの勢いで消さない
                            confirmTimer.stop()
                            editLayer.confirmDelete = false
                            host.area.removeWidget(host.wid)
                        } else {
                            editLayer.confirmDelete = true
                            editLayer.confirmAt = Date.now()
                            confirmTimer.restart()
                        }
                    }
                }
            }

            // サイズ変更のつまみ(右下)。つかんで動かすと、マス単位で大きさが変わる
            Rectangle {
                id: resizeHandle
                // サイズを変えられない(最小 = 最大)ウィジェットには出さない
                visible: host.def && (host.def.maxSize.w > host.def.minSize.w || host.def.maxSize.h > host.def.minSize.h)
                         && host.handles
                         && (!host.area.resizing || host.area.resizeId === host.wid)
                anchors { right: parent.right; bottom: parent.bottom; margins: editLayer.inset }
                // 低いウィジェットでも、左上の削除ボタンと重ならない大きさ
                width: Math.max(30, Math.min(44 * editLayer.u, parent.height - editLayer.btn - 3 * editLayer.inset))
                height: width
                radius: width * 0.3
                readonly property bool grabbed: host.area.resizeId === host.wid
                color: grabbed ? Theme.accent : Theme.mix(Theme.panel, Theme.accent, handleMouse.pressed ? 0.45 : 0.12)
                border.width: 2
                border.color: Theme.accent
                scale: grabbed || handleMouse.pressed ? 1.08 : 1
                Behavior on scale { NumberAnimation { duration: 120 } }

                // 右下向きの斜めの線 3 本(つかめることを示す)
                Canvas {
                    id: grip
                    anchors.centerIn: parent
                    width: Math.round(parent.width * 0.5)
                    height: width
                    property color stroke: resizeHandle.grabbed ? Theme.textOnAccent : Theme.accent
                    onStrokeChanged: requestPaint()
                    onWidthChanged: requestPaint()
                    onPaint: {
                        const c = getContext("2d")
                        c.clearRect(0, 0, width, height)
                        c.strokeStyle = stroke
                        c.lineWidth = Math.max(2, width * 0.14)
                        c.lineCap = "round"
                        for (let k = 0; k < 3; ++k) {
                            const o = width * (0.28 + 0.31 * k)
                            c.beginPath()
                            c.moveTo(width - 1, o)
                            c.lineTo(o, height - 1)
                            c.stroke()
                        }
                    }
                }

                // つかみやすいように、見た目より少し外側まで受ける(削除ボタンには重ならない範囲)
                MouseArea {
                    id: handleMouse
                    anchors.fill: parent
                    anchors.margins: -Math.round(4 * editLayer.u)
                    preventStealing: true
                    property real offX: 0   // 押したとき、指から右下の角までのずれ(つかんだ位置で大きさが飛ばないように)
                    property real offY: 0
                    function pointer(mouse) { return handleMouse.mapToItem(host.area, mouse.x, mouse.y) }
                    onPressed: (mouse) => {
                        editLayer.confirmDelete = false
                        const p = pointer(mouse)
                        offX = (host.x + host.width) - p.x
                        offY = (host.y + host.height) - p.y
                        host.area.resizeBegin(host.wid)
                    }
                    onPositionChanged: (mouse) => {
                        if (!pressed) return
                        const p = pointer(mouse)
                        host.area.resizeUpdate(host.wid, p.x + offX, p.y + offY)
                    }
                    onReleased: host.area.resizeEnd(host.wid)
                    onCanceled: host.area.resizeEnd(host.wid)
                }
            }
        }
    }
}
