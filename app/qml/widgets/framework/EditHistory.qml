// 編集モードの「元に戻す・やり直す」の履歴。変更の前後の状態を丸ごと(配置の JSON)持つ。
//  - capture: 今の状態を返す関数 / restore: 渡した状態に戻す関数(WidgetPages・Android Auto 画面がそれぞれ渡す)
//  - 編集モードに入ったら begin()、出たら end()。変更を保存するたびに note(tag) を呼ぶ
//  - 1 回の操作で何度も保存しても 1 つにまとめる(同じ処理の中の保存と、同じ tag が短い間に続いたもの。
//    スライダーを動かしている間・まとめて消したときなど)
import QtQuick

QtObject {
    id: root
    property var capture: null
    property var restore: null
    readonly property int maxSteps: 60

    property bool active: false
    property bool restoring: false
    property var undoStack: []
    property var redoStack: []
    readonly property bool canUndo: active && undoStack.length > 0
    readonly property bool canRedo: active && redoStack.length > 0

    property string last: ""        // 最後に知っている状態
    property string lastTag: ""
    property real lastAt: 0
    property bool sameTurn: false

    function begin() {
        undoStack = []
        redoStack = []
        last = JSON.stringify(capture())
        lastTag = ""
        sameTurn = false
        active = true
    }
    function end() { active = false; undoStack = []; redoStack = []; last = "" }

    function endTurn() { sameTurn = false }
    function note(tag) {
        if (!active || restoring) return
        const now = JSON.stringify(capture())
        if (now === last) return
        const t = tag || ""
        const merge = sameTurn || (t !== "" && t === lastTag && Date.now() - lastAt < 1500)
        if (!merge) undoStack = undoStack.concat([last]).slice(-maxSteps)
        redoStack = []
        last = now
        lastTag = t
        lastAt = Date.now()
        if (!sameTurn) { sameTurn = true; Qt.callLater(endTurn) }
    }
    function step(from) {
        const target = from[from.length - 1]
        restoring = true
        restore(JSON.parse(target))
        restoring = false
        last = JSON.stringify(capture())
        lastTag = ""
    }
    function undo() {
        if (!canUndo) return
        const now = last
        step(undoStack)
        undoStack = undoStack.slice(0, -1)
        redoStack = redoStack.concat([now])
    }
    function redo() {
        if (!canRedo) return
        const now = last
        step(redoStack)
        redoStack = redoStack.slice(0, -1)
        undoStack = undoStack.concat([now])
    }
}
