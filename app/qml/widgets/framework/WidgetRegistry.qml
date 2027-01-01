// ウィジェットの種類を登録する唯一の場所(シングルトン)。新しいウィジェットを足す手順:
//   1. WidgetBase を継承した <名前>Widget.qml を作る(中身だけ書く)
//   2. 設定が要るなら WidgetSettingsBase を継承した <名前>Settings.qml を作る(設定が不要なら作らない)
//   3. この ファイルに Component を 2 つ(本体・設定)と、types への 1 項目を足す
//   4. app/CMakeLists.txt の QML_FILES に上の qml を足す
// 配置・ドラッグ・スナップ・保存・設定ダイアログ・追加パネルは、ここの定義だけで自動的に対応する。
//
// types の各項目:
//   type          保存・識別用のキー(変更すると保存済みの配置から外れるので、決めたら変えない)
//   genre         genres の id。追加パネルの分類になる
//   name / icon / description   追加パネルでの表示(icon は Material Icons 名)
//   component     本体(WidgetBase を継承したもの)
//   settings      設定画面の中身(WidgetSettingsBase を継承したもの)。null なら設定なし
//                 → ダブルタップは何もしない(または本体の doubleTapAction が "custom" なら本体が受ける)
//   defaultSize / minSize / maxSize   グリッド(12 × 6 マス)でのマス数
//   defaultConfig 設定の既定値。保存値はこれに重ねられる(キーを増やしても古い保存データはそのまま動く)
//   dragStart     "hold"(長押しで持ち上げ。既定) / "immediate"(少し動かすと持ち上げ)
//   mock          true なら、現状はモックデータで動いている(追加パネルに「モック」と表示)
//   hidden        true なら追加パネルのジャンルの一覧に出さない(グラフは「車載連携」のグラフ切り替えから、
//                 計測値ごとの項目として出す。graphEntries())
//   section       追加パネルの「車両」での分類(省くと計測値の分類)。"special" は先頭の「おすすめの表示」
//   variant       true ならメーター(gaugeComp)の見た目違いの入り口(シフトライト・燃料タンクなど)。
//                 計測値ごとの既定(警告ルールの初期値・グラフの項目)には使わない
pragma Singleton
import QtQuick
import OpenCruise

