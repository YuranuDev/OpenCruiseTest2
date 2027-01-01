// 音 1 種類ぶんの編集部品(設定 > 音 > 効果音 の各カード・設定 > 車両 > 警告・注意 の各ルールで共通)。
//   音の種類(WAV・電子音・なし) → 電子音の細かい設定 → 1 クールの回数と間 → (続けて鳴らす警告は)鳴らし方と繰り返す間 → 試聴
//
//   SoundCueEditor { category: "alert"; profile: {…}; ruleMode: true; showLoop: true; onEdit: (key, value) => … }
//
// 値は systemSound.resolvedCue(category, profile) で、「設定どおり」の項目を今の設定で埋めて出す。
// 変えた値は、この部品が書き換えず edit(key, value) で知らせる(他の設定部品と同じ。受けた側が保存する)。
// edit の key:
//   "sound"        音の id(ruleMode のとき、空 = 設定どおり)
//   "synth.<項目>"  電子音の設定(waveform / frequency / frequency2 / pulseMs / fadeMs / volume)
//   "count" "gapMs" 1 クールの回数・間(電子音は音の数・音と音の間)
//   "loop"         "interval" / "continuous"(ruleMode のとき、空 = 設定どおり)
//   "intervalMs"   繰り返す間[ms]
//   "applyPreset"  電子音のプリセット(下の presets の 1 件。{ waveform, frequency, frequency2, pulses, pulseMs, gapMs, fadeMs, interval, continuous })
//   "reset"        ruleMode のとき、このルールの音の指定を全部「設定どおり」へ戻す
// 設定を変えると、少し待ってから試しに鳴らす(＋−を連打・長押ししている間は鳴らさない)。
import QtQuick
import OpenCruise

