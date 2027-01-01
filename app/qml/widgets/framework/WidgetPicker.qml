// ウィジェットの追加パネル。画面の下から出て(加速計測の画面では上から)、置き場所を見ながら足せる。
//   置きたい所へドラッグすると、そこに入る(WidgetArea.dropUpdate / dropEnd が、入る所を見せる)。
//   押すだけでも、空いている所に入る(空いているマスを押して開いたときは、そのマス)。入った所は少しの間光る。
//   足しても閉じないので、続けて足せる。「閉じる」か「完了」で閉じる。置ける場所が無ければ、ほかのページを案内する。
// 一覧はジャンルのタブごと(WidgetRegistry の定義から自動生成)。横に送る。「車両」では、メーターとグラフを切り替えられ、
// 分類(基本・エンジン・燃料・吸気…。WidgetRegistry.vehicleSections)で絞り込める。今データが来ていない計測値のものは、最後に薄く並べる。
// 開いている間、置き場所がパネルに隠れないように縮めるのは、画面の側で行う(height から sheetHeight を引いた所に収める)。
import QtQuick
import OpenCruise

Item {
    id: root

    property var area: null          // WidgetArea
    property Item pages: null        // WidgetPages(空きが無いとき、ほかのページへ置く。Android Auto 画面では無し)
    property var cell: null          // 押した空きマス { col, row }。null なら最初の空き
    property bool open: false
    property var extraGenres: []     // この画面でだけ出すジャンル(加速計測。先頭に並べる)
    readonly property var genres: extraGenres.concat(WidgetRegistry.genres)
    property string genre: genres[0].id
    property bool atTop: false       // 画面の上から出す(置き場所が下にある画面)
    property real sheetHeight: Math.min(316 * unit, height * 0.5)
    readonly property real unit: Theme.uiScale
    // 「車載連携」の一覧: "gauge"(メーター) / "graph"(グラフ)
    property string vehicleMode: "gauge"
    readonly property bool showVehicleSwitch: genre === "vehicle"
    readonly property var entries: showVehicleSwitch && vehicleMode === "graph" ? WidgetRegistry.graphEntries()
                                                                              : WidgetRegistry.ofGenre(genre)
    // データが来ていないものも出すか(「車両」だけ。下のチップで切り替える)
    property bool showNoData: true
    // 分類での絞り込み(「車両」だけ。"" = すべて)
    property string sectionFilter: ""
    onGenreChanged: { sectionFilter = ""; noSpaceShown = false }
    readonly property var sectionList: WidgetRegistry.vehicleSections
    // 見出しごとのまとまり: [{ title, icon, noData, items }]。データが無いものは最後にまとめる
    // 宣言的な束縛にはしない: データの有無(entryHasData)は車両の値(回転数・ECU の revision など)を読むので、束縛にすると
    // 値が来るたびに(約 5〜10 回/秒)作り直され、タイルの Repeater も作り直されて、押している途中のタイルが消え、
    // タップが効かなかった。決まったとき(開いた・ジャンル・分類・メーター/グラフ・データなしの表示を変えた)と、
    // 開いている間の 2 秒ごとの見直しで、並びが変わったときだけ入れ替える(rebuildBlocks)。
    property var blocks: []
    property string blocksKey: ""
    function computeBlocks() {
        const list = entries.filter(e => sectionFilter === "" || WidgetRegistry.sectionOf(e) === sectionFilter)
        if (!showVehicleSwitch) return list.length > 0 ? [{ title: "", icon: "", noData: false, items: list }] : []
        const out = []
        for (const sec of WidgetRegistry.vehicleSections) {
            const items = list.filter(e => WidgetRegistry.sectionOf(e) === sec.id && WidgetRegistry.entryHasData(e))
            if (items.length > 0) out.push({ title: sec.title, icon: sec.icon, noData: false, items: items })
        }
        const none = list.filter(e => !WidgetRegistry.entryHasData(e))
        if (none.length > 0 && showNoData) out.push({ title: "データなし(今はデータが来ていない)", icon: "block", noData: true, items: none })
        return out
    }
    function rebuildBlocks() {
        const out = computeBlocks()
        // 並び(見出しと、各タイルの種類・計測値)が同じなら入れ替えない(タイルを作り直さない)
        const key = JSON.stringify(out.map(b => [b.title, b.items.map(e => e.type + "/" + (e.config && e.config.metric !== undefined ? e.config.metric : ""))]))
        if (key === blocksKey) return
        blocksKey = key
        blocks = out
    }
    onOpenChanged: {
        if (open) rebuildBlocks()
        else { noSpaceShown = false; cell = null; stopDrag() }
    }
    // 一覧に並べる形(見出しごとのまとまりを 1 列にする)
    readonly property var flat: { const l = []; for (const b of blocks) for (const e of b.items) l.push({ e: e, noData: b.noData }); return l }

    // 置き場所に、開いていること・次に入るマスを知らせる
    property Item boundArea: null
    function syncArea() {
        const a = open ? area : null
        if (boundArea && boundArea !== a) { boundArea.dropCancel(); boundArea.picking = false; boundArea.targetCell = null }
        boundArea = a
        if (!a) return
        a.clearSelection()
        a.picking = true
        a.targetCell = cell
    }
    onAreaChanged: { cell = null; noSpaceShown = false; if (open) syncArea() }
    onCellChanged: if (boundArea) boundArea.targetCell = cell
    Component.onDestruction: if (boundArea) { boundArea.picking = false; boundArea.targetCell = null }

    // ---- ドラッグ ----
    property var dragEntry: null
    property real dragX: 0
    property real dragY: 0
    property bool dragFits: false
    readonly property bool overSheet: atTop ? dragY < panel.y + panel.height : dragY > panel.y
    function dragTo(entry, x, y) {
        dragEntry = entry
        dragX = x; dragY = y
        if (!area) return
        if (overSheet) { area.dropCancel(); dragFits = false; return }
        const p = area.mapFromItem(root, x, y)
        dragFits = area.dropUpdate(entry.type, p.x, p.y)
    }
    function dropNow() {
        const entry = dragEntry
        if (!entry) return
        const inside = !overSheet
        dragEntry = null
        if (!area) return
        if (area.dropEnd(entry.type, entry.config)) { cell = null; noSpaceShown = false }
        else if (inside) {
            const p = area.mapFromItem(root, dragX, dragY)
            if (p.x >= 0 && p.y >= 0 && p.x <= area.width && p.y <= area.height) showNoSpace(entry)
        }
    }
    function stopDrag() { if (dragEntry && area) area.dropCancel(); dragEntry = null }
    onEntriesChanged: rebuildBlocks()
    onSectionFilterChanged: rebuildBlocks()
    onShowNoDataChanged: rebuildBlocks()
    Component.onCompleted: rebuildBlocks()
    // データの有無は値が来るたびに変わりうるので、開いている間だけ 2 秒ごとに見直す(並びが変わったときだけ入れ替わる)
    Timer { interval: 2000; repeat: true; running: root.open && root.showVehicleSwitch; onTriggered: root.rebuildBlocks() }

    function show(at) { cell = at || null; noSpaceShown = false; open = true; rebuildBlocks(); syncArea() }
    // 置ける場所が無くて追加できなかったとき、パネルに知らせる(画面上部の通知は、ほかの通知
    // (車両異常の警告など)に紛れて気づきにくく、「押しても何も起きない」ように見えていたため)
    property bool noSpaceShown: false
    // そのときに「新しいページに置く」「空きのあるページに置く」を選べるように、押したもの(pending)を覚えておく
    property var pending: null
    property int roomPage: -1        // 空きのあるほかのページ(-1 = 無し)
    readonly property bool canAddPage: pages !== null && pages.count < pages.maxPages
    function showNoSpace(entry) {
        pending = entry
        roomPage = pages ? pages.pageWithRoom(entry.type) : -1
        noSpaceShown = true
        noSpaceTimer.restart()
    }
    Timer { id: noSpaceTimer; interval: 15000; onTriggered: root.noSpaceShown = false }
    // 今のページの空きへ追加する
    function add(entry) {
        if (!area) { console.warn("[widgets] picker has no target page"); return }
        if (area.addWidget(entry.type, entry.config, cell)) { cell = null; noSpaceShown = false }
        else showNoSpace(entry)
    }
    // ほかのページ(newPage なら新しく作る)へ移って追加する
    function addElsewhere(newPage) {
        const entry = pending
        if (!entry || !pages) return
        if (newPage) { if (!pages.addPage()) return }
        else pages.setCurrent(roomPage)
        cell = null
        noSpaceShown = false
        const a = pages.areaAt(pages.current)
        if (a) a.addWidget(entry.type, entry.config, null)
    }
    function close() { open = false; syncArea() }

    // ---- 絞り込みのボタン ----
    component Chip: Rectangle {
        id: chip
        property string icon: ""
        property string text: ""
        property bool on: false
        signal clicked()
        width: chipRow.implicitWidth + 30 * root.unit
        height: 46 * root.unit
        radius: height / 2
        color: Theme.mix(Theme.panel, Theme.accent, chipMouse.pressed ? 0.35 : on ? 0.25 : 0)
        border.width: on ? 2 : 1
        border.color: on ? Theme.accent : Theme.panelBorder
        Row {
            id: chipRow
            anchors.centerIn: parent
            spacing: 6 * root.unit
            MaterialIcon { visible: chip.icon !== ""; anchors.verticalCenter: parent.verticalCenter; name: chip.icon; size: 24 * root.unit; color: Theme.accent }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                font.family: Theme.fontFamily; font.pixelSize: 18 * root.unit; font.bold: chip.on; color: Theme.textPrimary
                text: chip.text
            }
        }
        MouseArea { id: chipMouse; anchors.fill: parent; onClicked: chip.clicked() }
    }
    // ウィジェット 1 つの札
    component Card: Rectangle {
        id: card
        property var entry: null
        property bool noData: false
        property bool pressed: false
        radius: Theme.radius + 4
        opacity: noData ? 0.55 : 1
        color: Theme.mix(Theme.panel, Theme.accent, pressed ? 0.3 : 0.05)
        border.width: pressed ? 2 : 1
        border.color: pressed ? Theme.accent : Theme.panelBorder
        MaterialIcon {
            id: cardIcon
            anchors { left: parent.left; leftMargin: 12 * root.unit; verticalCenter: parent.verticalCenter }
            name: card.entry ? card.entry.icon : ""
            size: 36 * root.unit
            color: card.noData ? Theme.textSecondary : Theme.accent
        }
        Column {
            anchors { left: cardIcon.right; leftMargin: 10 * root.unit; right: parent.right; rightMargin: 8 * root.unit; verticalCenter: parent.verticalCenter }
            Text {
                width: parent.width; elide: Text.ElideRight
                fontSizeMode: Text.HorizontalFit; minimumPixelSize: 10
                font.family: Theme.fontFamily; font.bold: true; font.pixelSize: 19 * root.unit; color: Theme.textPrimary
                text: card.entry ? card.entry.name : ""
            }
            Text {
                width: parent.width; elide: Text.ElideRight
                font.family: Theme.fontFamily; font.pixelSize: 14 * root.unit
                color: card.entry && card.entry.mock && !card.noData ? Theme.warn : Theme.textSecondary
                text: !card.entry ? "" : card.noData ? "データなし" : (card.entry.mock ? "モック ・ " : "") + card.entry.description
            }
        }
    }

    visible: open || slide.running
    enabled: open

    Panel {   // テーマに合わせた面(クラシックはグラデーションとハイライト)
        id: panel
        x: 0
        width: parent.width
        height: root.sheetHeight
        property real hidden: root.open ? 0 : 1
        Behavior on hidden { NumberAnimation { id: slide; duration: 220; easing.type: Easing.OutCubic } }
        y: root.atTop ? -height * hidden : root.height - height * (1 - hidden)
        radius: Theme.radius + 8
        color: Theme.panel
        border.color: Theme.panelBorder
        MouseArea { anchors.fill: parent }

        // ---- ジャンルのタブと「閉じる」 ----
        Row {
            id: tabs
            anchors { left: parent.left; right: closeButton.left; top: parent.top; margins: 12 * root.unit }
            height: 56 * root.unit
            spacing: 8 * root.unit
            readonly property real cellW: (width - spacing * (root.genres.length - 1)) / root.genres.length
            Repeater {
                model: root.genres
                Rectangle {
                    required property var modelData
                    readonly property bool on: root.genre === modelData.id
                    width: tabs.cellW
                    height: tabs.height
                    radius: Theme.radius
                    color: Theme.mix(Theme.panel, Theme.accent, tabMouse.pressed ? 0.35 : (on ? 0.18 : 0))
                    border.width: on ? 2 : 1
                    border.color: on ? Theme.accent : Theme.panelBorder
                    Row {
                        id: tabRow
                        anchors.centerIn: parent
                        spacing: 6 * root.unit
                        MaterialIcon { id: tabIcon; anchors.verticalCenter: parent.verticalCenter; name: modelData.icon; size: 26 * root.unit; color: Theme.accent }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            // 長い名前(「Android Auto連携」など)は、ボタンの幅に収まる大きさまで小さくする
                            width: Math.min(implicitWidth, tabs.cellW - tabIcon.width - tabRow.spacing - 12 * root.unit)
                            fontSizeMode: Text.HorizontalFit; minimumPixelSize: 9
                            font.family: Theme.fontFamily; font.bold: true; font.pixelSize: 19 * root.unit; color: Theme.textPrimary
                            text: modelData.name
                        }
                    }
                    MouseArea { id: tabMouse; anchors.fill: parent; onClicked: root.genre = modelData.id }
                }
            }
        }
        RaceButton {
            id: closeButton
            anchors { right: parent.right; rightMargin: 12 * root.unit; verticalCenter: tabs.verticalCenter }
            height: 56 * root.unit
            filled: true
            text: "閉じる"
            onClicked: root.close()
        }

        // ---- 使い方(「車両」では、メーター / グラフの切り替えと、分類の絞り込み) ----
        Item {
            id: filters
            anchors { left: parent.left; right: parent.right; top: tabs.bottom; margins: 12 * root.unit; topMargin: 8 * root.unit }
            height: 46 * root.unit
            Text {
                visible: !root.showVehicleSwitch
                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter }
                elide: Text.ElideRight
                font.family: Theme.fontFamily; font.pixelSize: 19 * root.unit; color: Theme.textSecondary
                text: root.cell ? "押すと、選んだマスに入ります。置きたい所へドラッグしても入れられます"
                                : "置きたい所へドラッグしてください。押すだけでも、空いている所に入ります"
            }
            Flickable {
                visible: root.showVehicleSwitch
                anchors.fill: parent
                clip: true
                contentWidth: chips.width
                flickableDirection: Flickable.HorizontalFlick
                boundsBehavior: Flickable.StopAtBounds
                Row {
                    id: chips
                    spacing: 8 * root.unit
                    Chip { icon: "mdi:gauge"; text: "メーター"; on: root.vehicleMode === "gauge"; onClicked: root.vehicleMode = "gauge" }
                    Chip { icon: "show_chart"; text: "グラフ"; on: root.vehicleMode === "graph"; onClicked: root.vehicleMode = "graph" }
                    Rectangle { width: 2; height: 30 * root.unit; anchors.verticalCenter: parent.verticalCenter; color: Theme.panelBorder }
                    Chip { text: "すべて"; on: root.sectionFilter === ""; onClicked: root.sectionFilter = "" }
                    Repeater {
                        model: root.sectionList
                        Chip { required property var modelData; text: modelData.title; on: root.sectionFilter === modelData.id; onClicked: root.sectionFilter = modelData.id }
                    }
                    Rectangle { width: 2; height: 30 * root.unit; anchors.verticalCenter: parent.verticalCenter; color: Theme.panelBorder }
                    Chip { icon: root.showNoData ? "visibility" : "visibility_off"; text: root.showNoData ? "データなしも表示" : "データなしを隠す"; onClicked: root.showNoData = !root.showNoData }
                }
            }
        }

        // ---- 札(2 段。横に送る) ----
        GridView {
            id: cards
            anchors { left: parent.left; right: parent.right; top: filters.bottom; bottom: parent.bottom; margins: 12 * root.unit; topMargin: 8 * root.unit; bottomMargin: 14 * root.unit }
            clip: true
            flow: GridView.FlowTopToBottom
            flickableDirection: Flickable.HorizontalFlick
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentWidth > width
            readonly property int rows: Math.max(1, Math.min(3, Math.floor(height / (68 * root.unit))))
            cellHeight: Math.floor(height / rows)
            cellWidth: 238 * root.unit
            cacheBuffer: 800
            model: root.flat.length
            WheelHandler {   // マウスのホイールでも横に送る
                onWheel: (e) => cards.contentX = Math.max(0, Math.min(Math.max(0, cards.contentWidth - cards.width), cards.contentX - (e.angleDelta.y || e.angleDelta.x)))
            }
            delegate: Item {
                id: cardCell
                required property int index
                readonly property var info: root.flat[index] || ({ e: null, noData: false })
                width: cards.cellWidth; height: cards.cellHeight
                Card {
                    anchors { fill: parent; rightMargin: 8 * root.unit; bottomMargin: 8 * root.unit }
                    entry: cardCell.info.e
                    noData: cardCell.info.noData
                    pressed: cardMouse.pressed
                }
                // 横に動かすと一覧を送り、縦(置き場所の方)に動かすか長押しすると、つかんで運べる
                MouseArea {
                    id: cardMouse
                    anchors { fill: parent; rightMargin: 8 * root.unit; bottomMargin: 8 * root.unit }
                    property real px: 0
                    property real py: 0
                    property bool carrying: false
                    property var held: null
                    preventStealing: carrying
                    pressAndHoldInterval: 350
                    function carry(mx, my) {
                        const p = mapToItem(root, mx, my)
                        root.dragTo(held, p.x, p.y)
                    }
                    onPressed: (m) => { px = m.x; py = m.y; carrying = false; held = cardCell.info.e }
                    onPressAndHold: (m) => { if (held) { carrying = true; carry(m.x, m.y) } }
                    onPositionChanged: (m) => {
                        const dx = Math.abs(m.x - px), dy = Math.abs(m.y - py)
                        // 横に送る必要が無いときは、どの向きでもつかめる
                        if (!carrying && held && Math.hypot(dx, dy) > 12 * root.unit
                                && (cards.contentWidth <= cards.width || dy > dx * 0.7)) carrying = true
                        if (carrying) carry(m.x, m.y)
                    }
                    onReleased: if (carrying) { root.dropNow(); carrying = false; held = null }
                    onCanceled: { root.stopDrag(); carrying = false; held = null }
                    onClicked: if (held) root.add(held)
                }
            }
            Text {
                visible: root.flat.length === 0
                anchors.centerIn: parent
                font.family: Theme.fontFamily; font.pixelSize: 20 * root.unit; color: Theme.textSecondary
                text: "この分類のウィジェットはありません"
            }
        }
        // 続きがあることを示す棒
        Rectangle {
            visible: cards.contentWidth > cards.width + 1
            anchors { bottom: parent.bottom; bottomMargin: 7 * root.unit }
            height: 5 * root.unit
            radius: height / 2
            width: Math.max(40 * root.unit, cards.width * cards.width / Math.max(1, cards.contentWidth))
            x: cards.x + (cards.width - width) * cards.contentX / Math.max(1, cards.contentWidth - cards.width)
            color: Theme.mix(Theme.accent, Theme.panel, 0.4)
        }

        // ---- 追加できなかったときの知らせ(札の上に重ねる) ----
        Rectangle {
            anchors { fill: cards; bottomMargin: 2 * root.unit }
            radius: Theme.radius + 2
            color: Theme.mix(Theme.panel, Theme.warn, 0.22)
            border.width: 2
            border.color: Theme.warn
            visible: root.noSpaceShown
            MouseArea { anchors.fill: parent; onClicked: root.noSpaceShown = false }
            Column {
                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 16 * root.unit }
                spacing: 8 * root.unit
                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    font.family: Theme.fontFamily; font.pixelSize: 19 * root.unit; color: Theme.textPrimary
                    text: "このページには" + (root.pending ? "「" + root.pending.name + "」を" : "") + "置ける場所がありません。"
                          + (root.canAddPage || root.roomPage >= 0 ? "ほかのページに置きますか?" : "ウィジェットを消すか、小さくしてから追加してください")
                }
                Row {
                    spacing: 10 * root.unit
                    ActionButton {
                        visible: root.roomPage >= 0
                        height: 52 * root.unit
                        text: root.roomPage >= 0 && root.pages ? "「" + (root.pages.names[root.roomPage] || "") + "」に置く" : ""
                        onClicked: root.addElsewhere(false)
                    }
                    ActionButton { visible: root.canAddPage; height: 52 * root.unit; text: "新しいページに置く"; onClicked: root.addElsewhere(true) }
                    ActionButton { height: 52 * root.unit; text: "やめる"; onClicked: root.noSpaceShown = false }
                }
            }
        }
    }

    // ---- 運んでいる札(指の少し上に出す) ----
    Card {
        visible: root.dragEntry !== null
        entry: root.dragEntry
        width: 220 * root.unit
        height: 62 * root.unit
        x: root.dragX - width / 2
        y: root.dragY - height - 14 * root.unit
        pressed: true
        opacity: root.dragFits ? 0.95 : 0.7
    }
}