QtObject {
    id: registry

    // ---- ジャンル(追加パネルの分類) ----
    readonly property var genres: [
        { id: "clock",        name: "時計・あいさつ",     icon: "schedule" },
        { id: "vehicle",      name: "車両",               icon: "directions_car" },
        { id: "androidauto",  name: "Android Auto連携",   icon: "smartphone" },
        { id: "notification", name: "通知連携",           icon: "notifications" },
        { id: "system",       name: "システム",           icon: "memory" }
    ]
    // レースモードの「加速計測」の画面でだけ出すジャンル(ほかの画面では計測していないので出さない)
    readonly property var raceGenres: [{ id: "race", name: "加速計測", icon: "timer" }]

    // ---- 本体と設定画面 ----
    // 作っている途中のウィジェットの数と、作り終えた数(WidgetHost が数える。起動画面の「ウィジェット」の段階に使う)
    property int widgetsLoading: 0
    property int widgetsLoaded: 0

    // ---- Canvas の描画を 1 枚ずつに分ける(メイン画面を起動画面の裏で作っている間だけ) ----
    // メイン画面が画面に入ると、メーターの目盛りなどたくさんの Canvas が同じフレームでいっせいに描かれ、
    // その JavaScript の描画が終わるまで画面(起動画面の回転・時計)が数秒止まっていた。
    // 起動の間(WidgetBase.released になるまで)は、描画の依頼をここにためて、間をあけて 1 枚ずつ描く。
    property var paintQueue: []
    function queuePaint(canvas) {
        if (paintQueue.indexOf(canvas) < 0) paintQueue.push(canvas)
        if (!paintTimer.running) paintTimer.start()
    }
    function paintNext() {
        while (paintQueue.length > 0) {
            const c = paintQueue.shift()
            try {
                if (c && c.visible) { c.requestPaint(); return }
            } catch (e) { /* もう無い Canvas は読み飛ばす */ }
        }
        paintTimer.stop()
    }
    // 起動が終わったら、残りをまとめて描く(メイン画面へ移ったときに、描かれていない Canvas を見せない)
    function flushPaints() {
        const list = paintQueue
        paintQueue = []
        paintTimer.stop()
        for (let i = 0; i < list.length; ++i) {
            try { if (list[i] && list[i].visible) list[i].requestPaint() } catch (e) { }
        }
    }
    property Timer paintTimer: Timer { interval: 40; repeat: true; onTriggered: registry.paintNext() }

    property Component clockComp: Component { ClockWidget {} }
    property Component clockSettings: Component { ClockSettings {} }
    property Component greetingComp: Component { GreetingWidget {} }
    property Component greetingSettings: Component { GreetingSettings {} }
    property Component gaugeComp: Component { GaugeWidget {} }        // メーター系(ターボ圧計・タコメーターなど)で共通
    property Component gaugeSettings: Component { GaugeSettings {} }
    property Component phoneComp: Component { PhoneStatusWidget {} }
    property Component phoneSettings: Component { PhoneStatusSettings {} }
    property Component noticeComp: Component { PhoneNoticeWidget {} }
    property Component noticeSettings: Component { PhoneNoticeSettings {} }
    property Component callComp: Component { PhoneCallWidget {} }
    property Component callSettings: Component { PhoneCallSettings {} }
    property Component playingComp: Component { NowPlayingWidget {} }
    property Component playingSettings: Component { NowPlayingSettings {} }
    property Component navigationComp: Component { NavigationWidget {} }
    property Component navigationSettings: Component { NavigationSettings {} }
    property Component graphComp: Component { GraphWidget {} }        // グラフ(計測値は config.metric)
    property Component graphSettings: Component { GraphSettings {} }
    property Component multiComp: Component { MultiGaugeWidget {} }   // マルチ(複数の計測値を細いバーで縦に並べる)
    property Component multiSettings: Component { MultiGaugeSettings {} }
    property Component lampsComp: Component { LampPanelWidget {} }    // 警告灯パネル
    property Component lampsSettings: Component { LampPanelSettings {} }
    property Component gearComp: Component { GearWidget {} }          // ギア表示
    property Component gearSettings: Component { GearSettings {} }
    property Component pcStatsComp: Component { PcStatsWidget {} }    // PC 統計(CPU・GPU・メモリ)
    property Component raceGraphComp: Component { RaceGraphWidget {} }     // ここから 4 つは加速計測の画面用
    property Component raceSplitsComp: Component { RaceSplitsWidget {} }
    property Component raceDeltaComp: Component { RaceRangeDeltaWidget {} }
    property Component raceGComp: Component { RaceGWidget {} }
    property Component raceGraphSettings: Component { RaceWidgetSettings { kind: "raceGraph" } }
    property Component raceSplitsSettings: Component { RaceWidgetSettings { kind: "raceSplits" } }
    property Component raceDeltaSettings: Component { RaceWidgetSettings { kind: "raceRangeDelta" } }
    property Component raceGSettings: Component { RaceWidgetSettings { kind: "raceG" } }
    property Component pcStatsSettings: Component { PcStatsSettings {} }

    // ---- メーター(GaugeWidget)で測れる値の定義。種類ごとの defaultConfig の metric で選ぶ ----
    //   title / icon     既定の見出しとアイコン
    //   units            単位の候補(先頭が既定)。表示値 = 基本単位の値 × scale + offset
    //                    dec: 表示の小数桁 / step, stepDec: 設定の刻みと小数桁 / labelDiv: 目盛りの数字を割る値
    //   limitMin / limitMax / minSpan   設定できる最小値・最大値の範囲と、最小〜最大の最低の幅(基本単位)
    //   warnBelow        true なら「警告値以下」で警告(燃料など)
    //   warnMessage      警告メッセージの入力欄の例
    //   negLabel / posLabel  0 をまたぐ範囲で、マイナス側・プラス側の目盛りを分けるときの呼び名(ターボ圧の負圧・正圧など)
    // エンジン ECU(K-Line)の計測値(ecuGaugeSpecs())も、ここに足す(ecu: 項目の id、group: 分類)
    readonly property var gaugeSpecs: Object.assign({
        boost: { title: "ターボ圧", icon: "mdi:car-turbocharger",
                 units: [{ id: "bar", label: "bar", scale: 1, dec: 2, step: 0.1, stepDec: 1 },
                         { id: "psi", label: "psi", scale: 14.5038, dec: 1, step: 1, stepDec: 0 }],
                 limitMin: -1.0, limitMax: 5.0, minSpan: 0.5,
                 minLabel: "最小値(負圧側)", minHint: "目盛りの左端。負圧を測れるよう、通常は 0 より小さくします",
                 negLabel: "負圧", posLabel: "正圧",
                 warnMessage: "ターボ圧が高すぎます" },
        rpm:   { title: "回転数", icon: "mdi:gauge",
                 units: [{ id: "rpm", label: "rpm", scale: 1, dec: 0, step: 500, stepDec: 0, labelDiv: 1000 }],
                 limitMin: 0, limitMax: 12000, minSpan: 1000, warnMessage: "回転数が高すぎます" },
        speed: { title: "速度", icon: "mdi:speedometer",
                 units: [{ id: "kmh", label: "km/h", scale: 1, dec: 0, step: 10, stepDec: 0 },
                         { id: "mph", label: "mph", scale: 0.621371, dec: 0, step: 5, stepDec: 0 }],
                 limitMin: 0, limitMax: 400, minSpan: 40, warnMessage: "速度に注意してください" },
        coolant: { title: "水温", icon: "mdi:coolant-temperature",
                 units: [{ id: "c", label: "℃", scale: 1, dec: 0, step: 5, stepDec: 0 },
                         { id: "f", label: "℉", scale: 1.8, offset: 32, dec: 0, step: 5, stepDec: 0 }],
                 limitMin: -40, limitMax: 150, minSpan: 20, warnMessage: "水温が高すぎます" },
        fuel:  { title: "燃料", icon: "mdi:gas-station",
                 units: [{ id: "pct", label: "%", scale: 1, dec: 0, step: 5, stepDec: 0 }],
                 limitMin: 0, limitMax: 100, minSpan: 20, warnBelow: true, warnMessage: "燃料が残りわずかです" },
        oilTemp: { title: "油温", icon: "mdi:oil-temperature",
                 units: [{ id: "c", label: "℃", scale: 1, dec: 0, step: 5, stepDec: 0 },
                         { id: "f", label: "℉", scale: 1.8, offset: 32, dec: 0, step: 5, stepDec: 0 }],
                 limitMin: -40, limitMax: 180, minSpan: 20, warnMessage: "油温が高すぎます" },
        oilPressure: { title: "油圧", icon: "mdi:oil",
                 units: [{ id: "bar", label: "bar", scale: 1, dec: 1, step: 0.5, stepDec: 1 },
                         { id: "psi", label: "psi", scale: 14.5038, dec: 0, step: 5, stepDec: 0 },
                         { id: "kpa", label: "kPa", scale: 100, dec: 0, step: 50, stepDec: 0 }],
                 limitMin: 0, limitMax: 10, minSpan: 1, warnBelow: true, warnMessage: "油圧が低すぎます" },
        voltage: { title: "電圧", icon: "mdi:car-battery",
                 units: [{ id: "v", label: "V", scale: 1, dec: 1, step: 0.5, stepDec: 1 }],
                 limitMin: 8, limitMax: 18, minSpan: 2, warnBelow: true, warnMessage: "電圧が低下しています" },
        // アイコン: アクセルはペダルの形(car-clutch)、ブレーキはブレーキのマーク(ディスクとパッド)
        throttle: { title: "アクセル", icon: "mdi:car-clutch",
                 units: [{ id: "pct", label: "%", scale: 1, dec: 0, step: 10, stepDec: 0 }],
                 limitMin: 0, limitMax: 100, minSpan: 20, warnMessage: "アクセルを強く踏んでいます" },
        brake: { title: "ブレーキ", icon: "mdi:car-brake-worn-linings",
                 units: [{ id: "pct", label: "%", scale: 1, dec: 0, step: 10, stepDec: 0 }],
                 limitMin: 0, limitMax: 100, minSpan: 20, warnMessage: "強くブレーキを踏んでいます" }
    }, ecuGaugeSpecs())

    // ---- エンジン ECU(K-Line / KWP2000)の計測値 ----
    // 定義は C++ の EcuData(context property `ecu`。項目は docs/reference/kei_kline_params.csv)。
    // gauge: true の項目(回転数・車速・水温・電圧・アクセルなど、車両信号と同じ値のものを除く。そちらは VehicleSignals で 1 つにまとめる)を、
    // メーター・グラフの種類と警告の条件にする
    function decimalsOf(step) {
        const t = String(step)
        return t.indexOf(".") < 0 ? 0 : t.length - t.indexOf(".") - 1
    }
    function ecuGaugeSpecs() {
        const out = {}
        if (typeof ecu === "undefined" || !ecu) return out
        for (const p of ecu.params) {
            if (!p.gauge) continue
            const units = [{ id: "base", label: p.unit, scale: 1, dec: p.dec, step: p.step, stepDec: decimalsOf(p.step) }]
            if (p.unit === "℃")
                units.push({ id: "f", label: "℉", scale: 1.8, offset: 32, dec: p.dec, step: p.step, stepDec: decimalsOf(p.step) })
            out[p.id] = { title: p.title, icon: p.icon, units: units, limitMin: p.limitMin, limitMax: p.limitMax,
                          minSpan: Math.max(p.step * 2, (p.max - p.min) / 10), warnMessage: p.title + "の警告",
                          ecu: p.id, group: p.group, note: p.note }
        }
        return out
    }
    // メーターの種類(追加パネルの「車両」→ 分類ごと)。既定は半円のシンプル
    function ecuTypes() {
        const list = []
        if (typeof ecu === "undefined" || !ecu) return list
        for (const p of ecu.params) {
            if (!p.gauge) continue
            list.push({
                type: "ecu_" + p.id, genre: "vehicle", section: p.group, name: p.title, icon: p.icon,
                description: "ECU の" + p.title + (p.note !== "" ? "。" + p.note : ""),
                component: gaugeComp, settings: gaugeSettings,
                defaultSize: { w: 3, h: 3 }, minSize: { w: 2, h: 2 }, maxSize: { w: 8, h: 6 },
                defaultConfig: gaugeConfig({ metric: p.id, unit: "base", min: p.min, max: p.max,
                                             startAngle: -90, endAngle: 90 }),
                dragStart: "hold", mock: true
            })
        }
        return list
    }
    // 追加パネルの「車両」の分類(表示順)。データ元(VIN / SEN / ECU)では分けず、走行・エンジン・燃料…の分類だけ(VehicleSignals)
    // 先頭の「おすすめの表示」(special)は、複数の値をまとめるもの・メーターの見た目違いの入り口
    readonly property var vehicleSections: typeof ecu === "undefined" || !ecu ? []
        : [{ id: "special", title: "おすすめの表示", icon: "auto_awesome" }]
          .concat(VehicleSignals.numberGroups.map(g => ({ id: g.id, title: g.title, icon: g.icon })))
    // 追加パネルの項目(種類またはグラフの項目)の分類
    function sectionOf(entry) {
        if (entry.section) return entry.section
        const cfg = entry.config || entry.defaultConfig
        const g = cfg && cfg.metric !== undefined && typeof ecu !== "undefined" && ecu ? VehicleSignals.groupOf(cfg.metric) : ""
        return g !== "" ? g : "other"
    }
    // 追加パネルの項目(種類またはグラフの項目)の計測値に、今データが来ているか(車両以外は常に true)
    function entryHasData(entry) {
        const cfg = entry.config || entry.defaultConfig
        const spec = cfg && cfg.metric !== undefined ? gaugeSpecs[cfg.metric] : null
        if (!spec) return true
        if (spec.ecu) return typeof ecu !== "undefined" && ecu && ecu.has(spec.ecu)
        return VehicleSignals.has(cfg.metric)
    }

    // ---- 計測値を読む(メーター以外のウィジェット用。メーターと同じデータ元: ECU だけの項目は ecu、それ以外は VehicleSignals) ----
    function metricValue(metric) {
        const spec = gaugeSpecs[metric]
        if (!spec) return NaN
        if (spec.ecu) { ecu.revision; return ecu.value(spec.ecu) }
        return VehicleSignals.value(metric)
    }
    function metricHas(metric) {
        const spec = gaugeSpecs[metric]
        if (!spec) return false
        if (spec.ecu) { ecu.revision; return ecu.has(spec.ecu) }
        return VehicleSignals.has(metric)
    }
    function metricIsMock(metric) {
        const spec = gaugeSpecs[metric]
        if (!spec) return false
        return spec.ecu ? ecu.linkState === "mock" : VehicleSignals.isMock(metric)
    }
    // 計測値の既定の範囲と単位(その計測値のメーターの既定。無ければ設定できる範囲)
    function metricDefaults(metric) {
        const spec = gaugeSpecs[metric]
        if (!spec) return { min: 0, max: 100, unit: null }
        for (let i = 0; i < types.length; ++i) {
            const t = types[i], c = t.defaultConfig
            if (t.component === gaugeComp && t.variant !== true && c && c.metric === metric) {
                let u = spec.units[0]
                for (const x of spec.units) if (x.id === c.unit) u = x
                return { min: Number(c.min), max: Number(c.max), unit: u }
            }
        }
        return { min: spec.limitMin, max: spec.limitMax, unit: spec.units[0] }
    }

    // メーターの共通の既定値に、種類ごとの値を重ねる。見た目は実車のメーターに近い形(黒い文字盤・赤い針・大きめの中心円)
    // needleColor の "auto" は、針なら赤、針の無い種類(マーカー・リング)ならテーマの色
    function gaugeConfig(extra) {
        return Object.assign({ style: "both", dialStyle: "classic", dialFace: "black", startAngle: -135, endAngle: 135,
                               autoLabelPosition: true, needleTail: false, hubSize: 34, hubColor: "#3a3d44",
                               needleColor: "auto", showIcon: true, blinkInterval: 0.76, blinkSmooth: true }, extra)
    }

    // ---- 種類の一覧 ----
    readonly property var types: [
        {
            type: "greeting", genre: "clock", name: "あいさつ", icon: "waving_hand",
            description: "時刻に応じたあいさつ(ユーザー名つき)",
            component: greetingComp, settings: greetingSettings,
            defaultSize: { w: 4, h: 1 }, minSize: { w: 2, h: 1 }, maxSize: { w: 12, h: 2 },
            defaultConfig: { frame: "card", align: "left", showName: true },
            dragStart: "hold", mock: false
        },
        {
            type: "clock", genre: "clock", name: "時計", icon: "schedule",
            description: "時刻と日付",
            component: clockComp, settings: clockSettings,
            defaultSize: { w: 4, h: 5 }, minSize: { w: 2, h: 1 }, maxSize: { w: 12, h: 6 },
            defaultConfig: { frame: "card", align: "left", showDate: true },
            dragStart: "hold", mock: false
        },
        {
            type: "turbo", genre: "vehicle", name: "ターボ圧計", icon: "mdi:car-turbocharger",
            description: "ターボ圧のアナログ+デジタルメーター(警告値あり)",
            component: gaugeComp, settings: gaugeSettings,
            defaultSize: { w: 4, h: 5 }, minSize: { w: 2, h: 2 }, maxSize: { w: 8, h: 6 },
            // 値は bar 基準で保存する(単位を切り替えても警告値などがずれない)
            defaultConfig: gaugeConfig({ metric: "boost", unit: "bar", min: -1.0, max: 2.0,
                                         warnEnabled: true, warn: 1.6, caution: 1.3, warnMessage: "ターボ圧が高すぎます" }),
            dragStart: "hold", mock: true
        },
        {
            type: "tacho", genre: "vehicle", name: "タコメーター", icon: "mdi:gauge",
            description: "エンジン回転数のメーター(レッドゾーンの警告あり)",
            component: gaugeComp, settings: gaugeSettings,
            defaultSize: { w: 4, h: 5 }, minSize: { w: 2, h: 2 }, maxSize: { w: 8, h: 6 },
            defaultConfig: gaugeConfig({ metric: "rpm", unit: "rpm", min: 0, max: 8000,
                                         warnEnabled: true, warn: 6500, caution: 5500, warnMessage: "回転数が高すぎます" }),
            dragStart: "hold", mock: true
        },
        {
            type: "speedGauge", genre: "vehicle", name: "スピードメーター", icon: "mdi:speedometer",
            description: "車速のメーター(km/h・mph)",
            component: gaugeComp, settings: gaugeSettings,
            defaultSize: { w: 4, h: 5 }, minSize: { w: 2, h: 2 }, maxSize: { w: 8, h: 6 },
            defaultConfig: gaugeConfig({ metric: "speed", unit: "kmh", min: 0, max: 180,
                                         warnEnabled: false, warn: 120, caution: 100, warnMessage: "速度に注意してください" }),
            dragStart: "hold", mock: true
        },
        {
            type: "coolant", genre: "vehicle", name: "水温計", icon: "mdi:coolant-temperature",
            description: "冷却水の温度のメーター(オーバーヒートの警告あり)",
            component: gaugeComp, settings: gaugeSettings,
            defaultSize: { w: 3, h: 3 }, minSize: { w: 2, h: 2 }, maxSize: { w: 8, h: 6 },
            defaultConfig: gaugeConfig({ metric: "coolant", unit: "c", min: 40, max: 130,
                                         startAngle: -90, endAngle: 90,
                                         warnEnabled: true, warn: 105, caution: 100, warnMessage: "水温が高すぎます" }),
            dragStart: "hold", mock: true
        },
        {
            type: "fuel", genre: "vehicle", name: "燃料計", icon: "mdi:gas-station",
            description: "燃料の残量のメーター(残りわずかの警告あり)",
            component: gaugeComp, settings: gaugeSettings,
            defaultSize: { w: 3, h: 3 }, minSize: { w: 2, h: 2 }, maxSize: { w: 8, h: 6 },
            defaultConfig: gaugeConfig({ metric: "fuel", unit: "pct", min: 0, max: 100,
                                         startAngle: -90, endAngle: 90,
                                         warnEnabled: true, warn: 15, caution: 25, warnMessage: "燃料が残りわずかです" }),
            dragStart: "hold", mock: true
        },
        {
            type: "oilTemp", genre: "vehicle", name: "油温計", icon: "mdi:oil-temperature",
            description: "エンジンオイルの温度のメーター(高温の警告あり)",
            component: gaugeComp, settings: gaugeSettings,
            defaultSize: { w: 3, h: 3 }, minSize: { w: 2, h: 2 }, maxSize: { w: 8, h: 6 },
            defaultConfig: gaugeConfig({ metric: "oilTemp", unit: "c", min: 50, max: 150,
                                         startAngle: -90, endAngle: 90,
                                         warnEnabled: true, warn: 130, caution: 120, warnMessage: "油温が高すぎます" }),
            dragStart: "hold", mock: true
        },
        {
            type: "oilPressure", genre: "vehicle", name: "油圧計", icon: "mdi:oil",
            description: "エンジンオイルの圧力のメーター(低下の警告あり)",
            component: gaugeComp, settings: gaugeSettings,
            defaultSize: { w: 3, h: 3 }, minSize: { w: 2, h: 2 }, maxSize: { w: 8, h: 6 },
            defaultConfig: gaugeConfig({ metric: "oilPressure", unit: "bar", min: 0, max: 8,
                                         startAngle: -90, endAngle: 90,
                                         warnEnabled: true, warn: 0.8, caution: 1.5, warnMessage: "油圧が低すぎます" }),
            dragStart: "hold", mock: true
        },
        {
            type: "voltage", genre: "vehicle", name: "電圧計", icon: "mdi:car-battery",
            description: "バッテリー・電装系の電圧のメーター(低下の警告あり)",
            component: gaugeComp, settings: gaugeSettings,
            defaultSize: { w: 3, h: 3 }, minSize: { w: 2, h: 2 }, maxSize: { w: 8, h: 6 },
            defaultConfig: gaugeConfig({ metric: "voltage", unit: "v", min: 10, max: 16,
                                         startAngle: -90, endAngle: 90,
                                         warnEnabled: true, warn: 12.0, caution: 12.5, warnMessage: "電圧が低下しています" }),
            dragStart: "hold", mock: true
        },
        {
            type: "throttle", genre: "vehicle", name: "アクセル開度計", icon: "mdi:car-clutch",
            description: "アクセルペダルの踏み込み量(0〜100%)",
            component: gaugeComp, settings: gaugeSettings,
            defaultSize: { w: 2, h: 2 }, minSize: { w: 2, h: 2 }, maxSize: { w: 8, h: 6 },
            defaultConfig: gaugeConfig({ metric: "throttle", unit: "pct", min: 0, max: 100,
                                         dialStyle: "ring", peakMode: "off",
                                         warnEnabled: false, warn: 90, caution: 75, warnMessage: "アクセルを強く踏んでいます" }),
            dragStart: "hold", mock: true
        },
        {
            type: "brake", genre: "vehicle", name: "ブレーキ開度計", icon: "mdi:car-brake-worn-linings",
            description: "ブレーキペダルの踏み込み量(0〜100%)",
            component: gaugeComp, settings: gaugeSettings,
            defaultSize: { w: 2, h: 2 }, minSize: { w: 2, h: 2 }, maxSize: { w: 8, h: 6 },
            defaultConfig: gaugeConfig({ metric: "brake", unit: "pct", min: 0, max: 100,
                                         dialStyle: "ring", peakMode: "off",
                                         warnEnabled: false, warn: 60, caution: 40, warnMessage: "強くブレーキを踏んでいます" }),
            dragStart: "hold", mock: true
        },
        {
            type: "navigation", genre: "androidauto", name: "ナビ案内", icon: "navigation",
            description: "Android Auto の次の曲がり角までの距離・方向・道路名、車線案内、ロータリーの出口、その次の案内、到着予定時刻・残り距離",
            component: navigationComp, settings: navigationSettings,
            defaultSize: { w: 4, h: 2 }, minSize: { w: 3, h: 2 }, maxSize: { w: 8, h: 4 },
            defaultConfig: { frame: "card", layout: "standard", distanceUnit: "auto",
                             showRoad: true, showNext: true, showLanes: true, showTrip: true, nearHighlight: 100,
                             mockEnabled: false, mockScenario: 0, mockAuto: true, mockDistance: 300 },
            dragStart: "hold", mock: true
        },
        {
            type: "phone", genre: "androidauto", name: "スマホ状態", icon: "smartphone",
            description: "スマートフォンのバッテリー残量・電波・接続状態",
            component: phoneComp, settings: phoneSettings,
            defaultSize: { w: 4, h: 3 }, minSize: { w: 3, h: 2 }, maxSize: { w: 8, h: 4 },
            defaultConfig: { showRemaining: true, showSignal: true, lowThreshold: 20,
                             lowMessage: "スマホの充電が残りわずかです" },
            dragStart: "hold", mock: true
        },
        {
            type: "phoneNotice", genre: "notification", name: "スマホ通知", icon: "notifications",
            description: "スマートフォンからの通知(内容に応じたメッセージを設定可能)",
            component: noticeComp, settings: noticeSettings,
            defaultSize: { w: 4, h: 3 }, minSize: { w: 3, h: 2 }, maxSize: { w: 8, h: 6 },
            // templates: カテゴリごとの表示文。{text} が通知文に置き換わる
            defaultConfig: { mode: "list", maxItems: 3, showIcon: true, showOther: true,
                             tplCall: "{text}", tplMessage: "{text}", tplNavigation: "{text}", tplOther: "{text}" },
            dragStart: "hold", mock: true
        },
        {
            type: "phoneCall", genre: "androidauto", name: "通話", icon: "call",
            description: "スマートフォンの着信・通話中・保留の状態(相手の名前・通話時間)",
            component: callComp, settings: callSettings,
            defaultSize: { w: 4, h: 3 }, minSize: { w: 3, h: 2 }, maxSize: { w: 8, h: 5 },
            defaultConfig: { showNumber: true, blink: true },
            dragStart: "hold", mock: true
        },
        {
            type: "nowPlaying", genre: "androidauto", name: "再生中", icon: "music_note",
            description: "スマートフォンで再生中の曲(曲名・アーティスト・再生位置)",
            component: playingComp, settings: playingSettings,
            defaultSize: { w: 4, h: 3 }, minSize: { w: 3, h: 2 }, maxSize: { w: 8, h: 5 },
            defaultConfig: { showAlbum: true, showProgress: true },
            dragStart: "hold", mock: true
        },
        {
            type: "pcStats", genre: "system", name: "PC 統計", icon: "memory",
            description: "本機の CPU・GPU・メモリの使用率、温度、周波数",
            component: pcStatsComp, settings: pcStatsSettings,
            defaultSize: { w: 4, h: 3 }, minSize: { w: 2, h: 1 }, maxSize: { w: 8, h: 6 },
            defaultConfig: { items: ["cpu", "gpu", "mem"], showBars: true },
            dragStart: "hold", mock: false
        },
        {
            type: "graph", genre: "vehicle", name: "グラフ", icon: "show_chart", hidden: true,
            description: "計測値の直近の変化を折れ線グラフで表示",
            component: graphComp, settings: graphSettings,
            defaultSize: { w: 4, h: 3 }, minSize: { w: 3, h: 2 }, maxSize: { w: 12, h: 6 },
            defaultConfig: { metric: "boost", windowSec: 60, autoScale: false, fill: true, showStats: true },
            dragStart: "hold", mock: true
        }
    ].concat(ecuTypes()).concat(specialTypes()).concat(raceTypes())

    // ---- 加速計測の画面用(大きく見せている条件の値を出す。race.focusId) ----
    function raceTypes() {
        const base = { genre: "race", dragStart: "hold", mock: false }
        return [
            Object.assign({ type: "raceGraph", name: "加速グラフ", icon: "show_chart",
                            description: "時間と速度の線。今回の計測を、最速のときの線と重ねて比べる", component: raceGraphComp, settings: raceGraphSettings,
                            defaultSize: { w: 5, h: 3 }, minSize: { w: 3, h: 2 }, maxSize: { w: 12, h: 6 }, defaultConfig: {} }, base),
            Object.assign({ type: "raceSplits", name: "通過タイム", icon: "format_list_numbered",
                            description: "20・40・60 km/h などを、何秒で通ったか。最速のときとの差も出す", component: raceSplitsComp, settings: raceSplitsSettings,
                            defaultSize: { w: 3, h: 3 }, minSize: { w: 2, h: 2 }, maxSize: { w: 6, h: 6 }, defaultConfig: {} }, base),
            Object.assign({ type: "raceRangeDelta", name: "最速との差", icon: "mdi:plus-minus-variant",
                            description: "同じ速度に届いた時点で、最速のときより何秒速いか・遅いか", component: raceDeltaComp, settings: raceDeltaSettings,
                            defaultSize: { w: 3, h: 2 }, minSize: { w: 2, h: 1 }, maxSize: { w: 6, h: 6 }, defaultConfig: {} }, base),
            Object.assign({ type: "raceG", name: "G メーター", icon: "my_location",
                            description: "前後・左右の G を丸い図で(左右は、ジャイロか舵角があるとき)", component: raceGComp, settings: raceGSettings,
                            defaultSize: { w: 2, h: 3 }, minSize: { w: 2, h: 2 }, maxSize: { w: 6, h: 6 }, defaultConfig: {} }, base)
        ]
    }
    // 加速計測の画面の初期配置(12 x 3 マス)
    readonly property var raceDefaultLayout: [
        { type: "raceGraph",  col: 0,  row: 0, w: 5, h: 3 },
        { type: "raceSplits", col: 5,  row: 0, w: 3, h: 3 },
        { type: "tacho",      col: 8,  row: 0, w: 2, h: 3 },
        { type: "raceG",      col: 10, row: 0, w: 2, h: 3 }
    ]

    // ---- 「おすすめの表示」(追加パネルの「車両」の先頭) ----
    // まとめて見るウィジェット(マルチ・警告灯パネル・ギア)と、メーターの見た目違いの入り口(variant)。
    // 見た目違いは普通のメーターと同じもの(設定の「見た目」で、ほかの見た目にも変えられる)
    function specialTypes() {
        const list = [
            {
                type: "multiMeter", genre: "vehicle", section: "special", name: "マルチ表示", icon: "mdi:format-list-bulleted-square",
                description: "水温・油温・電圧など、いくつかの値を細いバーで縦に並べる(監視用)",
                component: multiComp, settings: multiSettings,
                defaultSize: { w: 3, h: 3 }, minSize: { w: 2, h: 2 }, maxSize: { w: 8, h: 6 },
                defaultConfig: { items: ["coolant", "oilTemp", "voltage"], showBars: true,
                                 blinkInterval: 0.76, blinkSmooth: true },
                dragStart: "hold", mock: true
            },
            {
                type: "warnLamps", genre: "vehicle", section: "special", name: "警告灯パネル", icon: "mdi:car-wrench",
                description: "純正の警告灯のように、値ごとの状態(正常・注意・警告)を並べる。ダッシュボード風・注意と警告だけ光る表示もできる。故障コード・チェックランプ・シートベルトも出せる",
                component: lampsComp, settings: lampsSettings,
                defaultSize: { w: 4, h: 2 }, minSize: { w: 2, h: 1 }, maxSize: { w: 12, h: 6 },
                defaultConfig: { items: ["coolant", "oilTemp", "oilPressure", "voltage", "fuel", "dtc", "mil", "seatbelt"],
                                 lampStyle: "readable", okStyle: "green", showNames: true, showValues: true, hideNoData: false,
                                 blinkInterval: 0.76, blinkSmooth: true },
                dragStart: "hold", mock: true
            },
            {
                type: "gearIndicator", genre: "vehicle", section: "special", name: "ギア表示", icon: "mdi:car-shift-pattern",
                description: "今のギアを大きく表示。車両信号にギアが無ければ、速度と回転数から推定する(設定で学習)。シフトの目安も出せる",
                component: gearComp, settings: gearSettings,
                defaultSize: { w: 3, h: 3 }, minSize: { w: 2, h: 2 }, maxSize: { w: 8, h: 6 },
                defaultConfig: { source: "auto", gears: 5, ratios: [], hint: true, upRpm: 3500, downRpm: 1500 },
                dragStart: "hold", mock: true
            },
            {
                type: "shiftLight", genre: "vehicle", section: "special", variant: true, name: "シフトライト", icon: "mdi:led-strip-variant",
                description: "回転数をランプの列で表示。上限に近づくと光が増え、変速の回転数で全部が点滅する",
                component: gaugeComp, settings: gaugeSettings,
                defaultSize: { w: 4, h: 2 }, minSize: { w: 2, h: 1 }, maxSize: { w: 12, h: 6 },
                defaultConfig: gaugeConfig({ metric: "rpm", unit: "rpm", min: 0, max: 8000, dialStyle: "shift",
                                             shiftMode: "center", peakMode: "off" }),
                dragStart: "hold", mock: true
            },
            {
                type: "fuelTank", genre: "vehicle", section: "special", variant: true, name: "燃料タンク", icon: "mdi:gas-station",
                description: "燃料の残量を、タンクの中の液面で表示",
                component: gaugeComp, settings: gaugeSettings,
                defaultSize: { w: 3, h: 3 }, minSize: { w: 2, h: 2 }, maxSize: { w: 8, h: 6 },
                defaultConfig: gaugeConfig({ metric: "fuel", unit: "pct", min: 0, max: 100, dialStyle: "tank", peakMode: "off" }),
                dragStart: "hold", mock: true
            },
            {
                type: "voltTrend", genre: "vehicle", section: "special", variant: true, name: "電圧(数値+推移)", icon: "mdi:chart-line",
                description: "大きな数値の下に、直近の推移を小さなグラフで表示",
                component: gaugeComp, settings: gaugeSettings,
                defaultSize: { w: 3, h: 2 }, minSize: { w: 2, h: 2 }, maxSize: { w: 8, h: 6 },
                defaultConfig: gaugeConfig({ metric: "voltage", unit: "v", min: 10, max: 16, dialStyle: "trend",
                                             trendSec: 60, peakMode: "off" }),
                dragStart: "hold", mock: true
            },
            {
                type: "rpmHistogram", genre: "vehicle", section: "special", variant: true, name: "回転数の分布", icon: "mdi:chart-bar",
                description: "この走行で、どの回転域をどれだけ使ったかを棒グラフで表示",
                component: gaugeComp, settings: gaugeSettings,
                defaultSize: { w: 4, h: 3 }, minSize: { w: 3, h: 2 }, maxSize: { w: 12, h: 6 },
                defaultConfig: gaugeConfig({ metric: "rpm", unit: "rpm", min: 0, max: 8000, dialStyle: "histogram",
                                             histBins: 10, peakMode: "off" }),
                dragStart: "hold", mock: true
            }
        ]
        // ECU の ± の値(点火時期・燃料補正)は、0 を中心に左右へ伸びるバーで
        if (typeof ecu !== "undefined" && ecu) {
            for (const p of ecu.params) {
                if (!p.gauge || (p.id !== "ignition" && p.id !== "totalTrimB1")) continue
                list.push({
                    type: "center_" + p.id, genre: "vehicle", section: "special", variant: true,
                    name: p.title + "(±)", icon: "mdi:arrow-left-right",
                    description: "0 を中心に左右へ伸びるバーで表示(マイナスもある値向け)",
                    component: gaugeComp, settings: gaugeSettings,
                    defaultSize: { w: 4, h: 2 }, minSize: { w: 2, h: 2 }, maxSize: { w: 8, h: 6 },
                    defaultConfig: gaugeConfig({ metric: p.id, unit: "base", min: p.min, max: p.max,
                                                 dialStyle: "center", centerRef: 0, peakMode: "off" }),
                    dragStart: "hold", mock: true
                })
            }
        }
        return list
    }

    // ---- グラフ(追加パネルの「車両」→「グラフ」) ----
    // 計測値ごとに、メーターの既定(範囲・警告値)を引き継いだグラフの項目を作る
    function graphConfigFor(metric) {
        for (let i = 0; i < types.length; ++i) {
            const c = types[i].defaultConfig
            if (types[i].component === gaugeComp && types[i].variant !== true && c && c.metric === metric) {
                return { metric: metric, unit: c.unit, min: c.min, max: c.max, warnEnabled: c.warnEnabled === true,
                         warn: c.warn, windowSec: 60, autoScale: false, fill: true, showStats: true }
            }
        }
        return { metric: metric }
    }
    function graphEntries() {
        const list = []
        for (let i = 0; i < types.length; ++i) {
            const t = types[i]
            if (t.component !== gaugeComp || !t.defaultConfig || t.variant === true) continue
            const spec = gaugeSpecs[t.defaultConfig.metric]
            if (!spec) continue
            list.push({ type: "graph", name: spec.title + "のグラフ", icon: spec.icon, mock: t.mock, section: sectionOf(t),
                        description: "直近の" + spec.title + "の変化を折れ線で(最大・最小・平均)",
                        config: graphConfigFor(t.defaultConfig.metric) })
        }
        return list
    }

    // ---- 初期配置(従来の「左に時計カード、右にウィジェット領域」を再現し、右側に連携系を並べる) ----
    readonly property var defaultLayout: [
        { type: "greeting",    col: 0, row: 0, w: 4, h: 1 },
        { type: "clock",       col: 0, row: 1, w: 4, h: 5 },
        { type: "turbo",       col: 4, row: 0, w: 4, h: 6 },
        { type: "phone",       col: 8, row: 0, w: 4, h: 3 },
        { type: "phoneNotice", col: 8, row: 3, w: 4, h: 3 }
    ]

    // ---- 同じ種類のウィジェットでリンクする(共通にする)設定: 通知・警告まわり ----
    // どれか 1 つで変えると、全ページ・Android Auto 画面の同じ種類のウィジェットにも同じ値が入る(WidgetArea)。
    // グラフは計測値ごとに別の種類として扱う(ターボ圧のグラフ同士だけがリンクする)
    // メーターの警告・注意は、メーターとは別のルール(AlertRules。設定 > 車両 > 警告・注意)になったので、リンクする設定は無い
    // (defaultConfig の warn / caution などは、以前の設定からルールを作るときと、グラフの既定にだけ使う)
    readonly property var gaugeLinkedKeys: []
    readonly property var graphLinkedKeys: ["warnEnabled", "warn"]
    readonly property var phoneLinkedKeys: ["lowThreshold", "showLowMessage", "lowMessage"]
    readonly property var noticeLinkedKeys: ["tplCall", "tplMessage", "tplNavigation", "tplOther"]
    function linkedKeys(type) {
        const def = find(type)
        if (!def) return []
        if (def.settings === gaugeSettings) return gaugeLinkedKeys
        if (def.settings === graphSettings) return graphLinkedKeys
        if (def.settings === phoneSettings) return phoneLinkedKeys
        if (def.settings === noticeSettings) return noticeLinkedKeys
        return []
    }
    function isLinked(type, key) { return linkedKeys(type).indexOf(key) >= 0 }
    // 種類をまたいで、すべてのメーターで共通にする設定(今は無し。通知の設定も種類ごと)。
    // ここに足した項目は、計測値に関係なくすべてのメーターでリンクする
    readonly property var gaugeSharedKeys: []
    // リンクする範囲の名前(種類。グラフは計測値まで)
    function linkGroup(type, config) {
        return type === "graph" ? type + ":" + ((config && config.metric) || "") : type
    }
    // 設定項目ごとのリンクの範囲(メーターの通知の出し方は、メーターすべて)
    function linkGroupFor(type, config, key) {
        const def = find(type)
        if (def && def.settings === gaugeSettings && gaugeSharedKeys.indexOf(key) >= 0) return "gauges"
        return linkGroup(type, config)
    }
    // リンクしている設定の今の値(範囲の名前 → { key: value })。新しく足したウィジェットはこれを引き継ぐ
    property var linkedValues: ({})
    // 設定が変わった(WidgetArea が受けて、同じ範囲のほかのウィジェットに入れる)。save: false は入力中の仮の表示
    signal linkedChanged(string group, string key, var value, string sourceWid, bool save)
    function rememberLinked(group, key, value, overwrite) {
        const cur = linkedValues[group] || {}
        if (!overwrite && cur[key] !== undefined) return
        cur[key] = value
        linkedValues[group] = cur
    }
    function publishLinked(type, config, key, value, sourceWid, save) {
        if (!isLinked(type, key)) return
        const group = linkGroupFor(type, config, key)
        if (save) rememberLinked(group, key, value, true)
        linkedChanged(group, key, value, sourceWid, save)
    }
    // 新しいウィジェットの設定に、リンクしている今の値を重ねる
    function withLinked(type, config) {
        const keys = linkedKeys(type)
        const out = Object.assign({}, config)
        for (const k of keys) {
            const vals = linkedValues[linkGroupFor(type, config, k)]
            if (vals && vals[k] !== undefined) out[k] = vals[k]
        }
        return out
    }

    // ---- 複数のウィジェットの同時編集(設定ダイアログの「一緒に変える」) ----
    // 設定画面が同じ種類なら一緒に変えられる(メーターなら水温計とタコメーターなど、計測値が違っても可)
    function canEditTogether(typeA, typeB) {
        const a = find(typeA), b = find(typeB)
        return a !== null && b !== null && a.settings !== undefined && a.settings !== null && a.settings === b.settings
    }
    // 一緒に変えても写さない項目(計測値ごとに違う範囲・単位・警告値・注意値・目盛り間隔と、タイトル文字)
    readonly property var gaugeOwnKeys: ["metric", "unit", "min", "max", "warn", "caution",
                                         "majorStep", "negStep", "posStep", "zeroAngle", "centerRef", "shiftFull", "shiftStart"]
    readonly property var graphOwnKeys: ["metric", "unit", "warn"]
    function copiesTogether(type, key) {
        if (key === "titleText") return false
        const def = find(type)
        if (!def) return false
        if (def.settings === gaugeSettings) return gaugeOwnKeys.indexOf(key) < 0
        if (def.settings === graphSettings) return graphOwnKeys.indexOf(key) < 0
        return true
    }

    // ---- PC 統計ウィジェット(PcStatsWidget)で表示できる項目。id は保存されるので、決めたら変えない ----
    readonly property var pcStatMetrics: [
        { id: "cpu",     title: "CPU 使用率",   icon: "mdi:cpu-64-bit" },
        { id: "cpuTemp", title: "CPU 温度",     icon: "mdi:thermometer" },
        { id: "cpuFreq", title: "CPU 周波数",   icon: "mdi:speedometer" },
        { id: "gpu",     title: "GPU 使用率",   icon: "mdi:expansion-card" },
        { id: "gpuTemp", title: "GPU 温度",     icon: "mdi:thermometer" },
        { id: "gpuFreq", title: "GPU 周波数",   icon: "mdi:speedometer" },
        { id: "mem",     title: "メモリ使用率", icon: "mdi:memory" },
        { id: "memUsed", title: "メモリ使用量", icon: "mdi:memory" }
    ]
    function pcStatMeta(id) {
        for (let i = 0; i < pcStatMetrics.length; ++i) if (pcStatMetrics[i].id === id) return pcStatMetrics[i]
        return { id: id, title: id, icon: "help" }
    }

    function find(type) {
        for (let i = 0; i < types.length; ++i) {
            if (types[i].type === type) return types[i]
        }
        return null
    }

    function ofGenre(genreId) {
        return types.filter(t => t.genre === genreId && t.hidden !== true)
    }
}
