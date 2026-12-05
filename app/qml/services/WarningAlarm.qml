// 警告音の鳴らし元(シングルトン)。警告・注意のルール(AlertRules)は、警告になったらここへ登録するだけで、
// 自分では音を鳴らさない(メーターは AlertRules を通して消音するだけ)。
// 音は Main.qml が受けて、systemSound で鳴らす(鳴らす場所は 1 か所だけ)。
//   続けて鳴らす警告(raise): 登録が 1 つ以上あり、鳴らす(確認されていない・消音できない)ものがある間だけ鳴らす。
//       いちばん新しいもののプロファイル(topProfile)を、Main.qml が systemSound.alertProfile へ流し、audibleCount を alertActive へ流す。
//       間をあけて繰り返すか・ずっと鳴らすかは、そのプロファイルの loop(SystemSound が鳴らす)
//   1 クールだけ(shot / caution): 合図(alertShot / cautionBeep)を Main.qml が受けて、systemSound.playCue で鳴らす
// 複数の警告・注意が同時にあるときの音の決め方(音は常に 1 つだけ。重ならない):
//   1. 続けて鳴らす音(raise)は、警告 > 注意 の順で優先する。同じ段階なら、いちばん新しいものの音で鳴らす
//      (後から出た注意が、鳴っている警告の音を奪わない。いちばん上のものが止まる・消音されたら、次のものの音へ移る)
//   2. 続けて鳴らす音が鳴っている間は、1 クールだけの注意音(caution)は鳴らさない(SystemSound が見送る)
//   3. 続けて鳴らす「注意」の音が鳴っているときに新しい警告(shot)が出たら、警告を 1 クール割り込ませて、終わったら注意の音へ戻す
//   4. 続けて鳴らす「警告」の音が鳴っている間の警告(shot)は、すでに警告が鳴っているので見送る
//
// 音のプロファイル(profile): 警告・注意のルールごとの音の指定(項目は systemSound の説明のとおり。
//   { category, sound, synth, count, gapMs, loop, intervalMs }。無い項目は 設定 > 音 > 効果音 のとおり)
//
//   WarningAlarm.raise(key, title, group, profile, ackable)  続けて鳴らす警告を登録する(key はウィジェットごとに一意。同じ key は 1 件)。
//                                   group は同じ種類のウィジェットの範囲(メーターは "gauge:<計測値>")。
//                                   ackable(既定 true): 確認(消音)で止められるか。false なら、clear されるまで鳴らす(消音の数にも入らない)。
//                                   同じ範囲に消音中の警告があれば、新しい警告も消音で始める(ackable のものだけ)。
//   WarningAlarm.shot(profile)      警告音を 1 クールだけ鳴らす(登録も消音も無い)。「出たとき」「アプリ開始時」のルールが使う
//   WarningAlarm.caution(profile)   注意音を 1 クールだけ鳴らす(続けて来ても SystemSound が間引く)
//   WarningAlarm.clear(key)         警告が解除された・ウィジェットが消えた
//   WarningAlarm.acknowledge(key)   確認した(タップ)。その警告が解除されるまで、その分のビープは止める。
//                                   同じ範囲(group)の警告もまとめて確認済みにする(操作のリンク)
//   WarningAlarm.acknowledgeAll()   鳴っているすべての警告を確認済みにする(ホーム画面・メニューの解除ボタン)
//   WarningAlarm.isSounding(key)    その警告でビープが鳴っているか(revision を読んでから呼ぶと束縛が更新される)
// 同じ種類のウィジェットの操作のリンク(全ページ・Android Auto 画面をまたいで):
//   joinNotice(group, key) / leaveNotice(group, key) / isNoticeOwner(group, key)
//       警告のポップアップ通知を出すのは、同じ範囲の中で 1 つだけ(最初に登録したもの)。同じ通知が重ならない
//   resetPeak(group, sourceKey)     最大・最小値のリセット(peakResetRequested で同じ範囲のメーターへ伝える)
// 警告・注意のポップアップ通知(メーターの種類ごとに 1 つ):
//   noticeReport(group, item)       メーターが今の状態(タイトル・本文・警告中か・出し方)を知らせる
//   noticeRemove(group)             通知をやめた(設定を変えた・ウィジェットが消えた)
//   種類(group)ごとに別の通知を出す。同じ種類のメーターが何台あっても、その種類の通知は 1 つ。
//   解除されたら、その間の最大値を 8 秒出してから消す
//   通知履歴: 途中経過(「現在 …」)の通知は履歴に残さない。解除されたときに、その間の最大値(最低値)と
//   続いた時間のまとめを 1 件だけ残す(通知をタップで消していても残す)
pragma Singleton
import QtQuick