Column {
    id: ed

    /// "click" / "start" / "alert" / "caution"
    property string category: "alert"
    /// 今のプロファイル(全体の設定のときは空。ルールのときはルールの音の指定)
    property var profile: ({})
    /// true: ルールの音(「設定どおり」を選べる・設定どおりへ戻せる)。false: 設定 > 音 の全体の設定
    property bool ruleMode: false
    /// 続けて鳴らす警告の鳴らし方(間をあけて繰り返す・ずっと)の行を出すか
    property bool showLoop: false
    property string soundLabel: "音の種類"
    property string soundDescription: "選ぶと試しに鳴らします"
    signal edit(string key, var value)

    readonly property bool hasSynth: category === "alert" || category === "caution"
    // 設定どおりの項目を今の設定で埋めた値(設定が変わると読み直す)
    readonly property var cue: {
        systemSound.revision; systemSound.synth; systemSound.cautionSynth; systemSound.alertInterval; systemSound.alertContinuous
        return systemSound.resolvedCue(category, profile)
    }
    readonly property bool isSynth: cue.isSynth === true
    readonly property int maxIntervalMs: ruleMode ? 3600000 : 10000
    width: parent ? parent.width : 0

    // 電子音のプリセット(警告音・注意音で別。interval / continuous は警告音だけ)
    readonly property var presets: category === "alert" ? [
        { name: "ピピッ",       waveform: 0, frequency: 2000, frequency2: 0,   pulses: 2, pulseMs: 90,  gapMs: 70, fadeMs: 4,  interval: 1400, continuous: false },
        { name: "ピー",         waveform: 0, frequency: 2400, frequency2: 0,   pulses: 1, pulseMs: 500, gapMs: 0,  fadeMs: 8,  interval: 1500, continuous: false },
        { name: "ピポピポ",     waveform: 0, frequency: 960,  frequency2: 770, pulses: 4, pulseMs: 160, gapMs: 20, fadeMs: 6,  interval: 1600, continuous: false },
        { name: "速い連打",     waveform: 1, frequency: 3000, frequency2: 0,   pulses: 3, pulseMs: 50,  gapMs: 50, fadeMs: 2,  interval: 700,  continuous: false },
        { name: "チャイム",     waveform: 2, frequency: 1300, frequency2: 1000, pulses: 2, pulseMs: 260, gapMs: 40, fadeMs: 12, interval: 2200, continuous: false },
        { name: "ずっとピーー", waveform: 0, frequency: 2400, frequency2: 0,   pulses: 1, pulseMs: 500, gapMs: 0,  fadeMs: 0,  interval: 1400, continuous: true },
        { name: "ずっとピーポー", waveform: 0, frequency: 960, frequency2: 770, pulses: 2, pulseMs: 300, gapMs: 0,  fadeMs: 0,  interval: 1400, continuous: true }
    ] : [
        { name: "ピッ",         waveform: 0, frequency: 1500, frequency2: 0,   pulses: 1, pulseMs: 140, gapMs: 0,  fadeMs: 6,  interval: 0, continuous: false },
        { name: "ピピッ",       waveform: 0, frequency: 1800, frequency2: 0,   pulses: 2, pulseMs: 80,  gapMs: 60, fadeMs: 5,  interval: 0, continuous: false },
        { name: "ポーン",       waveform: 0, frequency: 880,  frequency2: 0,   pulses: 1, pulseMs: 380, gapMs: 0,  fadeMs: 20, interval: 0, continuous: false },
        { name: "ピッポ(上がる)", waveform: 0, frequency: 1000, frequency2: 1250, pulses: 2, pulseMs: 120, gapMs: 40, fadeMs: 12, interval: 0, continuous: false },
        { name: "チャイム(下がる)", waveform: 2, frequency: 1320, frequency2: 990, pulses: 2, pulseMs: 200, gapMs: 30, fadeMs: 10, interval: 0, continuous: false }
    ]

    // 音の一覧(ruleMode の先頭は「設定どおり」)
    readonly property var options: {
        systemSound.revision
        const list = []
        if (ruleMode) list.push({ id: "", name: "設定どおり" })
        for (const o of systemSound.soundOptions(category))
            list.push({ id: o.id, name: o.folder === "" ? o.name : o.name + "(" + o.folder + ")" })
        return list
    }
    readonly property int soundIndex: {
        systemSound.revision
        const id = profile.sound || (ruleMode ? "" : systemSound.selectedSound(category))
        const i = options.findIndex(o => o.id === id)
        return i < 0 ? (ruleMode ? 0 : -1) : i
    }
    readonly property bool usesMp3: String(cue.sound || "").toLowerCase().endsWith(".mp3")
    readonly property bool overridden: {
        for (const k of ["sound", "synth", "count", "gapMs", "loop", "intervalMs"])
            if (profile[k] !== undefined && profile[k] !== "" && profile[k] !== null) return true
        return false
    }

    function change(key, value) {
        edit(key, value)
        previewTimer.restart()
    }
    Timer { id: previewTimer; interval: 450; onTriggered: systemSound.previewCue(ed.category, ed.profile) }

    SettingsRow {
        label: ed.soundLabel
        description: ed.soundDescription
        stacked: true
        SettingsDeviceList {
            model: ed.options.map(o => o.name)
            currentIndex: ed.soundIndex
            onPicked: (i) => ed.change("sound", ed.options[i].id)
        }
    }

    // ---- 電子音 ----
    SettingsRow {
        visible: ed.isSynth
        label: "電子音のプリセット"
        description: "電子音の設定をまとめて切り替えます" + (ed.category === "alert" ? "(鳴らし方・繰り返す間も)" : "")
                     + "。選ぶと試しに鳴らします"
        stacked: true
        SettingsChoice {
            model: ed.presets.map(p => p.name)
            currentIndex: -1
            onPicked: (i) => ed.change("applyPreset", ed.presets[i])
        }
    }
    SettingsRow {
        visible: ed.isSynth
        label: "波形"
        description: "サインはやわらかい音、矩形・のこぎりは鋭く目立つ音、三角はその中間です"
        stacked: true
        SettingsChoice {
            model: ["サイン", "矩形", "三角", "のこぎり"]
            currentIndex: ed.isSynth ? ed.cue.synth.waveform : -1
            onPicked: (i) => ed.change("synth.waveform", i)
        }
    }
    SettingsRow {
        visible: ed.isSynth
        label: "音の高さ"
        description: ed.category === "alert" ? "1 音目の高さ。2000 Hz 前後が車内でも聞き取りやすい高さです"
                                             : "1 音目の高さ。警告音より低め・短めにすると、注意と警告を聞き分けやすくなります"
        WSStepper {
            value: ed.isSynth ? ed.cue.synth.frequency : 0
            from: 200; to: 6000; step: 50; suffix: " Hz"
            onMoved: (v) => ed.change("synth.frequency", v)
        }
    }
    SettingsRow {
        visible: ed.isSynth
        label: "2 音目の高さ"
        description: "0 にすると 1 音目と同じ高さ。違う高さにすると、1 音ごとに交互に鳴らします(ピポピポ)"
        WSStepper {
            value: ed.isSynth ? ed.cue.synth.frequency2 : 0
            from: 0; to: 6000; step: 50; suffix: " Hz"
            onMoved: (v) => ed.change("synth.frequency2", v)
        }
    }
    SettingsRow {
        visible: ed.isSynth
        label: "1 音の長さ"
        WSStepper {
            value: ed.isSynth ? ed.cue.synth.pulseMs : 0
            from: 20; to: 1000; step: 10; suffix: " ms"
            onMoved: (v) => ed.change("synth.pulseMs", v)
        }
    }
    SettingsRow {
        visible: ed.isSynth
        label: "立ち上がり・消え際"
        description: "音の頭と終わりをなめらかにする長さ。0 にすると「プツッ」とした鋭い音になります"
        WSStepper {
            value: ed.isSynth ? ed.cue.synth.fadeMs : 0
            from: 0; to: 50; step: 1; suffix: " ms"
            onMoved: (v) => ed.change("synth.fadeMs", v)
        }
    }
    SettingsRow {
        visible: ed.isSynth
        label: "電子音の音量"
        description: "システムの音量に、さらにこの割合を掛けます"
        stacked: true
        SettingsSlider {
            value: ed.isSynth ? ed.cue.synth.volume : 0
            from: 10
            onMoved: (v) => ed.edit("synth.volume", v)
            onReleased: { ed.edit("synth.volume", value); previewTimer.restart() }
        }
    }

    // ---- 1 クール(回数と間) ----
    SettingsRow {
        label: ed.isSynth ? "音の数(1 クール)" : "鳴らす回数(1 クール)"
        description: ed.isSynth ? "1 クールに鳴らす音の数"
                                : "1 クールに同じ音を何回鳴らすか。回数の間は下の「回数の間」だけあけます"
                                  + (ed.usesMp3 ? "(MP3 は回数ぶん続けて繰り返すだけで、間は入りません)" : "")
        WSStepper {
            value: ed.cue.count
            from: 1; to: 16; step: 1; suffix: " 回"
            onMoved: (v) => ed.change("count", v)
        }
    }
    SettingsRow {
        visible: ed.cue.count > 1 && !ed.usesMp3
        label: ed.isSynth ? "音と音の間" : "回数の間"
        description: "1 クールの中で、音と音の間にあける時間"
        WSStepper {
            value: ed.cue.gapMs
            from: 0; to: ed.isSynth ? 1000 : 3000; step: ed.isSynth ? 10 : 50; suffix: " ms"
            onMoved: (v) => ed.change("gapMs", v)
        }
    }

    // ---- 続けて鳴らす警告の鳴らし方 ----
    SettingsRow {
        visible: ed.showLoop
        label: "出ている間の鳴らし方"
        description: "「間をあけて繰り返す」: 1 クール鳴らして、鳴り終わってから決めた間をあけて、また 1 クール。"
                     + "「途切れずにずっと」: 1 クールを途切れずに繰り返し続けます"
                     + (ed.ruleMode ? "。「設定どおり」は 設定 > 音 > 効果音 の警告音のとおりです" : "")
        stacked: true
        SettingsChoice {
            readonly property var ids: ed.ruleMode ? ["", "interval", "continuous"] : ["interval", "continuous"]
            model: ed.ruleMode ? ["設定どおり", "間をあけて繰り返す", "途切れずにずっと"] : ["間をあけて繰り返す", "途切れずにずっと"]
            currentIndex: ed.ruleMode ? Math.max(0, ids.indexOf(ed.profile.loop || ""))
                                      : (ed.cue.loop === "continuous" ? 1 : 0)
            onPicked: (i) => ed.change("loop", ids[i])
        }
    }
    SettingsRow {
        visible: ed.showLoop && ed.cue.loop === "interval"
        label: "繰り返す間"
        description: "1 クールが鳴り終わってから、次の 1 クールを鳴らし始めるまでの時間"
        stacked: true
        SettingsChoice {
            readonly property var values: ed.ruleMode ? [500, 1000, 2000, 5000, 10000, 30000, 60000, 300000]
                                                      : [500, 1000, 1400, 2000, 3000, 5000, 10000]
            model: values.map(v => v < 1000 ? (v / 1000) + " 秒" : v < 60000 ? (v / 1000) + " 秒" : (v / 60000) + " 分")
            currentIndex: values.indexOf(ed.cue.intervalMs)
            onPicked: (i) => ed.change("intervalMs", values[i])
        }
    }
    SettingsRow {
        visible: ed.showLoop && ed.cue.loop === "interval"
        label: "繰り返す間(細かく)"
        WSStepper {
            value: ed.cue.intervalMs / 1000
            from: 0.1; to: ed.maxIntervalMs / 1000; step: 0.5; decimals: 1; suffix: " 秒"
            onMoved: (v) => ed.change("intervalMs", Math.max(100, Math.round(v * 1000)))
        }
    }

    // ---- 試聴・設定どおりへ戻す ----
    SettingsRow {
        label: "試しに鳴らす"
        description: "1 クールの長さ: " + ed.cue.durationMs + " ms"
                     + (ed.showLoop ? (ed.cue.loop === "continuous" ? "(出ている間は、これを途切れずに繰り返します)"
                                       : "(出ている間は、鳴り終わってから " + (ed.cue.intervalMs / 1000) + " 秒あけて繰り返します)") : "")
        ActionButton {
            text: "鳴らす"
            onClicked: systemSound.previewCue(ed.category, ed.profile)
        }
    }
    SettingsRow {
        visible: ed.ruleMode && ed.overridden
        label: "この警告の音を設定どおりに戻す"
        description: "音の種類・電子音・回数・間・鳴らし方の、このルールだけの指定を消して、設定 > 音 > 効果音 のとおりにします"
        ActionButton {
            text: "戻す"
            onClicked: ed.edit("reset", true)
        }
    }
}
