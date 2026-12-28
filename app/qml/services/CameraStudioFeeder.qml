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
    // 録画用のゲージ・グラフの範囲の初期値(表示する単位で)。ここに無いものは、項目の設定できる範囲をそのまま使う
    readonly property var ranges: ({
        speed: { min: 0, max: 180 }, rpm: { min: 0, max: 8000, warn: 6500 }, boost: { min: -1, max: 2, warn: 1.6 },
        coolant: { min: 40, max: 130, warn: 110 }, oilTemp: { min: 40, max: 150, warn: 130 }, oilPressure: { min: 0, max: 8, warn: 1, warnBelow: true },
        fuel: { min: 0, max: 100, warn: 10, warnBelow: true }, voltage: { min: 10, max: 16, warn: 11.5, warnBelow: true },
        throttle: { min: 0, max: 100 }, brake: { min: 0, max: 100 }, gear: { min: 0, max: 6 }
    })
    // 計測値を選んだときに、シーンの物(gauge / graph)へ入れる値(見出し・単位・範囲)
    function itemDefaults(id) {
        const m = metricInfo(id) || metrics[0]
        const spec = WidgetRegistry.gaugeSpecs[m.id] || {}
        const k = m.scale || 1, o = m.offset || 0
        const r = ranges[m.id] || { min: spec.limitMin !== undefined ? spec.limitMin * k + o : 0, max: spec.limitMax !== undefined ? spec.limitMax * k + o : 100 }
        return { text: m.id, title: m.title, unit: m.unit, decimals: m.dec, min: r.min, max: r.max,
                 warn: r.warn !== undefined ? r.warn : null, warnBelow: r.warnBelow === true }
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

    // シーンの物のうち、値を渡すもの(cameraStudio.sceneJson から)。vehicle は文字、gauge / graph は数
    readonly property var sceneItems: {
        try {
            const list = JSON.parse(cameraStudio.sceneJson || "[]")
            return Array.isArray(list) ? list : []
        } catch (e) { return [] }
    }
    readonly property var vehicleItems: sceneItems.filter(i => i.kind === "vehicle")
    readonly property var valueItems: sceneItems.filter(i => i.kind === "gauge" || i.kind === "graph")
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
    // ゲージ・グラフの値(10 回/秒。間は C++ がなめらかにつなぐ)
    property Timer valueTimer: Timer {
        interval: 100
        repeat: true
        running: (cameraStudio.recording || cameraStudio.previewActive) && root.valueItems.length > 0
        triggeredOnStart: true
        onTriggered: {
            for (const item of root.valueItems) {
                const info = root.metricInfo(item.text || "speed")
                const v = info ? root.metricValue(info.id) : NaN
                cameraStudio.setOverlayValue(item.id, info && !isNaN(v) ? v * (info.scale || 1) + (info.offset || 0) : NaN)
            }
        }
    }
    // 録画と一緒に残す車のデータ(CSV。5 行/秒)。単位は決まった形(km/h・℃・bar)のまま
    readonly property var logIds: ["speed", "rpm", "gear", "throttle", "brake", "boost", "coolant", "oilTemp", "oilPressure", "voltage", "fuel"]
    property Timer logTimer: Timer {
        interval: 200
        repeat: true
        running: cameraStudio.recording && cameraStudio.recordLog
        onTriggered: {
            const row = {}
            for (const id of root.logIds) {
                const v = root.metricValue(id)
                if (!isNaN(v)) row[id] = v
            }
            cameraStudio.logRow(row)
        }
    }
}
