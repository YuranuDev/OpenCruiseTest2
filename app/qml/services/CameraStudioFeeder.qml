// カメラ画面の「車の値」の文字を作り、録画の合成(C++ の cameraStudio)へ渡す(シングルトン)。
// カメラ画面を閉じていても録画は続くので、画面ではなくここで作る(Main.qml が起動時に作っておく)。
// 画面のプレビューも、同じ文字(text(item))を使う。
pragma Singleton
import QtQuick
import OpenCruise

QtObject {
    id: root

    // 選べる車の値(メーターと同じ項目。VehicleSignals の項目と、ECU の項目)
    readonly property var metrics: {
        const list = [{ id: "gear", title: "ギア", unit: "", dec: 0 }]
        const specs = WidgetRegistry.gaugeSpecs
        for (const k of Object.keys(specs)) {
            const u = specs[k].units && specs[k].units.length > 0 ? specs[k].units[0] : { label: "", dec: 0 }
            list.push({ id: k, title: specs[k].title, unit: u.label, dec: u.dec, scale: u.scale || 1, offset: u.offset || 0 })
        }
        return list
    }
    function metricInfo(id) {
        for (const m of metrics) if (m.id === id) return m
        return null
    }
    function metricValue(id) {
        if (VehicleSignals.nodeMetrics[id]) return VehicleSignals.value(id)
        const spec = WidgetRegistry.gaugeSpecs[id]
        if (spec && spec.ecu) { ecu.revision; return ecu.has(spec.ecu) ? ecu.value(spec.ecu) : NaN }
        return NaN
    }
    // 1 つの物(シーンの vehicle)の文字。item.text が項目の id、item.showLabel(既定 true)で項目名を付ける
    function text(item) {
        const info = metricInfo(item.text || "speed")
        if (!info) return ""
        const v = metricValue(info.id)
        let shown
        if (info.id === "gear") shown = isNaN(v) ? "--" : (Math.round(v) >= 1 ? String(Math.round(v)) : "N")
        else shown = isNaN(v) ? "--" : (v * (info.scale || 1) + (info.offset || 0)).toFixed(info.dec)
        const unit = info.unit !== "" ? " " + info.unit : ""
        return (item.showLabel === false ? "" : info.title + " ") + shown + unit
    }

    // シーンの車の値(cameraStudio.sceneJson から)
    readonly property var vehicleItems: {
        try {
            const list = JSON.parse(cameraStudio.sceneJson || "[]")
            return Array.isArray(list) ? list.filter(i => i.kind === "vehicle") : []
        } catch (e) { return [] }
    }
    // 画面を開いている間と録画中だけ動かす
    readonly property bool running: (cameraStudio.recording || cameraStudio.previewActive) && vehicleItems.length > 0
    // 文字の更新(4 回/秒)。プレビューもこの値を読む
    property int revision: 0
    property Timer timer: Timer {
        interval: 250
        repeat: true
        running: root.running
        triggeredOnStart: true
        onTriggered: {
            for (const item of root.vehicleItems) cameraStudio.setOverlayText(item.id, root.text(item))
            root.revision++
        }
    }
}