QtObject {
    id: alarm

    /// 登録が変わるたびに増える(QML の束縛が isSounding などを読み直すため)
    property int revision: 0
    /// 消音できる警告のうち、鳴らしている(確認されていない)ものの数。消音の表示に使う。
    /// 同じ種類のメーター(group が同じ)はいくつあっても 1 件と数える
    property int soundingCount: 0
    /// 鳴らしている警告の名前(新しい順)
    property var soundingTitles: []
    /// 音を鳴らす警告(消音できないものを含む。消音されたものは除く)の数。Main.qml が systemSound.alertActive へ流す
    property int audibleCount: 0
    /// 音を鳴らす警告のうち、いちばん優先するもの(警告 > 注意、同じ段階なら新しいもの)の音のプロファイル(空 = すべて設定どおり)。Main.qml が systemSound.alertProfile へ流す
    property var topProfile: ({})

    /// key → { title, acked, at, group, profile, ackable }
    property var entries: ({})

    /// 注意音を 1 クール鳴らす合図(Main.qml が受けて鳴らす。続けて来ても SystemSound が間引く)。profile はそのルールだけの音の指定
    signal cautionBeep(var profile)
    /// 警告音を 1 クール鳴らす合図(Main.qml が受けて鳴らす)。profile はそのルールだけの音の指定
    signal alertShot(var profile)
    function shot(profile) { alertShot(profile || {}) }
    /// 注意値を超えたときに呼ぶ(注意音を 1 クール)。profile はそのルールだけの音の指定(省くと設定どおり)
    function caution(profile) { cautionBeep(profile || {}) }

    function raise(key, title, group, profile, ackable) {
        if (key === "" || entries[key] !== undefined) return
        const g = group || ""
        const canAck = ackable !== false
        // 同じ範囲で消音中の警告があれば、これも消音で始める(片方だけ鳴り続けないように)
        let acked = false
        if (g !== "" && canAck) {
            for (const k in entries) {
                if (entries[k].group === g && entries[k].ackable && entries[k].acked) { acked = true; break }
            }
        }
        entries[key] = { title: title || "", acked: acked, at: Date.now(), group: g, profile: profile || {}, ackable: canAck }
        update()
    }
    function clear(key) {
        if (entries[key] === undefined) return
        delete entries[key]
        update()
    }
    function acknowledge(key) {
        const e = entries[key]
        if (e === undefined) return
        let changed = false
        for (const k in entries) {
            const x = entries[k]
            if (x.ackable && !x.acked && (k === key || (e.group !== "" && x.group === e.group))) { x.acked = true; changed = true }
        }
        if (changed) update()
    }
    function acknowledgeAll() {
        let changed = false
        for (const k in entries) {
            if (entries[k].ackable && !entries[k].acked) { entries[k].acked = true; changed = true }
        }
        if (changed) update()
    }
    function isActive(key) { return entries[key] !== undefined }
    function isSounding(key) { const e = entries[key]; return e !== undefined && e.ackable && !e.acked }

    // ---- ポップアップ通知を出すウィジェット(範囲ごとに 1 つ) ----
    /// group → [key](登録順。先頭が通知を出す)
    property var noticeMembers: ({})
    /// noticeMembers が変わるたびに増える
    property int noticeRevision: 0
    function joinNotice(group, key) {
        if (group === "" || key === "") return
        const list = noticeMembers[group] || []
        if (list.indexOf(key) >= 0) return
        noticeMembers[group] = list.concat([key])
        ++noticeRevision
    }
    function leaveNotice(group, key) {
        const list = noticeMembers[group]
        if (!list || list.indexOf(key) < 0) return
        noticeMembers[group] = list.filter(k => k !== key)
        ++noticeRevision
    }
    function isNoticeOwner(group, key) {
        const list = noticeMembers[group]
        return !list || list.length === 0 || list[0] === key
    }

    // ---- 警告・注意のポップアップ通知(メーターの種類ごとに 1 つ) ----
    // 種類(group)ごとに別の通知を出す。同じ種類のメーターがいくつあっても、その種類の通知は 1 つ
    readonly property int noticeHoldMs: 8000
    /// group → { title, text, level, warning(警告・注意中か), icon, mode, at, endAt(解除された時刻), id(通知の id),
    ///           startAt(警告・注意になった時刻), topLevel(その間でいちばん高い段階) }
    property var noticeItems: ({})
    /// 載っている件数(解除の表示中のものも含む)
    property int noticeCount: 0

    function noticeReport(group, item) {
        if (group === "") return
        const prev = noticeItems[group]
        // 新しく警告(注意)になった・注意 ⇄ 警告と段階が変わったときは、通知を出し直す(今の状態を知らせる)
        const fresh = item.warning && (!prev || !prev.warning || prev.level !== item.level)
        const recovered = !item.warning && prev !== undefined && prev.warning
        if (!item.warning && !prev) return   // 警告・注意になっていないものは出さない
        const started = item.warning && (!prev || !prev.warning)
        const startAt = started ? Date.now() : (prev && prev.startAt ? prev.startAt : Date.now())
        const topLevel = item.warning ? Math.max(item.level, started || !prev ? 0 : (prev.topLevel || 0))
                                      : (prev ? (prev.topLevel || prev.level) : item.level)
        noticeItems[group] = {
            title: item.title, text: item.text, level: item.level, warning: item.warning,
            icon: item.icon, mode: item.mode,
            at: fresh ? Date.now() : (prev ? prev.at : Date.now()),
            endAt: item.warning ? 0 : (recovered ? Date.now() : (prev ? prev.endAt : Date.now())),
            id: prev ? prev.id : -1,
            startAt: startAt, topLevel: topLevel
        }
        if (recovered) archiveEpisode(noticeItems[group])
        refreshOne(group, fresh || recovered, fresh)
        noticeCount = Object.keys(noticeItems).length
    }
    function noticeRemove(group) {
        const it = noticeItems[group]
        if (it === undefined) return
        if (it.id >= 0) notifications.dismiss(it.id)
        delete noticeItems[group]
        noticeCount = Object.keys(noticeItems).length
    }
    // 解除されたときに、その間のまとめ(最大値など)を通知履歴へ 1 件残す
    function archiveEpisode(it) {
        const sec = Math.max(1, Math.round((it.endAt - it.startAt) / 1000))
        const span = sec < 60 ? sec + " 秒間" : Math.floor(sec / 60) + " 分" + (sec % 60 > 0 ? " " + (sec % 60) + " 秒" : "") + "間"
        const text = (it.text !== "" ? it.text + " ・ " : "") + span
        notifications.addHistory(it.title, text, it.topLevel || it.level, it.icon)
    }
    function noticeShowing(group) { const it = noticeItems[group]; return it !== undefined && it.id >= 0 }

    // その種類の通知を出し直す・書き換える。restart: 表示時間を数え直す(新しい警告・注意・解除のとき)。
    // allowNew: 通知が出ていなければ新しく出す(新しい警告・注意のときだけ。消えた・消された通知は、次まで出さない)
    function refreshOne(group, restart, allowNew) {
        const it = noticeItems[group]
        if (it === undefined) return
        if (!it.warning && Date.now() - it.endAt >= noticeHoldMs) {
            // 解除の表示が終わった
            if (it.id >= 0) notifications.dismiss(it.id)
            delete noticeItems[group]
            return
        }
        // 「出し続ける」の警告中は消えない。それ以外は 8 秒
        const duration = it.warning && it.mode === "live" ? 0 : noticeHoldMs
        if (it.id >= 0) {
            if (notifications.update(it.id, it.title, it.text, it.level, restart ? duration : -1)) return
            it.id = -1   // 時間が来て消えた・タップで消された
        }
        // 途中経過は履歴に残さない(解除のときに archiveEpisode でまとめを残す)
        if (allowNew) it.id = notifications.show(it.title, it.text, it.level, it.icon, duration, false)
    }
    // 中身の更新と、解除の表示の期限切れの片付け
    property Timer noticeTicker: Timer {
        interval: 500
        repeat: true
        running: alarm.noticeCount > 0
        onTriggered: {
            for (const g of Object.keys(alarm.noticeItems)) alarm.refreshOne(g, false, false)
            alarm.noticeCount = Object.keys(alarm.noticeItems).length
        }
    }

    // ---- 最大・最小値のリセット ----
    signal peakResetRequested(string group, string sourceKey)
    function resetPeak(group, sourceKey) { if (group !== "") peakResetRequested(group, sourceKey) }

    function update() {
        const list = []
        const audible = []
        for (const k in entries) {
            const e = entries[k]
            if (e.ackable && !e.acked) list.push(e)
            if (!e.ackable || !e.acked) audible.push(e)
        }
        list.sort((a, b) => b.at - a.at)
        // 鳴らす順: 警告(category が alert)を先に、注意は後。同じ段階なら新しいものを先に
        const rank = e => e.profile && e.profile.category === "caution" ? 0 : 1
        audible.sort((a, b) => rank(b) - rank(a) || b.at - a.at)
        // 同じ種類のメーターは 1 件にまとめる(新しいものを残す)
        const seen = {}
        const unique = list.filter(e => {
            if (e.group === "") return true
            if (seen[e.group]) return false
            seen[e.group] = true
            return true
        })
        soundingTitles = unique.map(e => e.title)
        soundingCount = unique.length
        // 鳴らすのは、いちばん優先する警告(警告 > 注意、同じ段階なら新しいもの)のプロファイル。プロファイル → 数の順に変える(Main.qml が alertProfile を先に流してから alertActive を流すため)
        // 鳴らすものが無くなったときは、プロファイルを空に戻さず前のままにする(空にすると、止まる直前に既定の音へ読み込み直して 1 回鳴ってしまう)
        if (audible.length > 0) topProfile = audible[0].profile
        audibleCount = audible.length
        ++revision
    }
}
