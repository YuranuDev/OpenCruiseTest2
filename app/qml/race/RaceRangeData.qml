// 加速計測で大きく見せている条件(race.focusId)の、今の値・速さの線・通過タイム。画面とウィジェットが共通で使う。
// 計っている間だけ 10 回/秒で読み直し、計っていない間は、変わったときだけ読み直す。
import QtQuick
import OpenCruise

Item {
    id: root
    visible: false
    property bool active: true            // 見えている間だけ読む
    property bool wantTrace: false
    property bool wantSplits: false

    readonly property string rid: race.focusId
    readonly property var range: { for (const r of race.ranges) if (r.id === rid) return r; return null }
    property var live: ({ running: false, elapsed: -1, progress: 0, level: 0, hasDelta: false, delta: 0 })
    property var now: []                  // [t, km/h, t, km/h, …]
    property var best: []
    property var splits: []
    signal updated()

    property bool dirty: true
    function refresh() {
        const l = race.rangeLiveData(rid)
        if (l.running === undefined) { live = { running: false, elapsed: -1, progress: 0, level: 0, hasDelta: false, delta: 0 }; now = []; best = []; splits = []; updated(); return }
        const again = dirty || l.running || live.running
        live = l
        if (!again) return
        dirty = false
        if (wantTrace) { now = race.rangeTrace(rid, false); best = race.rangeTrace(rid, true) }
        if (wantSplits) splits = race.rangeSplits(rid)
        updated()
    }
    onRidChanged: { dirty = true; if (active) refresh() }
    onActiveChanged: if (active) { dirty = true; refresh() }
    Component.onCompleted: refresh()
    Connections {
        target: race
        enabled: root.active
        function onRangeLive() { root.refresh() }
        function onRangesChanged() { root.dirty = true }
    }
}
