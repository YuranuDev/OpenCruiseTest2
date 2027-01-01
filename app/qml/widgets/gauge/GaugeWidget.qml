// 汎用のメーター(ターボ圧計・タコメーター・スピードメーター・水温計・燃料計・油温計・油圧計・電圧計で共通)。
// 何を測るかは config.metric(WidgetRegistry の defaultConfig で種類ごとに固定)で決まり、計測値の定義
// (データ元・単位・換算・設定できる範囲・既定の見出し)は WidgetRegistry.gaugeSpecs にまとめてある。
// 設定値(最小・最大)は基本単位(bar / rpm / km/h / ℃ / % / V)で保存し、表示と編集のときだけ選んだ単位に換算する。
//  - 表示方式: アナログ+デジタル / アナログ / デジタル
//  - メーターの種類: クラシック(既定。実車のような文字盤+目盛り+警告帯+針。文字盤は黒かパネルの色) / シンプル(細い進捗リング) /
//    マーカー(針の代わりに外周を三角の印が動く。中央に大きな数値) / レトロ(クリーム色の文字盤に黒い目盛りと赤い針) /
//    ネオン(暗い文字盤に光る細い線) / リング(針なし。太めのリングと中央の大きな数値)。
//    以前の「スポーツ」「バンド」はマーカーとして扱う
//    クラシックとリングのほかは、数字の内側に細い円を引く。数値はどの種類も太字の斜体で表示する
//  - 最小値・最大値・単位・開始/終了角度・数値の配置・針の出っ張り・中心円の大きさと色・針の色
//  - アイコン表示・警告・注意の表示(config.showAlerts)
//  - 2×2 などの小さいサイズ(短辺 2 マス以下)は小型表示(compact)。名前と数値を少し大きめにする
//  - 円形ではない見た目(altLook): 数値+推移(trend) / センター基準(center) / シフトライト(shift) / タンク(tank) /
//    分布(histogram)。描くのは GaugeAltView(このメーターの値・範囲・警告の状態をそのまま使う)。表示方式は使わない
// 警告・注意は、メーターとは別の AlertRules(設定 > 車両 > 警告・注意 のルール)が判定し、音・通知も AlertRules が出す
// (メーターが無くても動く)。メーターは、同じ計測値のルールの範囲を目盛りの帯に描き、出ている間の状態を表示するだけ:
//   警告: 針・出っ張り・中心円・数値が赤になり、名前の横のアイコンが警告マークになって点滅し、メッセージの帯が重なる
//   注意: 目盛りの注意の帯を光らせて点滅させ、数値・名前を黄色にする(針・中心円の色は変えない)
//   警告音つきの警告が鳴っている間は、メーター全体を赤く点滅させ、太い赤枠と「消音」の印を出す。
//   タップすると、その警告が解除されるまで音を止める(赤い表示は残す)。設定画面のプレビューでは出さない。
// 範囲はいくつあってもよい(以上・以下・範囲外・範囲内)。目盛りの外の範囲は描かない(警告・注意そのものは出る)。
// ピーク表示(config.peakMode): "max"(既定。最大値) / "min"(最小値) / "off"。数値のすぐ上に小さく「MAX 値 単位 ↺」を出し
//   (アナログのみのときは単位の下)、タップでリセットする(今の値から測り直す)。起動中だけ覚える(再起動するとリセット)。
//
// レイアウトの考え方:
//  1. 上部の見出し・下の警告欄は持たず、名前と警告メッセージはメーターの中(中心円の上)に出す
//  2. アナログは「半径 1 の円」で、弧・中心円・数値表示が実際に占める範囲(外接矩形)を求め、
//     その矩形が本体に最大で収まる半径を決める(弧の欠けている側の余白を無駄にしない)
//  3. 目盛り(静的)・進捗(値に追従)・針は別々に描き、値が変わっても目盛りは描き直さない
import QtQuick
import OpenCruise

