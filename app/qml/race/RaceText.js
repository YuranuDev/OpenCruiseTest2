// レースモードの表示の文字(時間・条件の名前)。
.pragma library

// 1000 分の 1 秒に丸めてから、その下を切り捨てる(録画に重ねる表示と同じ数字にする)
// 1:23.45(分が無いときも 0:58.12 と書く)。無ければ -:--.--
function lap(sec, dec) {
    if (!(sec >= 0)) return "-:--.--"
    const d = dec === undefined ? 2 : dec, k = Math.pow(10, d)
    const n = Math.floor(Math.round(sec * 1000) * k / 1000 + 1e-6), m = Math.floor(n / (60 * k)), s = (n - m * 60 * k) / k
    return m + ":" + s.toFixed(d).padStart(d + 3, "0")
}
// 区間・加速の秒。12.34
function sec(v) { return v >= 0 ? shown(v).toFixed(2) : "--.--" }
// 画面に出る値(1/100 秒)。画面に出ている 2 つの時間の差を出すときは、これどうしを引く(見えている数字の差と合わせる)
function shown(v) { return Math.floor(Math.round(v * 1000) / 10 + 1e-6) / 100 }
// 差。−0.32 / +1.05 / ±0.00
function diff(v) { return (Math.abs(v) < 0.005 ? "±" : v < 0 ? "−" : "+") + Math.abs(v).toFixed(2) }
function rangeTitle(r) { return r.distance ? "0 → " + r.to + " m" : r.from + " → " + r.to }
function rangeUnit(r) { return r.distance ? "発進から" : "km/h" }
