// 編集モードで選んだウィジェットの操作(設定・複製・別のページへ・削除)。
//   1 つ選んだとき: そのウィジェットのすぐ下(入らなければ上、右、左の順)に出す
//   「複数選択」のとき: 置き場所(region)の下の真ん中に出し、選んだものをまとめて操作する
// 「別のページへ」を押すと、移す先のページのボタンに替わる。region は、このメニューを出してよい範囲(ウィジェットの置き場所)。
import QtQuick
import OpenCruise

Item {
    id: root
    property Item area: null              // 今のページの WidgetArea
    property Item pages: null             // WidgetPages(1 ページだけの画面では無し)
    property Item region: null
    property bool active: false           // 編集中で、ほかのパネルを開いていない
    property bool multiSelect: false
    signal settingsRequested(var entries)
    signal multiSelectRequested(bool on)

    readonly property real u: Theme.uiScale
    readonly property var entries: pages ? pages.selectedEntries() : area ? area.selection.map(w => ({ area: area, wid: w })) : []
    readonly property int count: entries.length
    readonly property bool docked: multiSelect || count > 1 || (count === 1 && entries[0].area !== area)
    readonly property bool shown: active && area !== null && !area.dragging && !area.resizing && (count > 0 || multiSelect)
    property bool picking: false          // 移す先のページを選んでいる
    readonly property string key: shown ? (docked ? "multi" : entries[0].wid) : ""
    property real shownAt: 0
    onKeyChanged: { picking = false; shownAt = Date.now() }

    visible: shown

    // ---- 並べるボタン ----
    readonly property var items: {
        if (picking && pages) {
            const list = [{ id: "back", icon: "arrow_back", text: "やめる" }]
            for (let i = 0; i < pages.count; ++i)
                if (i !== pages.current || docked) list.push({ id: "page", page: i, icon: "web_stories", text: pages.names[i] || "" })
            if (pages.count < pages.maxPages) list.push({ id: "newPage", icon: "add", text: "新しいページ" })
            return list
        }
        const list = []
        if (count > 0) {
            const def = docked ? null : WidgetRegistry.find(area.typeOf(entries[0].wid))
            if (docked || (def && def.settings)) list.push({ id: "settings", icon: "settings", text: count > 1 ? "まとめて設定" : "設定" })
            list.push({ id: "copy", icon: "content_copy", text: "複製" })
            if (pages) list.push({ id: "move", icon: "drive_file_move", text: "別のページへ" })
            list.push({ id: "delete", icon: "delete", text: "削除", danger: true })
        }
        if (multiSelect) {
            list.push({ id: "all", icon: "select_all", text: "すべて選ぶ" })
            list.push({ id: "end", icon: "close", text: "選択を終える" })
        }
        return list
    }
    function reportLeft(left, what) {
        if (left > 0) notifications.show("空きがありません", left + " 個は、置ける場所が無いため" + what + "できませんでした", 2, "widgets")
    }
    function clear() { if (pages) pages.clearAllSelection(); else area.clearSelection() }
    function run(t) {
        if (Date.now() - shownAt < 250) return      // ダブルタップの 2 回目で、出たばかりのボタンを押さないように
        switch (t.id) {
        case "settings": settingsRequested(entries); break
        case "copy": {
            const areas = []
            for (const e of entries) if (areas.indexOf(e.area) < 0) areas.push(e.area)
            let left = 0
            for (const a of areas) left += a.duplicateSelected()
            reportLeft(left, "複製")
            break
        }
        case "move": picking = true; break
        case "back": picking = false; break
        case "page": picking = false; reportLeft(pages.moveSelectedTo(t.page), "移動"); break
        case "newPage": {
            picking = false
            const had = count                        // addPage() でページが変わっても選択は残る
            if (had > 0 && pages.addPage()) reportLeft(pages.moveSelectedTo(pages.count - 1), "移動")
            break
        }
        case "delete": if (pages) pages.removeAllSelected(); else area.removeSelected(); break   // 「元に戻す」で戻せる
        case "all": area.selectAll(); break
        case "end": clear(); multiSelectRequested(false); break
        }
    }

    // ---- 出す場所 ----
    readonly property Item host: shown && !docked ? area.hostOf(entries[0].wid) : null
    readonly property rect box: {                    // 置き場所(この部品の中の位置)
        if (!region) return Qt.rect(0, 0, width, height)
        region.x; region.y; region.width; region.height; width; height
        const p = region.mapToItem(root, 0, 0)
        return Qt.rect(p.x, p.y, region.width, region.height)
    }
    readonly property rect at: {                     // 選んだウィジェット
        if (!host) return Qt.rect(0, 0, 0, 0)
        box; host.x; host.y; if (pages) pages.slideX
        const p = host.mapToItem(root, 0, 0)
        return Qt.rect(p.x, p.y, host.width, host.height)
    }
    readonly property real gap: 8 * u
    readonly property real pad: 8 * u
    readonly property real cellW: 104 * u
    readonly property real cellH: 76 * u
    readonly property real spacing: 6 * u
    readonly property int perRow: Math.max(1, Math.min(items.length, Math.floor((box.width - 2 * pad + spacing) / (cellW + spacing)), docked ? 9 : 5))
    readonly property real wideW: perRow * (cellW + spacing) - spacing + 2 * pad
    readonly property real wideH: Math.ceil(items.length / perRow) * (cellH + spacing) - spacing + 2 * pad
    // 縦に並べるとき(右・左)は、入りきる数で折り返す
    readonly property int sideRows: Math.max(1, Math.min(items.length, Math.floor((box.height - 2 * pad + spacing) / (cellH + spacing))))
    readonly property real sideW: Math.ceil(items.length / sideRows) * (cellW + spacing) - spacing + 2 * pad
    readonly property string side: docked ? "dock"
        : at.y + at.height + gap + wideH <= box.y + box.height ? "below"
        : at.y - gap - wideH >= box.y ? "above"
        : at.x + at.width + gap + sideW <= box.x + box.width ? "right"
        : at.x - gap - sideW >= box.x ? "left" : "inside"
    readonly property bool column: side === "right" || side === "left"

    Panel {
        id: panel
        width: root.column ? root.sideW : root.wideW
        height: (root.column ? root.sideRows * (root.cellH + root.spacing) - root.spacing + 2 * root.pad : root.wideH) + (title.visible ? title.height : 0)
        function clampX(v) { return Math.max(root.box.x, Math.min(root.box.x + root.box.width - width, v)) }
        function clampY(v) { return Math.max(root.box.y, Math.min(root.box.y + root.box.height - height, v)) }
        x: root.side === "dock" ? root.box.x + (root.box.width - width) / 2
         : root.side === "right" ? root.at.x + root.at.width + root.gap
         : root.side === "left" ? root.at.x - root.gap - width
         : clampX(root.at.x + (root.at.width - width) / 2)
        y: root.side === "dock" ? root.box.y + root.box.height - height - root.gap
         : root.side === "below" ? root.at.y + root.at.height + root.gap
         : root.side === "above" ? root.at.y - root.gap - height
         : root.side === "inside" ? root.at.y + root.at.height - height - 56 * root.u
         : clampY(root.at.y + (root.at.height - height) / 2)
        radius: Theme.radius + 8
        color: Theme.panel
        border.width: 2
        border.color: Theme.accent
        MouseArea { anchors.fill: parent }

        Text {
            id: title
            visible: root.docked
            width: parent.width
            height: 34 * root.u
            y: 4 * root.u
            horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
            fontSizeMode: Text.HorizontalFit; minimumPixelSize: 9
            font.family: Theme.fontFamily; font.bold: true; font.pixelSize: 18 * root.u
            color: Theme.textPrimary
            text: root.count === 0 ? "まとめて変えるものを押す" : root.count + " 個選択中"
        }
        Repeater {
            model: root.items.length      // 数だけを渡す(中身が変わっても、押しているボタンを作り直さない)
            Rectangle {
                id: cell
                required property int index
                readonly property var info: root.items[index] || ({ id: "", icon: "", text: "" })
                readonly property color tone: info.danger === true ? Theme.error : Theme.accent
                readonly property int col: root.column ? Math.floor(index / root.sideRows) : index % root.perRow
                readonly property int row: root.column ? index % root.sideRows : Math.floor(index / root.perRow)
                x: root.pad + col * (width + root.spacing)
                y: root.pad + (title.visible ? title.height : 0) + row * (height + root.spacing)
                width: root.cellW; height: root.cellH
                radius: Theme.radius + 2
                color: Theme.mix(Theme.panel, tone, mouse.pressed ? 0.4 : 0.1)
                border.width: 1
                border.color: info.danger === true ? tone : Theme.panelBorder
                Column {
                    anchors.centerIn: parent
                    width: parent.width - 8 * root.u
                    spacing: 2 * root.u
                    MaterialIcon { anchors.horizontalCenter: parent.horizontalCenter; name: cell.info.icon; size: 32 * root.u; color: cell.tone }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        fontSizeMode: Text.HorizontalFit; minimumPixelSize: 8
                        elide: Text.ElideRight
                        font.family: Theme.fontFamily; font.bold: true; font.pixelSize: 17 * root.u
                        color: Theme.textPrimary
                        text: cell.info.text
                    }
                }
                MouseArea { id: mouse; anchors.fill: parent; onClicked: root.run(cell.info) }
            }
        }
    }
}