WidgetBase {
    id: root

    // ---------------------------------------------------------------- 計測値の定義と単位
    readonly property string metric: WidgetRegistry.gaugeSpecs[config.metric] ? config.metric : "boost"
    readonly property var gauge: WidgetRegistry.gaugeSpecs[metric]
    readonly property var unitDef: {
        const list = gauge.units
        for (let i = 0; i < list.length; ++i) {
            if (list[i].id === config.unit) return list[i]
        }
        return list[0]
    }
    function toShown(base) { return Number(base) * unitDef.scale + (unitDef.offset || 0) }
    readonly property string unitText: unitDef.label
    readonly property int decimals: unitDef.dec
    readonly property real labelDiv: unitDef.labelDiv || 1        // 目盛りの数字を割る値(回転数の ×1000 など)
    readonly property bool warnBelow: gauge.warnBelow === true    // true なら「警告値以下」で警告

    // ---------------------------------------------------------------- 設定(表示単位に換算済み)
    readonly property string style: config.style === "analog" || config.style === "digital" ? config.style : "both"
    // 以前の「スポーツ」(sport)・「バンド」(band)は廃止し、マーカーとして扱う
    readonly property string dialStyle: ["minimal", "marker", "retro", "neon", "ring"].concat(altLooks).indexOf(config.dialStyle) >= 0 ? config.dialStyle
                                        : (config.dialStyle === "sport" || config.dialStyle === "band" ? "marker" : "classic")
    // 円形ではない見た目(GaugeAltView が描く)
    readonly property var altLooks: ["trend", "center", "shift", "tank", "histogram"]
    readonly property bool altLook: altLooks.indexOf(dialStyle) >= 0
    // マーカー・リングは針を出さず、数値を中央に大きく出す(表示方式が「アナログ」でも数値は出す)
    readonly property bool needleless: dialStyle === "ring" || dialStyle === "marker"
    readonly property bool showReadout: style === "both" || (style === "analog" && needleless)
    // レトロは明るい文字盤なので、文字盤の上の文字・目盛りは濃い色にする
    readonly property bool lightFace: dialStyle === "retro"
    readonly property color faceColor: Theme.night ? "#e6dcc4" : "#f3ead6"
    // 黒い文字盤(実車のメーターのように、昼の配色でも黒地に白い目盛り)。クラシックの既定。config.dialFace が "panel" なら
    // 文字盤は塗らず、パネルの色のまま(昼は白、夜は黒)
    readonly property bool blackFace: dialStyle === "classic" && style !== "digital" && config.dialFace !== "panel"
    // 文字盤の上の警告・注意・アクセントの色。黒い文字盤では、昼の配色の濃い色だと沈むので、夜の配色と同じ明るい色にする
    readonly property color dialError: blackFace ? "#ff5c5c" : Theme.error
    readonly property color dialWarn: blackFace ? "#ffb74d" : Theme.warn
    readonly property color dialAccent: blackFace ? Theme.mix(Theme.accent, "#ffffff", 0.3 * (1 - Theme.nightLevel)) : Theme.accent
    readonly property color dialAlert: warning ? dialError : dialWarn
    readonly property color dialFg: lightFace ? "#1f1c17" : blackFace ? "#f4f5f7" : Theme.textPrimary
    readonly property color dialFgDim: lightFace ? "#6d6352" : blackFace ? "#a9afb9" : Theme.textSecondary
    readonly property color dialLine: lightFace ? "#b7aa90" : blackFace ? "#4a4f58" : Theme.panelBorder
    readonly property real minV: toShown(config.min)
    readonly property real maxV: Math.max(toShown(config.max), minV + 0.1)
    // 警告・注意は AlertRules(設定 > 車両 > 警告・注意)のルールが決める。このメーターは、同じ計測値のルールの範囲(目盛りの帯)と
    // 状態(色・点滅・帯のメッセージ・警告音の消音)を出すだけ。config.showAlerts が false なら出さない
    readonly property bool alertsShown: config.showAlerts !== false
    // 今出ている、いちばん高い段階のルール(無ければ null)
    readonly property var activeRule: alertsShown ? AlertRules.activeRuleFor(metric) : null
    // 今、下の帯にメッセージを出すか(ルールごとの「メーターにメッセージを出す」に従う)
    readonly property bool bannerShown: activeRule !== null && activeRule.banner !== false
    readonly property string bannerText: activeRule ? activeRule.message : ""
    readonly property bool showIcon: config.showIcon !== false
    readonly property real startAngle: Math.max(-180, Math.min(-90, config.startAngle === undefined ? -135 : Number(config.startAngle)))
    readonly property real endAngle: Math.max(90, Math.min(180, config.endAngle === undefined ? 135 : Number(config.endAngle)))
    readonly property real sweepAngle: endAngle - startAngle
    readonly property bool autoLabelPosition: config.autoLabelPosition !== false
    readonly property bool needleTail: config.needleTail === true
    // 針の反対側の出っ張り: 長さ(半径に対する %)、先の幅(針の根元の幅に対する %)、色("same" か未設定なら針と同じ)
    readonly property real tailLength: Math.max(5, Math.min(60, Number(config.tailLength) || 22)) / 100
    readonly property real tailWidth: Math.max(20, Math.min(200, Number(config.tailWidth) || 64)) / 100
    // 色の設定は、ダークテーマ用(config[key])とホワイトテーマ用(config[key + "Light"]。空ならダーク用と同じ)を持てる
    function themedValue(key) {
        const light = config[key + "Light"]
        return !Theme.night && light !== undefined && light !== "" ? light : config[key]
    }
    readonly property bool tailOwnColor: themedValue("tailColor") !== undefined && themedValue("tailColor") !== "same"
    readonly property color tailColor: configuredColor("tailColor", needleColor)
    readonly property real hubSize: Math.max(0.08, Math.min(0.5, (config.hubSize || 34) / 100))   // 直径 / 半径
    // 針の色。針の無いマーカーは三角の印、リングは帯(警告・注意の範囲以外)にこの色を使う
    // "auto"(既定)なら、針は実車と同じ赤、針の無い種類(マーカー・リング)はテーマの色(赤い印・帯は警告に見えるため)
    readonly property color needleColor: configuredColor("needleColor", needleless ? Theme.accent : "#f44336")
    // マーカーの 0 から印までの線の色(警告・注意の範囲以外)
    readonly property color markerLineColor: configuredColor("lineColor", Theme.accent)
    readonly property color hubColor: configuredColor("hubColor", "#3a3d44")
    // 色に「パネル」を選んだ部品(針・出っ張り・マーカーの印と線・リングの帯)は、背景に溶けないよう縁取りする
    // (中心円はもともと縁取りがある)。出っ張りの縁は、中心円の縁と同じ暗い色(dialLine)
    readonly property bool needleOutline: themedValue("needleColor") === "panel"
    readonly property bool tailOutline: tailOwnColor ? themedValue("tailColor") === "panel" : needleOutline
    readonly property bool lineOutline: themedValue("lineColor") === "panel"
    readonly property color outlineColor: dialFgDim
    // 警告中: 針・出っ張り・中心円を赤にする。塗りは 3 つとも同じ赤、縁(出っ張り・中心円)も同じ暗い赤にそろえる
    // (注意中は針・中心円の色を変えず、目盛りの外側の注意の帯を光らせて知らせる)
    readonly property color warnFill: Theme.error
    readonly property color warnEdge: Theme.mix(Theme.error, "#000000", 0.35)

    function configuredColor(key, fallback) {
        const value = String(themedValue(key) || "")
        if (value === "theme") return Theme.accent
        if (value === "panel") return Theme.panel
        return /^#[0-9a-f]{6}$/i.test(value) ? Qt.color(value) : fallback
    }

    // ---------------------------------------------------------------- 値
    // データ元: 車両信号(VIN / SEN ノード)の計測値は VehicleSignals(ECU と両方にある項目は、設定の選び方でどちらか)、
    // ECU だけの計測値は ecu(EcuData)
    readonly property string ecuId: gauge.ecu || ""
    readonly property real sourceValue: {
        if (ecuId !== "") { ecu.revision; const v = ecu.value(ecuId); return isNaN(v) ? 0 : v }
        const v = VehicleSignals.value(metric)
        return isNaN(v) ? 0 : v
    }
    readonly property real rawValue: toShown(sourceValue)
    // データ源があるか(無いときは「データなし」: 針は最小値で止め、数値は「--」、警告・ピーク表示は出さない)
    // ECU の計測値は、その項目の値が来ているか(このECUで出ない項目(FF)は「データなし」)
    readonly property bool hasData: ecuId !== "" ? (ecu.revision, ecu.has(ecuId)) : VehicleSignals.has(metric)
    // 今の値がダミーか(右上の「モック」)
    readonly property bool mockData: ecuId !== "" ? ecu.linkState === "mock" : VehicleSignals.isMock(metric)
    onHasDataChanged: {
        if (hasData) resetPeak(); else peak = NaN
        // データが来た: オープニング(起動画面がまだ出ていれば、消えてから)
        if (hasData && widgetId !== "") {
            if (typeof boot !== "undefined" && !boot.released) openingStartup = true
            else startOpening()
        } else if (!hasData) {
            openingAnim.stop()
        }
    }
    // 針・数値は滑らかに追従させる
    // なめらかにするのは基本単位の値(換算前)。単位を変えたときは、換算した値がすぐに出る(途中の値を経由しない)
    // 見えていない間は針・数値を動かさない(描き直しを止める)。警告の判定・最大値は rawValue で続ける。
    // 見えるようになったら、今の値へ寄せる
    // 更新の遅いデータ(エンジン ECU は約 5Hz)でも針がカクカクしないよう、追従にかける時間を「値が変わる間隔」に合わせる:
    //   - 間隔は値が変わるたびに測り、ならす(updateMs)。速いデータ(VIN / SEN、ダミー)は従来どおり 120ms
    //   - 遅いデータは、次の値が来るのと同じころに着くように動かす(間隔の 1.15 倍、最大 340ms。着いて止まる間を作らない)。
    //     動き始めが速い曲線(OutSine)なので、間隔の半分の時間で約 7 割進み、反応の遅れは小さい
    //     (先読み・移動平均で値をずらす方法は使わない。針は常に届いた実際の値へ向かい、行き過ぎない)
    readonly property real liveBase: hasData ? sourceValue : (config.min !== undefined ? Number(config.min) : 0)
    property real smoothBase: liveBase
    property real updateMs: 100          // 値が変わる間隔(ならした値)
    property double lastChangeAt: 0
    readonly property int followMs: updateMs <= 120 ? 120 : Math.min(340, Math.round(updateMs * 1.15))
    onLiveBaseChanged: {
        const now = Date.now()
        const dt = now - lastChangeAt
        lastChangeAt = now
        // 止まっていた後(1 秒以上)の変化は数えない。急に速くなったときはすぐ合わせ、遅くなるときはゆっくり合わせる
        if (dt > 0 && dt < 1000) updateMs = dt < updateMs ? updateMs * 0.5 + dt * 0.5 : updateMs * 0.8 + dt * 0.2
        if (onScreen) smoothBase = liveBase
    }
    onOnScreenChanged: if (onScreen) smoothBase = liveBase
    // なめらか表示を使うか: メーターごとの設定 config.smoothing(既定オン)。設定の「針のなめらか表示」の上書き
    // (appSettings.gaugeSmoothingOverride: 1 = すべてオン / 2 = すべてオフ)があればそちら。
    // オフのときは、届いた値をそのまま出す(針は値が来るたびに飛ぶが、遅れはまったく無い)
    readonly property bool smoothingOn: {
        const ov = typeof appSettings !== "undefined" && appSettings ? appSettings.gaugeSmoothingOverride : 0
        return ov === 1 ? true : ov === 2 ? false : config.smoothing !== false
    }
    Behavior on smoothBase {
        enabled: root.smoothingOn
        NumberAnimation { duration: root.followMs; easing.type: root.followMs > 120 ? Easing.OutSine : Easing.OutQuad }
    }
    readonly property real shown: toShown(openingActive ? openingBase : (openingHold ? openingStartBase : smoothBase))

    // ---------------------------------------------------------------- オープニング(針を左端 → 右端 → 今の値へ振る)
    // 設定 config.openingSweep(既定オン)。行うのは:
    //  - アプリの起動時: データがもう来ていれば、注意事項が終わってメイン画面へ移ってから
    //  - データが無かったとき: データが来たときに(来るたび)
    // あとから置いたウィジェットや、設定画面のプレビュー(widgetId が空)では行わない。
    // 警告・注意・ピークの判定は rawValue で続けるので、オープニング中の針の位置には影響されない
    readonly property bool openingOn: config.openingSweep !== false
    property bool openingStartup: false   // 起動画面が消えるのを待っている(起動時にデータがあったとき)
    property real openingPhase: 0         // 0 → 1: 左端(最小) → 右端(最大)、1 → 2: 右端 → 今の値
    readonly property bool openingActive: openingAnim.running
    readonly property real openingMinBase: config.min !== undefined ? Number(config.min) : gauge.limitMin
    readonly property real openingMaxBase: config.max !== undefined ? Number(config.max) : gauge.limitMax
    // 振り始めの位置: メーターの左端(最小値)。今の値からではなく、ここから右端(最大値)まで振る
    readonly property real openingStartBase: openingMinBase
    // 起動画面が消えるのを待っている間は、今の値ではなく振り始めの位置に置いておく(消えた直後に今の値が見えてから
    // 0 へ飛ぶ、ということが無いように)
    readonly property bool openingHold: openingStartup && openingOn && widgetId !== "" && hasData
    readonly property real openingBase: {
        const ease = (t) => t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2
        if (openingPhase <= 1) return openingStartBase + (openingMaxBase - openingStartBase) * ease(openingPhase)
        return openingMaxBase + (smoothBase - openingMaxBase) * ease(openingPhase - 1)
    }
    function startOpening() {
        openingStartup = false
        if (!openingOn || widgetId === "" || !hasData) return
        openingPhase = 0
        openingAnim.restart()
    }
    SequentialAnimation {
        id: openingAnim
        NumberAnimation { target: root; property: "openingPhase"; from: 0; to: 1; duration: 750; easing.type: Easing.Linear }
        PauseAnimation { duration: 120 }
        NumberAnimation { target: root; property: "openingPhase"; from: 1; to: 2; duration: 650; easing.type: Easing.Linear }
    }
    // 起動画面が消えたら(少し待って、フェードアウトの後に)
    Timer {
        id: openingDelay
        interval: 450
        onTriggered: root.startOpening()
    }
    Connections {
        target: typeof boot !== "undefined" ? boot : null
        enabled: root.openingStartup
        function onReleasedChanged() { if (boot.released) openingDelay.restart() }
    }

    function frac(v) { return Math.max(0, Math.min(1, (v - minV) / (maxV - minV))) }
    // 進捗の起点(0。範囲外なら近い端。ターボ圧の負圧は 0 から左へ伸びる)
    readonly property real originV: Math.max(minV, Math.min(maxV, 0))

    // ---------------------------------------------------------------- 目盛りの分割(0 をまたぐ計測値。ターボ圧の負圧・正圧など)
    // config.splitScale がオンなら、開始角〜0 の位置(config.zeroAngle)をマイナス側、0 の位置〜終了角をプラス側として、
    // それぞれ別の縮尺で描く。大目盛りの間隔(negStep / posStep。基本単位。0 か未設定なら自動)と、
    // 大目盛りの間の細かい目盛りの数(negSub / posSub。0 か未設定なら種類ごとの既定)も、側ごとに決められる。
    // 数字の大きさも側ごとに変えられる: negFont / posFont(0 付近の大きさ、%)と、negFontEnd / posFontEnd
    // (目盛りの端での大きさ。0 付近の大きさに対する %。100 なら一定、大きくすると端へ向けてだんだん大きくなる)。
    // デジタルの横バーは分けない(直線のまま)
    readonly property bool crossesZero: minV < 0 && maxV > 0
    readonly property bool splitScale: config.splitScale === true && crossesZero
    readonly property real linearZeroAngle: startAngle + frac(0) * sweepAngle
    readonly property real zeroAngle: {
        if (!splitScale) return linearZeroAngle
        const z = Number(config.zeroAngle)
        const v = config.zeroAngle === undefined || !isFinite(z) ? linearZeroAngle : z
        return Math.max(startAngle + 10, Math.min(endAngle - 10, v))
    }
    readonly property real negStepShown: Number(config.negStep) > 0 ? Number(config.negStep) * unitDef.scale : 0
    readonly property real posStepShown: Number(config.posStep) > 0 ? Number(config.posStep) * unitDef.scale : 0
    readonly property int negSub: Math.max(0, Math.min(10, Math.round(Number(config.negSub) || 0)))
    readonly property int posSub: Math.max(0, Math.min(10, Math.round(Number(config.posSub) || 0)))
    // 分けないときの目盛り(すべてのメーター): 大目盛りの間隔(majorStep。基本単位。0 か未設定なら自動)と、
    // 大目盛りの間を何等分するか(minorSub。0 か未設定なら種類ごとの既定)
    readonly property real majorStepShown: Number(config.majorStep) > 0 ? Number(config.majorStep) * unitDef.scale : 0
    readonly property int minorSub: Math.max(0, Math.min(10, Math.round(Number(config.minorSub) || 0)))
    function pct(key) { const v = Number(config[key]); return v > 0 ? Math.max(0.3, Math.min(3, v / 100)) : 1 }
    readonly property real negFont: splitScale ? pct("negFont") : 1
    readonly property real negFontEnd: splitScale ? pct("negFontEnd") : 1
    readonly property real posFont: splitScale ? pct("posFont") : 1
    readonly property real posFontEnd: splitScale ? pct("posFontEnd") : 1
    // 目盛りの数字の大きさの倍率(値 v の位置)。0 から端へ向けて、0 付近の大きさ → 端の大きさへ変わる
    function labelScaleAt(v) {
        if (!splitScale) return 1
        if (Math.abs(v) < 1e-9) return (negFont + posFont) / 2
        return v < 0 ? negFont * (1 + (negFontEnd - 1) * Math.min(1, v / minV))
                     : posFont * (1 + (posFontEnd - 1) * Math.min(1, v / maxV))
    }
    // ---- 警告・注意の範囲(表示単位。目盛りの範囲 [minV, maxV] に切り詰めたもの) ----
    // AlertRules のルールの範囲(以上・以下・範囲外・範囲内。いくつあってもよい)を、警告・注意ごとに区間の並びにする。
    // 注意の区間からは警告の区間を除く(重なっているところは警告)
    function clipZones(list) {
        // 表示単位にして目盛りの範囲に切り詰め、重なり・接している区間をまとめる
        const out = []
        for (const z of list.map(z => ({ lo: z.lo === -Infinity ? minV : Math.max(minV, toShown(z.lo)),
                                         hi: z.hi === Infinity ? maxV : Math.min(maxV, toShown(z.hi)) }))
                            .filter(z => z.hi > z.lo).sort((a, b) => a.lo - b.lo)) {
            const last = out[out.length - 1]
            if (last && z.lo <= last.hi) last.hi = Math.max(last.hi, z.hi)
            else out.push({ lo: z.lo, hi: z.hi })
        }
        return out
    }
    function subtractZones(list, cut) {
        let out = list
        for (const c of cut) {
            const next = []
            for (const z of out) {
                if (c.hi <= z.lo || c.lo >= z.hi) { next.push(z); continue }
                if (c.lo > z.lo) next.push({ lo: z.lo, hi: c.lo })
                if (c.hi < z.hi) next.push({ lo: c.hi, hi: z.hi })
            }
            out = next
        }
        return out
    }
    readonly property var ruleZones: { AlertRules.revision; return alertsShown ? AlertRules.zonesFor(metric) : [] }
    readonly property var warnZones: clipZones(ruleZones.filter(z => z.level === "warn"))
    readonly property var cautionZones: subtractZones(clipZones(ruleZones.filter(z => z.level === "caution")), warnZones)
    readonly property bool hasWarnZone: warnZones.length > 0
    readonly property bool hasCautionZone: cautionZones.length > 0
    function inZones(list, v) {
        for (const z of list) if (v >= z.lo - 1e-9 && v <= z.hi + 1e-9) return true
        return false
    }
    function inZone(v) { return inZones(warnZones, v) }
    function inCaution(v) { return !inZone(v) && inZones(cautionZones, v) }
    // 値 v の位置の色(警告ゾーン = 赤 / 注意ゾーン = 黄 / それ以外 = fallback)
    function zoneColorAt(v, fallback) { return inZone(v) ? dialError : (inCaution(v) ? dialWarn : fallback) }
    // 色の切れ目(区間の端)
    readonly property var zoneEdges: {
        const e = []
        for (const z of warnZones.concat(cautionZones)) e.push(z.lo, z.hi)
        return e
    }
    // 目盛りを描き直す合図に使う、範囲の文字列
    readonly property string zoneKey: JSON.stringify([warnZones, cautionZones])
    // 「-0.00」を出さない数値整形
    function fmt(v, dec) {
        const half = 0.5 * Math.pow(10, -dec)
        return (Math.abs(v) < half ? 0 : v).toFixed(dec)
    }

    // ---------------------------------------------------------------- 警告・注意の状態(AlertRules が判定する)
    // 判定(ヒステリシス・エンジン始動後だけ・続いたら など)は AlertRules。ここは出ているかを読むだけ
    readonly property bool warning: activeRule !== null && activeRule.level === "warn"
    readonly property bool caution: activeRule !== null && activeRule.level === "caution"
    // 画面の状態: 警告(赤)が注意(黄)より優先
    readonly property bool cautionShown: caution && !warning
    readonly property bool alerting: warning || caution
    readonly property color alertColor: warning ? Theme.error : Theme.warn
    onRawValueChanged: updatePeak()
    Component.onCompleted: {
        smoothBase = liveBase   // 宣言の束縛を外す。以後は onLiveBaseChanged / onOnScreenChanged で更新する(見えていない間は止める)
        // 起動時(起動画面が出ている間に作られた)で、データがもう来ていれば、起動画面が消えてからオープニング
        // (この時点では widgetId がまだ入っていないことがあるので、始めるときに判定する)
        if (typeof boot !== "undefined" && !boot.released && hasData) openingStartup = true
    }

    // 警告音が鳴っている間は背景が赤く点滅するので、数値は白にして読みやすくする
    // (ライトテーマは背景が明るいので白にせず、ふだんの文字色(黒)のまま)
    readonly property color valueColor: beeping ? (Theme.nightLevel > 0.5 ? "#ffffff" : Theme.textPrimary)
                                                : (alerting ? alertColor : Theme.textPrimary)
    // 文字盤の上の数値の色(レトロは明るい文字盤なので、点滅中も警告色)
    readonly property color dialValueColor: lightFace || blackFace ? (alerting ? dialAlert : dialFg) : valueColor

    // ---------------------------------------------------------------- ピーク(最大・最小)
    readonly property string peakMode: config.peakMode === "min" || config.peakMode === "off" ? config.peakMode : "max"
    property real peak: NaN
    function updatePeak() {
        if (!hasData) return
        if (isNaN(peak)) peak = rawValue
        else if (peakMode === "min" ? rawValue < peak : rawValue > peak) peak = rawValue
    }
    function resetPeak() { peak = rawValue }
    // タップでのリセット。同じ種類のメーター(全ページ・Android Auto 画面)もまとめてリセットする
    function resetPeakLinked() {
        resetPeak()
        if (widgetId !== "") WarningAlarm.resetPeak(groupName(), widgetId)
    }
    Connections {
        target: WarningAlarm
        function onPeakResetRequested(group, sourceKey) {
            if (root.widgetId !== "" && group === root.groupName() && sourceKey !== root.widgetId) root.resetPeak()
        }
    }
    readonly property bool peakShown: hasData && peakMode !== "off" && !isNaN(peak)

    // ピークの小さな表示(数値の上に置く)。タップでリセット
    component PeakLabel: Item {
        id: pl
        property real px: 12
        property int align: Text.AlignHCenter
        property color textColor: Theme.textSecondary
        // true: 「MAX ↻」の下に値を置く縦 2 段(横に広がらない。単位はすぐ上にあるので省く)
        property bool stacked: false
        visible: root.peakShown
        height: stacked ? Math.ceil(px * 0.75 * 1.25 + px * 1.2) : Math.ceil(px * 1.35)
        readonly property Item area: stacked ? plCol : plRow
        Column {
            id: plCol
            visible: pl.stacked
            x: (pl.width - width) / 2
            opacity: plMouse.pressed ? 0.5 : 0.9
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Math.round(pl.px * 0.2)
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    font.family: Theme.fontFamily
                    font.bold: true
                    font.pixelSize: Math.round(pl.px * 0.75)
                    color: pl.textColor
                    text: root.peakMode === "min" ? "MIN" : "MAX"
                }
                MaterialIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: "restart_alt"
                    size: Math.round(pl.px * 0.85)
                    color: pl.textColor
                }
            }
            NumberText {
                anchors.horizontalCenter: parent.horizontalCenter
                height: Math.round(pl.px * 1.2)
                verticalAlignment: Text.AlignVCenter
                bold: true
                italic: Theme.numberItalic
                pixelSize: Math.round(pl.px)
                color: root.zoneColorAt(root.peak, pl.textColor)
                text: isNaN(root.peak) ? "" : root.fmt(root.peak, root.decimals)
            }
        }
        Row {
            id: plRow
            visible: !pl.stacked
            anchors.verticalCenter: parent.verticalCenter
            x: pl.align === Text.AlignRight ? pl.width - width : (pl.align === Text.AlignLeft ? 0 : (pl.width - width) / 2)
            spacing: Math.round(pl.px * 0.3)
            opacity: plMouse.pressed ? 0.5 : 0.9
            Text {
                anchors.baseline: plValue.baseline
                font.family: Theme.fontFamily
                font.bold: true
                font.pixelSize: Math.round(pl.px * 0.75)
                color: pl.textColor
                text: root.peakMode === "min" ? "MIN" : "MAX"
            }
            NumberText {
                id: plValue
                bold: true
                italic: Theme.numberItalic
                pixelSize: Math.round(pl.px)
                color: root.zoneColorAt(root.peak, pl.textColor)
                text: isNaN(root.peak) ? "" : root.fmt(root.peak, root.decimals)
            }
            Text {
                anchors.baseline: plValue.baseline
                font.family: Theme.fontFamily
                font.pixelSize: Math.round(pl.px * 0.75)
                color: pl.textColor
                text: root.unitText
            }
            MaterialIcon {
                anchors.verticalCenter: parent.verticalCenter
                name: "restart_alt"
                size: Math.round(pl.px * 1.05)
                color: pl.textColor
            }
        }
        MouseArea {
            id: plMouse
            // 小さくても押しやすいよう、文字より広めに受ける
            x: pl.area.x - pl.px; y: -pl.px * 0.5
            width: pl.area.width + pl.px * 2; height: pl.height + pl.px
            onClicked: root.resetPeakLinked()
        }
    }
    onPeakModeChanged: resetPeak()
    onUnitDefChanged: resetPeak()

    // 点滅(警告中だけ動かす)
    readonly property real blink: blinkEffect.value
    WidgetBlinkEffect {
        id: blinkEffect
        active: root.alerting && !root.lifting && root.onScreen   // 点滅は表示だけ(警告・注意そのものは続く)
        periodSeconds: Number(root.config.blinkInterval) || 0.76
        smooth: root.config.blinkSmooth !== false
    }

    // ---------------------------------------------------------------- 警告音の消音・操作のリンク
    // 警告音・ポップアップ通知は AlertRules が出す(メーターが無くても出る)。メーターは、鳴っている間に
    // 赤く点滅して「タップで消音」を出し、タップで消音するだけ
    // 操作(最大値のリセット)をリンクする範囲: 同じ計測値のメーター
    // (作られた直後でも使うので、束縛の評価順に左右されないよう関数でも求められるようにする)
    function groupName() { return "gauge:" + ((config && config.metric) || "") }
    readonly property string linkGroup: groupName()
    // 警告音つきの警告中(配置されているウィジェットだけ。プレビューは widgetId が空)
    readonly property bool alarming: alertsShown && widgetId !== "" && AlertRules.alarmingFor(metric)
    // 今ビープが鳴っているか / 鳴っていたがタップで止めたか
    readonly property bool beeping: alarming && AlertRules.beepingFor(metric)
    readonly property bool silenced: alarming && !beeping
    onTapped: if (beeping) AlertRules.acknowledgeFor(metric)

    // ---------------------------------------------------------------- 寸法
    readonly property real m: root.innerMargin
    // 小型表示(短辺 2 マス以下、2×2 など)。目盛りは普通のサイズと同じ。名前と数値の枠を少し大きめにし、デジタルの両端の値は省く
    readonly property bool compact: Math.min(gridW, gridH) <= 2

    // ---------------------------------------------------------------- メーター内の名前(上部の見出しの代わり)
    // アイコン+名前。警告中はアイコンが警告マークになり点滅する。警告メッセージは下の帯をメーターに重ねて出す
    readonly property bool labelVisible: titleVisible
    readonly property string labelIcon: alerting ? "warning" : gauge.icon
    readonly property string labelText: titleText(gauge.title)
    readonly property color labelColor: alerting ? alertColor : Theme.textSecondary
    readonly property real labelOpacity: 1

    // 警告音が鳴っている間: メーター全体を赤く点滅させる(中身より下に敷く)
    Rectangle {
        z: -1
        anchors.fill: parent
        radius: Theme.radius + 6
        // 注意中(警告ではない)は、メーター全体をうっすら黄色にする
        color: root.cautionShown && !root.alarming ? Theme.warn : Theme.error
        visible: opacity > 0
        opacity: root.beeping ? 0.12 + 0.26 * (1 - root.blink) / 0.65 : (root.silenced ? 0.1 : (root.cautionShown ? 0.12 : 0))
    }

    // データの状態の表示(右上): ダミーデータ中は「モック」、データ源が無いときは「データなし」
    Rectangle {
        id: mockTag
        z: 2
        // 実際の通信のデータなら出さない(ダミーのときと、データが無いときだけ)
        visible: !root.hasData || root.mockData
        anchors { top: parent.top; right: parent.right; topMargin: root.m * 0.7; rightMargin: root.m }
        width: mockText.implicitWidth + 14
        height: mockText.implicitHeight + 4
        radius: height / 2
        color: "transparent"
        border.color: root.hasData ? Theme.warn : Theme.textSecondary
        Text {
            id: mockText
            anchors.centerIn: parent
            font.family: Theme.fontFamily
            font.pixelSize: Math.round(root.titleFontSize * (root.compact ? 0.65 : 0.75))
            text: root.hasData ? "モック" : "データなし"
            color: root.hasData ? Theme.warn : Theme.textSecondary
        }
    }

    // ================================================================ 本体
    Item {
        id: body
        anchors { fill: parent; margins: root.m }

        // ============================================================ 円形ではない見た目(GaugeAltView)
        Loader {
            anchors.fill: parent
            active: root.altLook
            visible: active
            sourceComponent: GaugeAltView { gw: root }
        }

        // ============================================================ アナログ
        Item {
            id: dial
            visible: root.style !== "digital" && !root.altLook

            // ---- 半径 1 の円で考えた配置(中心が原点、0° が真上・時計回り) ----
            // 数値表示の枠。auto のときは弧の空き(開始と終了の間)の方向へ置き、中心円とは重ならないようにする
            readonly property var readout: {
                // 数値を大きく見せるため広めに取る(小型表示は少し縦に広げる)
                // ピーク表示があるときは、枠の上端にピーク表示の 1 行(peakH)を足し、その分だけ中心から離す
                // (数値の大きさは変えない。ピーク表示は針の反対側の出っ張りの先より外になる)
                const ph = dial.peakH
                // リング: 針が無いので、中央に大きく置く
                if (root.needleless) {
                    // 半円など弧が短いときは、上の名前と重ならないよう少し小さくする
                    const rw = 1.05, rh = (root.compact ? 0.78 : 0.7) * (root.sweepAngle <= 200 ? 0.8 : 1) + ph
                    // マーカーは名前とのあいだを空けるため少し下げる(弧の短い半円などは、下がりすぎないよう控えめ)
                    const ry = root.dialStyle === "marker" ? (root.sweepAngle <= 200 ? 0.12 : 0.18) : 0.08
                    return { x: -rw / 2, y: ry - rh / 2, w: rw, h: rh }
                }
                const w = 0.72, h = (root.compact ? 0.56 : 0.5) + ph
                const hubClear = root.hubSize / 2 + 0.05
                let cx = 0, cy = 0.52 + ph / 2
                if (root.autoLabelPosition) {
                    const g = ((root.startAngle + root.endAngle) / 2 + 180) * Math.PI / 180
                    const rr = ((360 - root.sweepAngle) >= 60 ? 0.56 : 0.5) + ph / 2
                    cx = Math.sin(g) * rr
                    cy = -Math.cos(g) * rr
                }
                if (cy - h / 2 < hubClear) cy = hubClear + h / 2
                return { x: cx - w / 2, y: cy - h / 2, w: w, h: h }
            }
            // 数値の上のピーク表示の高さ(半径比)。アナログ+デジタルでピーク表示があるときだけ
            readonly property real peakH: root.peakShown && root.showReadout ? 0.12 : 0
            // アナログのみのときの単位表示(中心円の下)
            readonly property real unitY: root.hubSize / 2 + 0.16
            // アナログのみのときのピーク表示の中心(数値の枠の真ん中。単位の下に食い込まないようにする)
            readonly property real peakCy: Math.max(readout.y + readout.h / 2, unitY + 0.18)
            readonly property string scaleUnitText: root.labelDiv > 1 ? "×" + root.labelDiv + " " + root.unitText : root.unitText

            // 弧・中心円・数値表示が占める範囲
            readonly property var bounds: {
                const xs = [], ys = []
                const add = (deg, r) => {
                    const a = deg * Math.PI / 180
                    xs.push(Math.sin(a) * r); ys.push(-Math.cos(a) * r)
                }
                add(root.startAngle, 1)
                add(root.endAngle, 1)
                for (let d = -180; d <= 180; d += 90) {
                    // レトロは丸い文字盤を描くので、弧の範囲に関係なく円がまるごと収まるようにする
                    if (root.dialStyle === "retro" || root.blackFace || (d >= root.startAngle && d <= root.endAngle)) add(d, 1)
                }
                const hr = root.hubSize / 2
                xs.push(-hr, hr); ys.push(-hr, hr)
                if (root.showReadout) {
                    xs.push(readout.x, readout.x + readout.w)
                    ys.push(readout.y, readout.y + readout.h)
                } else {
                    // 単位と、ピーク表示(ある場合。数値を出すときと同じ場所)まで
                    ys.push(unitY + 0.07)
                    if (root.peakShown) {
                        xs.push(readout.x, readout.x + readout.w)
                        ys.push(peakCy - 0.11, peakCy + 0.11)
                    }
                }
                const pad = 0.02
                return { minX: Math.min(...xs) - pad, maxX: Math.max(...xs) + pad,
                         minY: Math.min(...ys) - pad, maxY: Math.max(...ys) + pad }
            }

            // ---- 実寸(px) ----
            // 半径(px)。QML のプロパティ名は小文字始まりが必須なので rpx とする
            readonly property real rpx: Math.max(1, Math.min(body.width / (bounds.maxX - bounds.minX),
                                                             body.height / (bounds.maxY - bounds.minY)))
            readonly property real cx: -bounds.minX * rpx
            readonly property real cy: -bounds.minY * rpx
            width: (bounds.maxX - bounds.minX) * rpx
            height: (bounds.maxY - bounds.minY) * rpx
            anchors.centerIn: parent

            // メーターの種類ごとの寸法(半径に対する比)
            // どの種類も、数字は内側の細い円(ringR)の外側、目盛りはさらに外側に置く
            // マーカー: クラシックの並びを少し内側へ(外周 0.93 の線の上を三角の印が動く)
            // レトロ: クラシックと同じ並び(文字盤の円の内側) / ネオン: 細い光の線と、短い大目盛りだけ /
            // リング: 太めのリング(0.84〜0.96)。目盛りは描かず、両端の値だけ内側に出す
            readonly property var dims: root.dialStyle === "retro"
                ? { trackR: 0.93, trackW: 0.02, majorIn: 0.76, minorIn: 0.82, tickOut: 0.88, labelR: 0.645,
                    majorW: 0.028, minorW: 0.012, sub: 5, labelPx: 0.13, needleTip: 0.86, ringR: 0.5, zoneR: 0.905 }
                : root.dialStyle === "neon"
                ? { trackR: 0.93, trackW: 0.022, majorIn: 0.83, minorIn: 0.85, tickOut: 0.87, labelR: 0.7,
                    majorW: 0.018, minorW: 0.008, sub: 2, labelPx: 0.12, needleTip: 0.86, ringR: 0.5, zoneR: 0.905 }
                : root.dialStyle === "ring"
                ? { trackR: 0.9, trackW: 0.12, majorIn: 0.9, minorIn: 0.9, tickOut: 0.9, labelR: 0.72,
                    majorW: 0, minorW: 0, sub: 1, labelPx: 0.12, needleTip: 0.86, ringR: 0.5, zoneR: 0.905 }
                : root.dialStyle === "marker"
                ? { trackR: 0.93, trackW: 0.02, majorIn: 0.74, minorIn: 0.79, tickOut: 0.84, labelR: 0.625,
                    majorW: 0.026, minorW: 0.011, sub: 5, labelPx: 0.12, needleTip: 0.86, ringR: 0.5, zoneR: 0.905 }
                : (root.dialStyle === "minimal"
                   ? { trackR: 0.95, trackW: 0.03, majorIn: 0.83, minorIn: 0.86, tickOut: 0.89, labelR: 0.685,
                       majorW: 0.02, minorW: 0.01, sub: 2, labelPx: 0.13, needleTip: 0.86, ringR: 0.5, zoneR: 0.905 }
                   : { trackR: 0.985, trackW: 0.012, majorIn: 0.8, minorIn: 0.865, tickOut: 0.925, labelR: 0.66,
                       majorW: 0.03, minorW: 0.012, sub: 5, labelPx: 0.14, needleTip: 0.885, ringR: 0, zoneR: 0.952 })

            // 角度(度、0° が真上)→ Canvas の角度(ラジアン、0 が右)
            function rad(deg) { return (deg - 90) * Math.PI / 180 }
            // 値 → 角度。目盛りを分けているときは、0 の位置を境に別の縮尺
            function angOf(v) {
                if (!root.splitScale) return root.startAngle + root.frac(v) * root.sweepAngle
                v = Math.max(root.minV, Math.min(root.maxV, v))
                return v < 0 ? root.startAngle + (v - root.minV) / (0 - root.minV) * (root.zeroAngle - root.startAngle)
                             : root.zeroAngle + v / root.maxV * (root.endAngle - root.zeroAngle)
            }

            // ---- 目盛り・警告帯(設定・大きさ・配色が変わったときだけ描き直す) ----
            Canvas {
                id: face
                anchors.fill: parent
                renderStrategy: Canvas.Cooperative
                readonly property string key: [width, height, dial.cx, dial.cy, dial.rpx, root.minV, root.maxV, root.zoneKey,
                                               root.warnBelow, root.labelDiv, root.dialStyle, root.startAngle,
                                               root.endAngle, root.compact, Theme.panel, Theme.panelBorder, Theme.textSecondary,
                                               Theme.textPrimary, Theme.error, Theme.accent, Theme.numberFontFamily, root.faceColor,
                                               root.splitScale, root.zeroAngle, root.negStepShown, root.posStepShown,
                                               root.negSub, root.posSub, root.majorStepShown, root.minorSub, root.blackFace,
                                               root.negFont, root.negFontEnd,
                                               root.posFont, root.posFontEnd,
                                               Theme.warn].join("|")
                onKeyChanged: if (visible) root.paintCanvas(face)
                onVisibleChanged: if (visible) root.paintCanvas(face)

                // 大目盛りの間隔。1 / 2 / 5 × 10^n(と 0.25)から、数字が詰まりすぎない最小のものを選ぶ
                function niceStep(range, maxMajors) {
                    const c = []
                    for (let e = -2; e <= 5; ++e) {
                        const p = Math.pow(10, e)
                        c.push(p, 2 * p)
                        if (e === -1) c.push(0.25)
                        c.push(5 * p)
                    }
                    c.sort((a, b) => a - b)
                    for (let i = 0; i < c.length; ++i) {
                        if (range / c[i] <= maxMajors) return c[i]
                    }
                    return c[c.length - 1]
                }

                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    const R = dial.rpx, cx = dial.cx, cy = dial.cy, dm = dial.dims
                    if (R <= 1) return
                    const a0 = dial.rad(root.startAngle), a1 = dial.rad(root.endAngle)
                    const angV = (v) => dial.rad(dial.angOf(v))
                    const zoneColor = Qt.rgba(Theme.error.r, Theme.error.g, Theme.error.b, 0.35)
                    const cautionZoneColor = Qt.rgba(Theme.warn.r, Theme.warn.g, Theme.warn.b, 0.35)

                    if (root.dialStyle === "classic" || root.dialStyle === "retro" || root.dialStyle === "marker") {
                        if (root.dialStyle === "retro") {
                            // レトロ: クリーム色の文字盤(描ける範囲で切れる)と、外側の縁
                            ctx.fillStyle = root.faceColor
                            ctx.beginPath()
                            ctx.arc(cx, cy, R * 0.99, 0, Math.PI * 2)
                            ctx.fill()
                            ctx.lineWidth = R * 0.025
                            ctx.strokeStyle = "#8c826f"
                            ctx.beginPath()
                            ctx.arc(cx, cy, R * 0.99, 0, Math.PI * 2)
                            ctx.stroke()
                        }
                        if (root.blackFace) {
                            // 黒い文字盤(中央がわずかに明るい)と、金属の縁
                            const g = ctx.createRadialGradient(cx, cy, 0, cx, cy, R)
                            g.addColorStop(0, "#26292f")
                            g.addColorStop(0.75, "#17191d")
                            g.addColorStop(1, "#0e0f12")
                            ctx.fillStyle = g
                            ctx.beginPath()
                            ctx.arc(cx, cy, R * 0.99, 0, Math.PI * 2)
                            ctx.fill()
                            ctx.lineWidth = R * 0.03
                            ctx.strokeStyle = "#7d838d"
                            ctx.beginPath()
                            ctx.arc(cx, cy, R * 0.985, 0, Math.PI * 2)
                            ctx.stroke()
                        }
                        // 外周の細い線
                        ctx.lineCap = "butt"
                        ctx.lineWidth = R * dm.trackW
                        ctx.strokeStyle = root.dialLine
                        ctx.beginPath()
                        ctx.arc(cx, cy, R * dm.trackR, a0, a1)
                        ctx.stroke()
                        // 注意ゾーン: 目盛りの外側に黄色の帯 / 警告ゾーン: 赤い帯
                        if (root.hasCautionZone) {
                            ctx.lineWidth = R * 0.04
                            ctx.strokeStyle = root.dialWarn
                            for (const z of root.cautionZones) {
                                ctx.beginPath()
                                ctx.arc(cx, cy, R * dm.zoneR, angV(z.lo), angV(z.hi))
                                ctx.stroke()
                            }
                        }
                        if (root.hasWarnZone) {
                            ctx.lineWidth = R * 0.04
                            ctx.strokeStyle = root.dialError
                            for (const z of root.warnZones) {
                                ctx.beginPath()
                                ctx.arc(cx, cy, R * dm.zoneR, angV(z.lo), angV(z.hi))
                                ctx.stroke()
                            }
                        }
                    } else if (root.dialStyle === "neon") {
                        // ネオン: ごく薄い光の溝(警告ゾーンは薄い赤)
                        ctx.lineCap = "round"
                        ctx.lineWidth = R * dm.trackW
                        ctx.strokeStyle = Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14)
                        ctx.beginPath()
                        ctx.arc(cx, cy, R * dm.trackR, a0, a1)
                        ctx.stroke()
                        if (root.hasCautionZone) {
                            ctx.lineCap = "butt"
                            ctx.strokeStyle = Qt.rgba(Theme.warn.r, Theme.warn.g, Theme.warn.b, 0.3)
                            for (const z of root.cautionZones) {
                                ctx.beginPath()
                                ctx.arc(cx, cy, R * dm.trackR, angV(z.lo), angV(z.hi))
                                ctx.stroke()
                            }
                        }
                        if (root.hasWarnZone) {
                            ctx.lineCap = "butt"
                            ctx.strokeStyle = Qt.rgba(Theme.error.r, Theme.error.g, Theme.error.b, 0.3)
                            for (const z of root.warnZones) {
                                ctx.beginPath()
                                ctx.arc(cx, cy, R * dm.trackR, angV(z.lo), angV(z.hi))
                                ctx.stroke()
                            }
                        }
                    } else if (root.dialStyle === "minimal") {
                        ctx.lineCap = "round"
                        ctx.lineWidth = R * dm.trackW
                        ctx.strokeStyle = Theme.panelBorder
                        ctx.beginPath()
                        ctx.arc(cx, cy, R * dm.trackR, a0, a1)
                        ctx.stroke()
                        if (root.hasCautionZone) {
                            ctx.lineCap = "butt"
                            ctx.strokeStyle = cautionZoneColor
                            for (const z of root.cautionZones) {
                                ctx.beginPath()
                                ctx.arc(cx, cy, R * dm.trackR, angV(z.lo), angV(z.hi))
                                ctx.stroke()
                            }
                        }
                        if (root.hasWarnZone) {
                            ctx.lineCap = "butt"
                            ctx.strokeStyle = zoneColor
                            for (const z of root.warnZones) {
                                ctx.beginPath()
                                ctx.arc(cx, cy, R * dm.trackR, angV(z.lo), angV(z.hi))
                                ctx.stroke()
                            }
                        }
                    } else {
                        // リング: 太めの溝(警告ゾーンは赤みを帯びる)。両端は丸める
                        ctx.lineCap = "round"
                        ctx.lineWidth = R * dm.trackW
                        ctx.strokeStyle = Theme.mix(Theme.panel, Theme.panelBorder, 0.9)
                        ctx.beginPath()
                        ctx.arc(cx, cy, R * dm.trackR, a0, a1)
                        ctx.stroke()
                        if (root.hasCautionZone) {
                            ctx.lineCap = "butt"
                            ctx.strokeStyle = cautionZoneColor
                            for (const z of root.cautionZones) {
                                ctx.beginPath()
                                ctx.arc(cx, cy, R * dm.trackR, angV(z.lo), angV(z.hi))
                                ctx.stroke()
                            }
                        }
                        if (root.hasWarnZone) {
                            ctx.lineCap = "butt"
                            ctx.strokeStyle = zoneColor
                            for (const z of root.warnZones) {
                                ctx.beginPath()
                                ctx.arc(cx, cy, R * dm.trackR, angV(z.lo), angV(z.hi))
                                ctx.stroke()
                            }
                        }
                    }

                    // 内側の細い円(数字の内側の区切り。リングは中央に数値を大きく出すので描かない)
                    if (dm.ringR > 0 && root.dialStyle !== "ring") {
                        ctx.lineCap = "butt"
                        ctx.lineWidth = Math.max(1, R * 0.008)
                        ctx.strokeStyle = root.dialLine
                        ctx.beginPath()
                        ctx.arc(cx, cy, R * dm.ringR, a0, a1)
                        ctx.stroke()
                    }

                    // 目盛り(大目盛りに数字。0 は強調)
                    // lo〜hi(角度の幅 sweep)の目盛りを、0 を基準にした刻みで並べる。step / sub が 0 なら自動・既定
                    const ticksOf = (lo, hi, sweep, stepOverride, subOverride, minMajors) => {
                        const maxMajors = Math.max(minMajors, Math.round(Math.abs(sweep) / 30))
                        const step = stepOverride > 0 ? stepOverride : niceStep((hi - lo) / root.labelDiv, maxMajors) * root.labelDiv
                        const stepShown = step / root.labelDiv
                        const dec = stepShown >= 1 ? 0 : (Math.abs(stepShown * 10 - Math.round(stepShown * 10)) < 1e-6 ? 1 : 2)
                        const minor = step / (subOverride > 0 ? subOverride : dm.sub)
                        const list = []
                        // 数字は刻みの倍数(キリの良い値)にだけ出す。最小値・最大値が刻みに乗っていれば、端にも出る
                        // (小数の誤差で端の刻みが落ちないよう、許容は刻みに対する比で取る)
                        const eps = minor * 1e-6
                        for (let n = Math.ceil((lo - eps) / minor); n * minor <= hi + eps; ++n) {
                            const v = Math.abs(n * minor) < eps ? 0 : n * minor
                            list.push({ v: v, major: Math.abs(v / step - Math.round(v / step)) < 1e-6, dec: dec })
                        }
                        list.sort((x, y) => x.v - y.v)
                        return list
                    }
                    const ticks = root.splitScale
                        ? ticksOf(root.minV, 0, root.zeroAngle - root.startAngle, root.negStepShown, root.negSub, 2)
                              .concat(ticksOf(0, root.maxV, root.endAngle - root.zeroAngle, root.posStepShown, root.posSub, 2)
                                      .filter(t => t.v > 1e-9))
                        : ticksOf(root.minV, root.maxV, root.sweepAngle, root.majorStepShown, root.minorSub, 4)
                    const dec = ticks.length > 0 ? Math.max(...ticks.map(t => t.dec)) : 0
                    ctx.lineCap = "butt"
                    ctx.textAlign = "center"
                    ctx.textBaseline = "middle"
                    const px = Math.max(9, Math.round(R * dm.labelPx))
                    ctx.font = "bold " + px + "px '" + Theme.numberFontFamily + "'"
                    const labelOf = (v) => (Math.abs(v) < 1e-9 ? 0 : v / root.labelDiv).toFixed(dec)
                    if (root.dialStyle === "ring") {
                        // リング: 目盛りは描かず、両端の値だけ(リングの内側)
                        ctx.fillStyle = root.dialFgDim
                        for (const v of [root.minV, root.maxV]) {
                            const a = angV(v)
                            ctx.fillText(labelOf(v), cx + Math.cos(a) * R * dm.labelR, cy + Math.sin(a) * R * dm.labelR)
                        }
                        return
                    }
                    for (const t of ticks) {
                        const v = t.v
                        const isMajor = t.major
                        const isZero = Math.abs(v) < 1e-9
                        const inWarn = root.inZone(v)
                        const inCaution = root.inCaution(v)
                        const a = angV(v)
                        if (!isMajor && root.dialStyle === "neon") continue   // ネオンは大目盛りだけ
                        ctx.lineWidth = R * (isMajor ? dm.majorW : dm.minorW)
                        ctx.strokeStyle = inWarn ? root.dialError : inCaution ? root.dialWarn
                                                 : (isZero && root.dialStyle !== "classic" ? Theme.accent : (isMajor && root.dialStyle !== "neon" ? root.dialFg : root.dialFgDim))
                        ctx.beginPath()
                        ctx.moveTo(cx + Math.cos(a) * R * (isMajor ? dm.majorIn : dm.minorIn), cy + Math.sin(a) * R * (isMajor ? dm.majorIn : dm.minorIn))
                        ctx.lineTo(cx + Math.cos(a) * R * dm.tickOut, cy + Math.sin(a) * R * dm.tickOut)
                        ctx.stroke()
                        if (isMajor) {
                            ctx.fillStyle = inWarn ? root.dialError : inCaution ? root.dialWarn
                                                   : (isZero || root.dialStyle === "classic" || root.dialStyle === "retro" || root.dialStyle === "marker" ? root.dialFg : root.dialFgDim)
                            // 数字の大きさは側ごと・位置ごとに変わる(目盛りを分けていないときは一定)
                            ctx.font = "bold " + Math.max(8, Math.round(px * root.labelScaleAt(v))) + "px '" + Theme.numberFontFamily + "'"
                            ctx.fillText((isZero ? 0 : v / root.labelDiv).toFixed(t.dec),
                                         cx + Math.cos(a) * R * dm.labelR, cy + Math.sin(a) * R * dm.labelR)
                        }
                    }
                }
            }

            // ---- 注意中の知らせ: 注意の範囲の帯を、太く光らせてゆっくり点滅させる(針・中心円の色は変えない) ----
            // 帯の形は一度だけ描き、点滅は不透明度だけ動かす(軽い)
            Canvas {
                id: cautionGlow
                anchors.fill: parent
                visible: root.hasCautionZone && root.cautionShown
                opacity: 0.25 + 0.75 * root.blink
                renderStrategy: Canvas.Cooperative
                readonly property bool bandOutside: root.dialStyle === "classic" || root.dialStyle === "retro" || root.dialStyle === "marker"
                // 光らせる帯: 今の値が入っている注意の帯(範囲がいくつかあるときは、その帯だけ)。入っていなければ全部
                readonly property var litZones: {
                    const lit = root.cautionZones.filter(z => root.inZones([z], root.shown))
                    return lit.length > 0 ? lit : root.cautionZones
                }
                readonly property string key: !visible ? "" :
                    [width, height, dial.cx, dial.cy, dial.rpx, JSON.stringify(litZones), root.dialStyle,
                     root.startAngle, root.endAngle, root.splitScale, root.zeroAngle, root.dialWarn].join("|")
                onKeyChanged: if (visible) root.paintCanvas(cautionGlow)
                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    const R = dial.rpx, dm = dial.dims
                    if (R <= 1 || !visible) return
                    const r = bandOutside ? R * dm.zoneR : R * dm.trackR
                    const w = bandOutside ? R * 0.04 : R * dm.trackW
                    ctx.lineCap = "butt"
                    // 外側のにじみ(太く薄く)と、帯そのもの(明るく)
                    for (const z of litZones) {
                        const a0 = dial.rad(dial.angOf(z.lo)), a1 = dial.rad(dial.angOf(z.hi))
                        for (const [k, a] of [[3.2, 0.18], [2.0, 0.35], [1.15, 1.0]]) {
                            ctx.lineWidth = w * k
                            ctx.strokeStyle = Qt.rgba(root.dialWarn.r, root.dialWarn.g, root.dialWarn.b, a)
                            ctx.beginPath()
                            ctx.arc(dial.cx, dial.cy, r, a0, a1)
                            ctx.stroke()
                        }
                    }
                }
            }

            // ---- 進捗(シンプル: 細いリング / マーカー: 細い線と三角の印 / ネオン: 光る線 / リング: 太めの帯)。0 から現在値まで ----
            Canvas {
                id: progress
                anchors.fill: parent
                visible: root.dialStyle !== "classic" && root.dialStyle !== "retro"
                renderStrategy: Canvas.Cooperative
                readonly property string key: !visible ? "" :
                    [width, height, dial.rpx, root.hasData,
                     dial.angOf(root.shown).toFixed(1),
                     root.minV, root.maxV, root.zoneKey,
                     root.warnBelow, root.dialStyle, root.startAngle, root.endAngle, Theme.accent, Theme.warn,
                     Theme.error, root.splitScale, root.zeroAngle, root.needleColor, root.markerLineColor,
                     root.needleOutline, root.lineOutline, root.outlineColor].join("|")
                onKeyChanged: if (visible) root.paintCanvas(progress)
                onVisibleChanged: if (visible) root.paintCanvas(progress)

                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    const R = dial.rpx, dm = dial.dims
                    if (R <= 1) return
                    // データが無いときは、線(と印)を描かない(最小値に止めた針の位置まで線が伸びて見えないように)
                    if (!root.hasData) return
                    const lo = Math.min(root.originV, root.shown), hi = Math.max(root.originV, root.shown)
                    ctx.lineCap = "butt"
                    ctx.lineWidth = R * dm.trackW

                    // マーカー: 外周の線の上の三角の印(先が内側を向く)。値が 0 でも出す。
                    // 印はマーカーの針なので針の色を使い、線より手前に来るよう最後に描く
                    const ow = Math.max(1, R * 0.012)   // 縁取りの太さ(色に「パネル」を選んだとき)
                    const drawMarker = () => {
                        const ma = dial.rad(dial.angOf(root.shown))
                        const nx = Math.cos(ma), ny = Math.sin(ma), tx = -ny, ty = nx
                        const tipR = R * (dm.trackR - 0.07), baseR = R * (dm.trackR + 0.055), half = R * 0.05
                        // 印はマーカーの針: 警告の範囲だけ赤(注意の範囲では色を変えない。線と帯で分かる)
                        ctx.fillStyle = root.inZone(root.shown) ? root.warnFill : root.needleColor
                        ctx.beginPath()
                        ctx.moveTo(dial.cx + nx * tipR, dial.cy + ny * tipR)
                        ctx.lineTo(dial.cx + nx * baseR + tx * half, dial.cy + ny * baseR + ty * half)
                        ctx.lineTo(dial.cx + nx * baseR - tx * half, dial.cy + ny * baseR - ty * half)
                        ctx.closePath()
                        ctx.fill()
                        if (root.needleOutline && !root.inZone(root.shown)) {
                            ctx.lineJoin = "round"
                            ctx.lineWidth = ow
                            ctx.strokeStyle = root.outlineColor
                            ctx.stroke()
                        }
                    }
                    if (root.dialStyle === "marker") {
                        ctx.lineWidth = R * 0.03   // 0 から印までの線は、外周の線より少し太く
                    }

                    if (dial.angOf(hi) - dial.angOf(lo) < 0.2) {
                        if (root.dialStyle === "marker") drawMarker()
                        return
                    }
                    const seg = (from, to, color) => {
                        if (to <= from) return
                        ctx.strokeStyle = color
                        ctx.beginPath()
                        ctx.arc(dial.cx, dial.cy, R * dm.trackR, dial.rad(dial.angOf(from)), dial.rad(dial.angOf(to)))
                        ctx.stroke()
                    }

                    // lo〜hi を、警告値・注意値で切って、それぞれの位置の色で描く
                    const segColored = (from, to, colorAt) => {
                        const cuts = [from, to]
                        for (const c of root.zoneEdges) if (c > from && c < to) cuts.push(c)
                        cuts.sort((a, b) => a - b)
                        for (let k = 0; k + 1 < cuts.length; ++k) seg(cuts[k], cuts[k + 1], colorAt((cuts[k] + cuts[k + 1]) / 2))
                    }

                    if (root.dialStyle === "neon") {
                        // ネオン: 太く薄い線を重ねてぼかし、光って見せる(shadowBlur は重いので使わない)
                        const layers = [[0.11, 0.07], [0.07, 0.13], [0.04, 0.3], [0.018, 1.0]]
                        ctx.lineCap = "round"
                        for (const [w, alpha] of layers) {
                            ctx.lineWidth = R * w
                            const col = (c) => Qt.rgba(c.r, c.g, c.b, alpha)
                            segColored(lo, hi, (v) => col(root.zoneColorAt(v, Theme.accent)))
                        }
                        return
                    }

                    if (root.dialStyle === "ring") {
                        // リング: 注意ゾーンは注意色、警告ゾーンは警告色。注意のルールが無ければ、警告ゾーンの手前
                        // (範囲の 10%)を注意色にする。色の切れ目で分けて描く(境目は直角。帯の先端だけ丸める)
                        const near = (root.maxV - root.minV) * 0.1
                        const autoNear = root.hasWarnZone && !root.hasCautionZone
                        // 警告ゾーンの手前の区間(目盛りの端に接していない側)
                        const nearZones = []
                        if (autoNear) {
                            for (const z of root.warnZones) {
                                if (z.lo > root.minV) nearZones.push({ lo: Math.max(root.minV, z.lo - near), hi: z.lo })
                                if (z.hi < root.maxV) nearZones.push({ lo: z.hi, hi: Math.min(root.maxV, z.hi + near) })
                            }
                        }
                        const cuts = [lo, hi]
                        const edges = root.zoneEdges.slice()
                        for (const z of nearZones) edges.push(z.lo, z.hi)
                        for (const c of edges) if (c > lo && c < hi) cuts.push(c)
                        cuts.sort((a, b) => a - b)
                        const colorOf = (v) => {
                            if (!root.inZone(v) && root.inZones(nearZones, v)) return Theme.warn
                            return root.zoneColorAt(v, root.needleColor)   // 帯はリングの針: 針の色の設定を使う
                        }
                        // 帯の先端を丸める: 今の値の側と、目盛りの端から始まっている側(溝の丸い端と重ねる)
                        const cap = (v, color, extra) => {
                            const ta = dial.rad(dial.angOf(v))
                            ctx.fillStyle = color
                            ctx.beginPath()
                            ctx.arc(dial.cx + Math.cos(ta) * R * dm.trackR, dial.cy + Math.sin(ta) * R * dm.trackR, R * dm.trackW / 2 + extra, 0, Math.PI * 2)
                            ctx.fill()
                        }
                        const caps = (colorAt, extra) => {
                            cap(root.shown >= root.originV ? hi : lo, colorAt(root.shown >= root.originV ? hi : lo), extra)
                            if (Math.abs(lo - root.minV) < 1e-9 && root.shown >= root.originV) cap(lo, colorAt(lo), extra)
                            if (Math.abs(hi - root.maxV) < 1e-9 && root.shown < root.originV) cap(hi, colorAt(hi), extra)
                        }
                        // 色に「パネル」を選んだときは、先に一回り太く縁取りの色で描いておく
                        if (root.needleOutline) {
                            ctx.lineWidth = R * dm.trackW + 2 * ow
                            seg(lo, hi, root.outlineColor)
                            caps(() => root.outlineColor, ow)
                            ctx.lineWidth = R * dm.trackW
                        }
                        for (let k = 0; k + 1 < cuts.length; ++k) seg(cuts[k], cuts[k + 1], colorOf((cuts[k] + cuts[k + 1]) / 2))
                        caps(colorOf, 0)
                        return
                    }
                    // 注意ゾーン・警告ゾーンと重なる部分だけ、注意色・警告色(マーカーの線は、設定の線の色)
                    const lineColor = root.dialStyle === "marker" ? root.markerLineColor : Theme.accent
                    if (root.dialStyle === "marker" && root.lineOutline) {   // 色に「パネル」: 一回り太く縁取りの色で先に描く
                        const lw = ctx.lineWidth
                        ctx.lineWidth = lw + 2 * ow
                        seg(lo, hi, root.outlineColor)
                        ctx.lineWidth = lw
                    }
                    segColored(lo, hi, (v) => root.zoneColorAt(v, lineColor))
                    if (root.dialStyle === "marker") drawMarker()
                }
            }

            // ---- 針(先細りの形。回転だけで値に追従し、形は大きさ・色が変わったときだけ描き直す) ----
            Item {
                id: needle
                z: 3   // 名前・数値より手前(針はそれらの上を通る)
                visible: !root.needleless
                x: dial.cx
                y: dial.cy
                width: 0
                height: 0
                rotation: dial.angOf(root.shown)

                Canvas {
                    id: needleShape
                    readonly property real tip: dial.rpx * dial.dims.needleTip
                    readonly property real tail: root.needleTail ? dial.rpx * root.tailLength : 0
                    readonly property real base: Math.max(4, dial.rpx * (root.dialStyle === "classic" ? 0.062 : 0.07))
                    // レトロは、針の色が「テーマ」のままなら赤い針にする
                    readonly property color needleFill: root.warning ? root.warnFill
                        : (root.lightFace && (root.themedValue("needleColor") === undefined || ["theme", "auto"].indexOf(root.themedValue("needleColor")) >= 0)
                           ? "#c62828" : root.needleColor)
                    // 出っ張りの色(色を決めていなければ針と同じ。警告中は色を決めていても赤)
                    readonly property color tailFill: root.warning ? root.warnFill : (root.tailOwnColor ? root.tailColor : needleFill)
                    readonly property real tailHalf: base * root.tailWidth / 2
                    // 縁取り(色に「パネル」を選んだとき)。警告中は、針・出っ張りを中心円と同じ暗い赤で縁取る
                    readonly property bool needleEdge: root.warning || root.needleOutline
                    readonly property bool tailEdge: root.warning || root.tailOutline
                    readonly property color edgeColor: root.warning ? root.warnEdge : root.outlineColor
                    readonly property color tailEdgeColor: root.warning ? root.warnEdge : root.dialLine
                    readonly property real edgeW: Math.max(1, base * 0.14)
                    readonly property real pad: Math.max(3, base * 0.95)   // 発光線・縁取りが切れない余白
                    x: -width / 2
                    y: -tip - pad
                    width: Math.ceil(Math.max(base, tailHalf * 2) + 2 * pad)
                    height: Math.ceil(tip + tail + 2 * pad)
                    renderStrategy: Canvas.Cooperative
                    readonly property string key: [width, height, tip, tail, base, tailHalf, needleFill, tailFill,
                                                   needleEdge, tailEdge, edgeColor, tailEdgeColor, root.warning, Theme.night].join("|")
                    onKeyChanged: if (visible) root.paintCanvas(needleShape)
                    onVisibleChanged: if (visible) root.paintCanvas(needleShape)

                    onPaint: {
                        const ctx = getContext("2d")
                        ctx.reset()
                        const c = width / 2
                        const tipHalf = Math.max(0.75, base * 0.1)
                        const baseHalf = base / 2
                        // 出っ張りの縁は中心円の縁と同じ色なので、縁取りがあるときは針と別に描く
                        // (警告中は針・出っ張り・縁がすべて同じ色なので、1 つの形で描いて縁取る)
                        const sameColor = root.warning || (Qt.colorEqual(tailFill, needleFill) && !needleEdge && !tailEdge)
                        ctx.translate(0, pad)
                        ctx.lineJoin = "round"
                        ctx.lineWidth = edgeW
                        ctx.strokeStyle = edgeColor
                        ctx.fillStyle = needleFill
                        const traceNeedle = () => {
                            ctx.beginPath()
                            ctx.moveTo(c - tipHalf, 0)
                            ctx.lineTo(c + tipHalf, 0)
                            ctx.lineTo(c + baseHalf, tip)
                            if (tail > 0 && sameColor) {   // 同色なら一体形状にして、つなぎ目の線を出さない
                                ctx.lineTo(c + tailHalf, tip + tail)
                                ctx.lineTo(c - tailHalf, tip + tail)
                            }
                            ctx.lineTo(c - baseHalf, tip)
                            ctx.closePath()
                        }
                        const traceNeedleGlow = () => {
                            if (!(tail > 0 && !sameColor)) {
                                traceNeedle()
                                return
                            }
                            // 別色の出っ張りと接する根元の線は内側なので、発光の輪郭から除く。
                            ctx.beginPath()
                            ctx.moveTo(c - tipHalf, 0)
                            ctx.lineTo(c + tipHalf, 0)
                            ctx.lineTo(c + baseHalf, tip)
                            ctx.moveTo(c - baseHalf, tip)
                            ctx.lineTo(c - tipHalf, 0)
                        }
                        const traceTail = () => {
                            ctx.beginPath()
                            ctx.moveTo(c - baseHalf, tip)
                            ctx.lineTo(c + baseHalf, tip)
                            ctx.lineTo(c + tailHalf, tip + tail)
                            ctx.lineTo(c - tailHalf, tip + tail)
                            ctx.closePath()
                        }
                        const traceTailOuter = () => {
                            // 針と共有する上辺は閉じず、外周だけ発光・縁取りする。
                            ctx.beginPath()
                            ctx.moveTo(c - baseHalf, tip)
                            ctx.lineTo(c - tailHalf, tip + tail)
                            ctx.lineTo(c + tailHalf, tip + tail)
                            ctx.lineTo(c + baseHalf, tip)
                        }
                        const glowGradient = (color, peak) => {
                            const extent = Math.max(baseHalf, tailHalf) + pad
                            const g = ctx.createLinearGradient(c - extent, 0, c + extent, 0)
                            const rgba = (a) => Qt.rgba(color.r, color.g, color.b, a)
                            g.addColorStop(0, rgba(0))
                            g.addColorStop(0.14, rgba(peak * 0.04))
                            g.addColorStop(0.3, rgba(peak * 0.22))
                            g.addColorStop(0.5, rgba(peak * 0.72))
                            g.addColorStop(0.7, rgba(peak * 0.22))
                            g.addColorStop(0.86, rgba(peak * 0.04))
                            g.addColorStop(1, rgba(0))
                            return g
                        }

                        // ぼかし効果ではなく、固定 Canvas 上の薄い幅方向グラデーションで外側へなじませる。
                        // 針の値が変わる間は Canvas を描き直さず、Item の回転だけで追従する。
                        ctx.lineCap = "round"
                        ctx.lineJoin = "round"
                        ctx.lineWidth = Math.max(2, base * 1.8)
                        ctx.strokeStyle = glowGradient(needleFill, Theme.night ? 0.2 : 0.13)
                        traceNeedleGlow()
                        ctx.stroke()
                        // 色や縁取りが別の出っ張りにも、その色の薄い光を先に敷いてから本体を重ねる。
                        if (tail > 0 && !sameColor) {
                            ctx.strokeStyle = glowGradient(tailFill, Theme.night ? 0.16 : 0.1)
                            traceTailOuter()
                            ctx.stroke()
                        }

                        ctx.lineCap = "butt"
                        traceNeedle()
                        ctx.fill()
                        if (needleEdge) {
                            ctx.lineWidth = edgeW
                            ctx.strokeStyle = edgeColor
                            ctx.stroke()
                        }
                        if (tail > 0 && !sameColor) {
                            ctx.fillStyle = tailFill
                            traceTail()
                            ctx.fill()
                            if (tailEdge) {
                                ctx.lineWidth = edgeW
                                ctx.strokeStyle = tailEdgeColor
                                traceTailOuter()
                                ctx.stroke()
                            }
                        }
                    }
                }
            }

            // ---- 針の中心の照り返し。小さな radial gradient を針と中心キャップの後ろに敷く ----
            Canvas {
                id: hubGlow
                z: 2
                visible: !root.needleless
                readonly property real hubR: dial.rpx * root.hubSize / 2
                readonly property real halo: Math.max(8, dial.rpx * 0.12)
                width: Math.ceil((hubR + halo) * 2)
                height: width
                x: dial.cx - width / 2
                y: dial.cy - height / 2
                renderStrategy: Canvas.Cooperative
                readonly property string key: [width, height, hubR, halo, needleShape.needleFill, Theme.night].join("|")
                onKeyChanged: if (visible) requestPaint()
                onVisibleChanged: if (visible) requestPaint()
                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    const cx = width / 2, cy = height / 2
                    const outer = Math.min(width, height) / 2
                    const color = needleShape.needleFill
                    const strength = Theme.night ? 0.2 : 0.13
                    const glow = ctx.createRadialGradient(cx, cy, hubGlow.hubR * 0.55, cx, cy, outer)
                    glow.addColorStop(0, Qt.rgba(color.r, color.g, color.b, strength * 0.62))
                    glow.addColorStop(0.45, Qt.rgba(color.r, color.g, color.b, strength * 0.28))
                    glow.addColorStop(0.78, Qt.rgba(color.r, color.g, color.b, strength * 0.07))
                    glow.addColorStop(1, Qt.rgba(color.r, color.g, color.b, 0))
                    ctx.fillStyle = glow
                    ctx.fillRect(0, 0, width, height)
                }
            }

            // ---- 名前(中心円の上、内側の細い円の内側。針はこの上を通る = z で針より奥に置く) ----
            Row {
                id: dialLabel
                z: 1   // 針・中心円より奥
                visible: root.labelVisible
                readonly property real h: dial.rpx * (root.compact ? 0.15 : 0.13)
                // 中心からの位置(半径比)。針の無い種類は、中央の数値の上
                // マーカーは数値を下げた分だけ名前も下げ、数値(ピーク表示)のすぐ上に置く
                readonly property real cyU: !root.needleless ? -Math.max(root.hubSize / 2 + 0.1, 0.32)
                                          : root.dialStyle === "marker" ? dial.readout.y - 0.12
                                          : Math.min(-0.42, dial.readout.y - 0.1)
                // 内側の細い円(半径 0.6。針の無い種類は 0.75)に収まる幅
                readonly property real fitR: root.needleless ? 0.75 : 0.58
                readonly property real maxW: 2 * Math.sqrt(Math.max(0.01, fitR * fitR - cyU * cyU)) * dial.rpx
                x: dial.cx - width / 2
                y: dial.cy + cyU * dial.rpx - h / 2
                height: h
                spacing: h * 0.25
                opacity: root.labelOpacity
                MaterialIcon {
                    id: dialLabelIcon
                    visible: root.showIcon
                    anchors.verticalCenter: parent.verticalCenter
                    name: root.labelIcon
                    size: dialLabel.h
                    color: root.alerting ? root.dialAlert : root.dialAccent
                    opacity: root.alerting ? root.blink : 1
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, dialLabel.maxW - (root.showIcon ? dialLabel.h + dialLabel.spacing : 0))
                    font.family: Theme.fontFamily
                    font.bold: true
                    font.pixelSize: Math.max(10, dialLabel.h * 0.78)
                    elide: Text.ElideRight
                    color: root.alerting ? root.dialAlert : root.dialFgDim
                    text: root.labelText
                }
            }

            // ---- 中心円 ----
            Rectangle {
                id: hubCap
                z: 4   // 針の根元を隠す
                visible: !root.needleless
                x: dial.cx - width / 2
                y: dial.cy - height / 2
                width: dial.rpx * root.hubSize
                height: width
                radius: width / 2
                // レトロは、中心円の色が「パネル」のままなら濃い色にする
                // 警告中は、針・出っ張りと同じ赤で塗り、縁も出っ張りの縁と同じ暗い赤(注意中は変えない)
                color: root.warning ? root.warnFill
                     : root.lightFace && (root.themedValue("hubColor") === undefined || root.themedValue("hubColor") === "panel") ? "#2a2622" : root.hubColor

                border.width: Math.max(1, dial.rpx * 0.02)
                border.color: root.warning ? root.warnEdge : root.dialLine

                // 実車の針の軸のふた: 縁より一回り内側を、上が明るく下が暗い丸みのある面にする
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: parent.border.width + parent.width * 0.09
                    radius: width / 2
                    gradient: Gradient {
                        GradientStop { position: 0; color: Theme.mix(hubCap.color, "#ffffff", 0.2) }
                        GradientStop { position: 1; color: Theme.mix(hubCap.color, "#000000", 0.25) }
                    }
                }
            }

            // ---- デジタル表示(アナログ+デジタル) ----
            Column {
                visible: root.showReadout
                x: dial.cx + dial.readout.x * dial.rpx
                y: dial.cy + dial.readout.y * dial.rpx
                width: dial.readout.w * dial.rpx
                height: dial.readout.h * dial.rpx
                // 数字の下の余白(字の下がり)の分だけ、単位を数値へ近づける
                spacing: -Math.round(dialValue.contentHeight * 0.14)
                PeakLabel {
                    width: parent.width
                    height: dial.peakH * dial.rpx
                    px: Math.max(10, Math.round(dial.rpx * 0.085))
                    textColor: root.dialFgDim
                }
                NumberText {
                    id: dialValue
                    width: parent.width
                    height: (parent.height - dial.peakH * dial.rpx) * 0.7
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignBottom   // 単位との間を詰めるため、枠の下端に寄せる
                    bold: true
                    italic: Theme.numberItalic   // 数値は全種類で太字(斜体は設定の「数値を斜体にする」)
                    pixelSize: 300
                    minimumPixelSize: 12
                    fit: true
                    text: root.hasData ? root.fmt(root.shown, root.decimals) : "---" // データが無いときは、数値の幅を変えないように 3 桁分のハイフンを出す
                    color: root.dialValueColor
                }
                Text {
                    width: parent.width
                    height: (parent.height - dial.peakH * dial.rpx) * 0.3
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignTop
                    font.family: Theme.fontFamily
                    font.pixelSize: Math.max(11, dial.rpx * 0.13)
                    text: root.unitText
                    color: root.dialFgDim
                }
            }

            // ---- 単位(アナログのみ) ----
            Text {
                visible: root.style === "analog" && !root.needleless
                x: dial.cx - width / 2
                y: dial.cy + dial.unitY * dial.rpx - height / 2
                font.family: Theme.fontFamily
                font.pixelSize: Math.max(11, dial.rpx * 0.13)
                text: dial.scaleUnitText
                color: root.dialFgDim
            }
            PeakLabel {   // アナログのみ: 数値を出すときと同じ場所(弧の空き)の真ん中。縦 2 段にして横幅を取らない
                visible: root.style === "analog" && !root.needleless && root.peakShown
                stacked: true
                textColor: root.dialFgDim
                width: dial.readout.w * dial.rpx
                x: dial.cx + dial.readout.x * dial.rpx
                // 単位(中心円の下)とは重ならないようにする
                y: dial.cy + dial.peakCy * dial.rpx - height / 2
                px: Math.max(11, Math.round(dial.rpx * 0.1))
            }
        }

        // ============================================================ デジタルのみ: 大きな数字と横バー
        Item {
            id: digital
            visible: root.style === "digital" && !root.altLook
            anchors.fill: parent

            readonly property real barH: Math.max(8, root.s * 0.045)
            readonly property real scaleH: root.compact ? 0 : Math.round(root.titleFontSize * 0.8) + 4

            // 名前(警告中は警告メッセージ)
            Row {
                id: digitalLabel
                visible: root.labelVisible
                anchors { top: parent.top; left: parent.left }
                width: parent.width - mockTag.width - 8
                height: visible ? Math.max(root.titleBarHeight, Math.round(digital.height * 0.12)) : 0
                spacing: 8
                opacity: root.labelOpacity
                MaterialIcon {
                    visible: root.showIcon
                    anchors.verticalCenter: parent.verticalCenter
                    name: root.labelIcon
                    size: digitalLabel.height * 0.9
                    color: root.alerting ? root.alertColor : Theme.accent
                    opacity: root.alerting ? root.blink : 1
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(0, digitalLabel.width - (root.showIcon ? digitalLabel.height + digitalLabel.spacing : 0))
                    font.family: Theme.fontFamily
                    font.bold: true
                    font.pixelSize: Math.max(11, digitalLabel.height * 0.72)
                    elide: Text.ElideRight
                    color: root.labelColor
                    text: root.labelText
                }
            }

            // 数値 + 単位(数値の右下に単位)
            Item {
                id: valueBox
                anchors { top: digitalLabel.bottom; left: parent.left; right: parent.right; bottom: barBox.top
                          bottomMargin: root.m * 0.5 }
                PeakLabel {
                    id: digitalPeak
                    anchors { top: parent.top; right: parent.right }
                    width: parent.width
                    align: Text.AlignRight
                    px: Math.max(11, Math.min(valueBox.height * 0.13, 20))
                }
                NumberText {
                    id: valueText
                    anchors { left: parent.left; right: unitLabel.left; top: root.peakShown ? digitalPeak.bottom : parent.top
                              bottom: parent.bottom; rightMargin: 6 }
                    horizontalAlignment: Text.AlignRight
                    verticalAlignment: Text.AlignVCenter
                    bold: true
                    italic: Theme.numberItalic
                    pixelSize: 300
                    minimumPixelSize: 14
                    fit: true
                    text: root.hasData ? root.fmt(root.shown, root.decimals) : "---" // データが無いときは、数値の幅を変えないように 3 桁分のハイフンを出す
                    color: root.valueColor
                }
                Text {
                    id: unitLabel
                    anchors { right: parent.right; baseline: valueText.baseline }
                    width: Math.max(implicitWidth, parent.width * 0.18)
                    font.family: Theme.fontFamily
                    font.pixelSize: Math.max(14, Math.min(valueBox.height * 0.3, 40))
                    text: root.unitText
                    color: Theme.textSecondary
                }
            }

            // 横バー(0 から現在値まで塗る。警告ゾーン・0 の目印つき)と、両端の値
            Item {
                id: barBox
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                height: digital.barH + digital.scaleH + 4

                Item {
                    id: bar
                    anchors { left: parent.left; right: parent.right; top: parent.top }
                    height: digital.barH
                    readonly property real originX: width * root.frac(root.originV)
                    readonly property real valueX: width * root.frac(root.shown)

                    Rectangle { anchors.fill: parent; radius: height / 2; color: Theme.panelBorder }
                    Repeater {   // 注意ゾーン
                        model: root.cautionZones
                        Rectangle {
                            required property var modelData
                            x: bar.width * root.frac(modelData.lo)
                            width: bar.width * root.frac(modelData.hi) - x
                            height: bar.height
                            radius: height / 2
                            color: Qt.rgba(Theme.warn.r, Theme.warn.g, Theme.warn.b, 0.4)
                        }
                    }
                    Repeater {   // 警告ゾーン
                        model: root.warnZones
                        Rectangle {
                            required property var modelData
                            x: bar.width * root.frac(modelData.lo)
                            width: bar.width * root.frac(modelData.hi) - x
                            height: bar.height
                            radius: height / 2
                            color: Qt.rgba(Theme.error.r, Theme.error.g, Theme.error.b, 0.4)
                        }
                    }
                    Rectangle {   // 現在値(データが無いときは出さない)
                        visible: root.hasData
                        x: Math.min(bar.originX, bar.valueX)
                        width: Math.max(2, Math.abs(bar.valueX - bar.originX))
                        height: parent.height
                        radius: height / 2
                        color: root.alerting ? root.alertColor : Theme.accent
                    }
                    Rectangle {   // 0 の目印
                        visible: root.originV > root.minV && root.originV < root.maxV
                        x: bar.originX - width / 2
                        y: -2
                        width: 2
                        height: parent.height + 4
                        color: Theme.textPrimary
                        opacity: 0.6
                    }
                }
                Text {
                    visible: !root.compact
                    anchors { left: parent.left; top: bar.bottom; topMargin: 4 }
                    font.family: Theme.numberFontFamily
                    font.pixelSize: Math.round(root.titleFontSize * 0.8)
                    color: root.inZone(root.minV) ? Theme.error : Theme.textSecondary
                    text: root.fmt(root.minV, root.unitDef.stepDec)
                }
                Text {
                    visible: !root.compact
                    anchors { right: parent.right; top: bar.bottom; topMargin: 4 }
                    font.family: Theme.numberFontFamily
                    font.pixelSize: Math.round(root.titleFontSize * 0.8)
                    color: root.inZone(root.maxV) ? Theme.error : Theme.textSecondary
                    text: root.fmt(root.maxV, root.unitDef.stepDec)
                }
            }
        }
    }

    // ================================================================ 警告音が鳴っているメーターの目印
    // 太い赤枠(鳴っている間は点滅、止めた後は細く常時表示)
    Rectangle {
        z: 5
        anchors.fill: parent
        radius: Theme.radius + 6
        color: "transparent"
        visible: root.alarming
        border.width: root.beeping ? Math.max(4, Math.round(root.s * 0.03)) : 2
        border.color: Theme.error
        opacity: root.beeping ? 0.45 + 0.55 * root.blink : 0.8
    }
    // 左上の印: 鳴っている間は「タップで消音」、止めた後は「消音中」
    Rectangle {
        z: 6
        visible: root.alarming
        anchors { top: parent.top; left: parent.left; topMargin: root.m * 0.7; leftMargin: root.m * 0.7 }
        readonly property bool wide: root.width >= 230
        height: Math.max(22, Math.round(root.titleFontSize * 1.6))
        width: alarmRow.implicitWidth + height * 0.7
        radius: height / 2
        color: root.beeping ? Theme.error : "transparent"
        border.width: root.beeping ? 0 : 1.5
        border.color: Theme.error
        Row {
            id: alarmRow
            anchors.centerIn: parent
            spacing: 4
            MaterialIcon {
                anchors.verticalCenter: parent.verticalCenter
                name: root.beeping ? "volume_up" : "volume_off"
                size: Math.round(parent.parent.height * 0.68)
                color: root.beeping ? Theme.textOnAccent : Theme.error
            }
            Text {
                visible: parent.parent.wide
                anchors.verticalCenter: parent.verticalCenter
                font.family: Theme.fontFamily
                font.bold: true
                font.pixelSize: Math.round(parent.parent.height * 0.5)
                color: root.beeping ? Theme.textOnAccent : Theme.error
                text: root.beeping ? "タップで消音" : "消音中"
            }
        }
    }

    // ================================================================ 警告・注意メッセージ(警告中・注意中だけ、メーターの下側に重ねて表示)
    // 警告中は赤、注意中は黄。文言は警告メッセージ / 注意メッセージ
    Rectangle {
        id: warnBanner
        z: 3
        visible: opacity > 0
        opacity: root.bannerShown ? (0.55 + 0.45 * root.blink) : 0
        Behavior on opacity { enabled: !root.bannerShown; NumberAnimation { duration: 180 } }
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: root.m }
        width: Math.min(parent.width - 2 * root.m,
                        warnText.implicitWidth + (root.showIcon ? height * 0.62 + 6 : 0) + height)
        height: root.compact ? Math.max(20, Math.round(root.s * 0.17)) : Math.max(26, Math.round(root.s * 0.13))
        radius: height / 2
        color: Theme.mix(Theme.panel, root.alertColor, 0.22)
        border.width: 2
        border.color: root.alertColor
        Row {
            id: warnRow
            anchors.centerIn: parent
            spacing: 6
            MaterialIcon {
                visible: root.showIcon
                anchors.verticalCenter: parent.verticalCenter
                name: "warning"
                size: warnBanner.height * 0.62
                color: root.alertColor
            }
            Text {
                id: warnText
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, warnBanner.width - warnBanner.height - (root.showIcon ? warnBanner.height * 0.62 + 6 : 0))
                font.family: Theme.fontFamily
                font.bold: true
                font.pixelSize: Math.max(12, Math.round(warnBanner.height * 0.5))
                elide: Text.ElideRight
                color: root.alertColor
                text: root.bannerText
            }
        }
    }
}
