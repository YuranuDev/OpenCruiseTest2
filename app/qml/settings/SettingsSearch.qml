// 設定を言葉で探す。見つけた項目を、設定ページの部品そのもの(スイッチやスライダー)で並べるので、ページを開かずにその場で変えられる。
//   仕組み: 探す間だけ、すべてのページを 1 つずつ裏で作り(画面を止めないように非同期で)、中の SettingsRow / SettingsInfoRow を集める。
//           当たった行は、ページから結果の一覧へ移して表示する(別の言葉にしたら戻す)。離れるとページごと消す。
//   なので、ページに行を足すだけで検索にも出る。言葉は SettingsReadings.toKey でローマ字にそろえて比べる。
import QtQuick
import OpenCruise
import "SettingsReadings.js" as Readings

Item {
    id: root
    property bool active: false
    property string query: ""
    property var categories: []
    property var groupTitle: (id) => ""
    signal pageRequested(string key)
    signal suggested(string text)
    signal scrolled()                // 結果を送り始めた(画面キーボードをしまう合図)
    readonly property real u: Theme.uiScale
    visible: active

    property var entries: []         // { row, home, key(ページ), group, page, section, keys }。row が null のものは、ページそのもの(開くだけ)
    property var results: []
    property bool ready: false       // すべてのページを調べ終えた
    readonly property int maxResults: 14

    onActiveChanged: if (active) start()
    onQueryChanged: if (active) find()

    // ---- ページを作って、行を集める ----
    property int nextPage: 0
    property var pages: []
    property var incubator: null
    function start() {
        if (nextPage > 0) return
        buildNext()
    }
    function buildNext() {
        if (!active) return
        if (nextPage >= categories.length) { ready = true; find(); return }
        const cat = categories[nextPage++]
        const inc = cat.page.incubateObject(pool, { width: pool.width, height: pool.height }, Qt.Asynchronous)
        const done = (status) => {
            if (status === Component.Ready) {
                if (!root.active) { inc.object.destroy(); return }
                pages.push(inc.object)
                collect(inc.object, cat)
                find()
            }
            if (status !== Component.Loading) Qt.callLater(root.buildNext)
        }
        incubator = inc
        if (inc.status !== Component.Loading) done(inc.status)
        else inc.onStatusChanged = done
    }
    function collect(page, cat) {
        const list = entries.slice()
        const words = cat.words.split(" ").map(w => Readings.normalize(w)).join(" ")
        list.push({ row: null, home: null, key: cat.key, group: cat.group, page: cat.title, icon: cat.icon, section: "", keys: ["", "", Readings.toKey(cat.title), "", words] })
        const walk = (item, section) => {
            if (!item.visible) return               // この機種・今の設定では出ない行
            const s = item.title !== undefined && item.pad !== undefined ? item.title : section
            const isRow = item.label !== undefined && item.label !== "" && (item.controlMaxWidth !== undefined || item.valueColor !== undefined)
            if (isRow) {
                list.push({ row: item, home: item.parent, key: cat.key, group: cat.group, page: cat.title, section: s,
                            keys: [Readings.toKey(item.label), Readings.toKey(s), Readings.toKey(cat.title),
                                   Readings.toKey(item.description || ""), words] })
                return
            }
            for (let i = 0; i < item.children.length; ++i) walk(item.children[i], s)
        }
        walk(page.contentItem, "")
        entries = list
    }
    function score(e, k) {
        if (!e.row) return e.keys[2].indexOf(k) >= 0 || (k.length >= 2 && e.keys[4].split(" ").some(w => w.startsWith(k))) ? 65 : 0
        const at = e.keys[0].indexOf(k)
        if (at === 0) return 100
        if (at > 0) return 80
        if (e.keys[1].indexOf(k) >= 0) return e.keys[1].indexOf(k) === 0 ? 60 : 50
        if (e.keys[2].indexOf(k) >= 0) return 40
        if (k.length >= 2 && e.keys[4].split(" ").some(w => w.startsWith(k))) return 35
        if (k.length >= 4 && e.keys[3].indexOf(k) >= 0) return 10
        return 0
    }
    function find() {
        // 空白で区切った言葉は、すべてに当たるものだけにする
        const ks = query.split(/[\s\u3000]+/).map(w => Readings.toKey(w)).filter(w => w !== "")
        if (ks.length === 0) { results = []; return }
        const hit = []
        for (let i = 0; i < entries.length; ++i) {
            const points = ks.map(k => score(entries[i], k))
            if (points.every(p => p > 0)) hit.push({ e: entries[i], p: points.reduce((a, b) => a + b, 0), i: i })
        }
        hit.sort((a, b) => b.p - a.p || a.i - b.i)
        const next = hit.slice(0, maxResults).map(h => h.e)
        if (next.length === results.length && next.every((e, i) => e === results[i])) return
        for (const e of results) if (e.row && next.indexOf(e) < 0) e.row.parent = e.home   // 外れた行は、元のページへ戻す
        results = next
    }
    // 検索を終える: 作ったページを消す
    function leave() {
        for (const e of results) if (e.row) e.row.parent = e.home
        results = []
        entries = []
        for (const p of pages) p.destroy()
        pages = []
        nextPage = 0
        ready = false
    }
    Component.onDestruction: leave()

    // 裏のページの置き場所。見えていることにしないと、ページの部品が「隠れている」扱いになるので、透明にして置く
    Item {
        id: pool
        width: root.width
        height: root.height
        opacity: 0
        enabled: false
        visible: root.active
    }

    // ---- 何も入れていないとき: よく探す言葉 ----
    Column {
        visible: root.query.trim() === ""
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10 * root.u }
        spacing: 16 * root.u
        Text {
            width: parent.width; wrapMode: Text.WordWrap
            font.family: Theme.fontFamily; font.pixelSize: 20 * root.u; color: Theme.textSecondary
            text: "名前の一部を入れてください。ローマ字でも探せます(akarusa → 明るさ)。見つけた設定は、ここでそのまま変えられます"
        }
        Flow {
            width: parent.width
            spacing: 10 * root.u
            Repeater {
                model: ["明るさ", "音量", "警告音", "Wi-Fi", "録画", "バーの位置", "フォント", "バックカメラ"]
                RaceButton { required property string modelData; icon: "search"; text: modelData; onClicked: root.suggested(modelData) }
            }
        }
    }
    Text {
        visible: root.query.trim() !== "" && root.results.length === 0
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10 * root.u }
        wrapMode: Text.WordWrap
        font.family: Theme.fontFamily; font.pixelSize: 22 * root.u; color: Theme.textSecondary
        text: root.ready ? "「" + root.query.trim() + "」に当たる設定はありません" : "探しています…"
    }

    // ---- 結果 ----
    Flickable {
        id: list
        anchors.fill: parent
        clip: true
        visible: root.results.length > 0
        contentHeight: column.height + root.height * 0.45       // 画面キーボードに隠れる分も送れるようにする
        boundsBehavior: Flickable.StopAtBounds
        onMovementStarted: root.scrolled()
        Column {
            id: column
            width: list.width
            spacing: 10 * root.u
            Repeater {
                model: root.results.length
                Panel {
                    id: card
                    required property int index
                    readonly property var entry: root.results[index] || null
                    width: column.width
                    height: place.height + slot.height + 20 * root.u
                    radius: Theme.radius + 4
                    // ページでの位置が残っているので、枠の左上にそろえ直す
                    function take() { if (entry && entry.row) { entry.row.parent = slot; entry.row.x = 0; entry.row.y = 0 } }
                    onEntryChanged: take()
                    Component.onCompleted: take()
                    // どこの設定か。押すと、そのページを開く
                    Item {
                        id: place
                        x: 20 * root.u; y: 8 * root.u
                        width: parent.width - 2 * x; height: 30 * root.u
                        Text {
                            anchors { left: parent.left; right: arrow.left; verticalCenter: parent.verticalCenter }
                            elide: Text.ElideRight
                            font.family: Theme.fontFamily; font.pixelSize: 16 * root.u
                            color: placeMouse.pressed ? Theme.accent : Theme.textSecondary
                            text: !card.entry ? "" : [root.groupTitle(card.entry.group), card.entry.page].concat(card.entry.section !== "" && card.entry.section !== card.entry.page ? [card.entry.section] : []).join(" › ")
                        }
                        MaterialIcon { id: arrow; anchors { right: parent.right; verticalCenter: parent.verticalCenter } name: "chevron_right"; size: 26 * root.u; color: Theme.textSecondary }
                        MouseArea { id: placeMouse; anchors { fill: parent; margins: -6 * root.u } onClicked: root.pageRequested(card.entry.key) }
                    }
                    Item {
                        id: slot
                        x: 20 * root.u
                        anchors.top: place.bottom
                        width: parent.width - 2 * x
                        height: card.entry && card.entry.row ? childrenRect.height : 64 * root.u
                    }
                    // ページそのもの
                    Row {
                        visible: card.entry !== null && card.entry.row === null
                        anchors { left: slot.left; verticalCenter: slot.verticalCenter }
                        spacing: 12 * root.u
                        MaterialIcon { anchors.verticalCenter: parent.verticalCenter; name: card.entry && card.entry.icon ? card.entry.icon : ""; size: 32 * root.u; color: Theme.accent }
                        Text { anchors.verticalCenter: parent.verticalCenter; font.family: Theme.fontFamily; font.pixelSize: 24 * root.u; font.bold: true; color: Theme.textPrimary; text: card.entry ? card.entry.page + "のページを開く" : "" }
                    }
                    MouseArea { anchors.fill: slot; visible: card.entry !== null && card.entry.row === null; onClicked: root.pageRequested(card.entry.key) }
                }
            }
        }
    }
    DrivingCover { anchors.fill: parent }
}
