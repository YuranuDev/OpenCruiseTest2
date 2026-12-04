// 設定「音 > 効果音」: 操作音・起動音・警告音・注意音(systemSound)。
//   音ごとのカードに、音の種類(WAV・電子音・なし)・1 クール(何回鳴らすか・間)を並べる(部品は SoundCueEditor)。
//   警告音はさらに、出ている間の鳴らし方(間をあけて繰り返す / 途切れずにずっと)と繰り返す間。警告のルールごとの指定は、
//   設定 > 車両 > 警告・注意。ここの値は、ルールで「設定どおり」にした項目の既定になる。
//   USB メモリのファイルは、設定「表示と操作 > USB メモリから取り込み」から取り込める(フォルダ名 click / start / alert / caution で振り分け)。
import QtQuick
import OpenCruise

SettingsPage {
    // 1 つの音のカード(category = "click" / "start" / "alert" / "caution")
    component CueCard: SettingsSection {
        id: card
        property string category: "click"
        property string soundLabel: ""
        property string soundDescription: ""

        SoundCueEditor {
            category: card.category
            soundLabel: card.soundLabel
            soundDescription: card.soundDescription
            showLoop: card.category === "alert"
            onEdit: (key, value) => {
                const c = card.category
                const synthOn = systemSound.selectedSound(c) === "synth"
                if (key === "sound") {
                    systemSound.setSelectedSound(c, value)
                } else if (key.startsWith("synth.")) {
                    systemSound.setSynthValueFor(c, key.substring(6), value)
                } else if (key === "count") {
                    if (synthOn) systemSound.setSynthValueFor(c, "pulses", value); else systemSound.setSoundCount(c, value)
                } else if (key === "gapMs") {
                    if (synthOn) systemSound.setSynthValueFor(c, "gapMs", value); else systemSound.setSoundGapMs(c, value)
                } else if (key === "loop") {
                    systemSound.alertContinuous = value === "continuous"
                } else if (key === "intervalMs") {
                    systemSound.alertInterval = value
                } else if (key === "applyPreset") {
                    for (const k of ["waveform", "frequency", "frequency2", "pulseMs", "fadeMs"])
                        systemSound.setSynthValueFor(c, k, value[k])
                    systemSound.setSynthValueFor(c, "pulses", value.pulses)
                    systemSound.setSynthValueFor(c, "gapMs", value.gapMs)
                    if (c === "alert") {
                        systemSound.alertContinuous = value.continuous
                        systemSound.alertInterval = value.interval
                    }
                }
            }
        }
    }

    CueCard {
        title: "操作音"
        icon: "touch_app"
        category: "click"
        soundLabel: "操作音"
        soundDescription: "画面をタップしたときの音。選ぶと試しに鳴らします"
    }
    CueCard {
        title: "起動音"
        icon: "power_settings_new"
        category: "start"
        soundLabel: "起動音"
        soundDescription: "アプリの起動時に鳴らします(MP3 も選べます)。選ぶと試しに鳴らします"
    }
    CueCard {
        title: "警告音"
        icon: "warning"
        category: "alert"
        soundLabel: "警告音"
        soundDescription: "警告のルール(設定 > 車両 > 警告・注意)で「警告音を鳴らす」をオンにしたときに使います。選ぶと試しに鳴らします。"
                          + "どちらの鳴らし方でも、警告中のメーターか、ホーム画面の解除ボタンで止められます(ルールで消音できない設定にしたものは除く)"
    }
    CueCard {
        title: "注意音"
        icon: "info"
        category: "caution"
        soundLabel: "注意音"
        soundDescription: "注意になったときに 1 クールだけ鳴らします(設定 > 車両 > 警告・注意 の各ルールの「注意音を鳴らす」)。選ぶと試しに鳴らします"
    }

    SettingsSection {
        title: "効果音ファイル"
        icon: "folder"

        SettingsRow {
            label: "効果音フォルダを読み直す"
            description: "ユーザーフォルダの WAV・MP3 を追加・削除したあとに押します(USB メモリから取り込んだ分は、自動で読み直されます)"

            ActionButton {
                text: "読み直す"
                onClicked: systemSound.rescan()
            }
        }

        SettingsInfoRow { label: "ユーザーフォルダ"; value: systemSound.userSoundDirectory }
        SettingsInfoRow {
            label: "同梱フォルダ"
            value: systemSound.builtinSoundDirectory !== "" ? systemSound.builtinSoundDirectory : "見つかりません(既定の音だけ使えます)"
            valueColor: systemSound.builtinSoundDirectory !== "" ? Theme.textPrimary : Theme.warn
        }

        SettingsNote {
            text: "効果音は種類ごとのフォルダ(操作音 = click、起動音 = start、警告音 = alert、注意音 = caution)に入っている WAV ファイルから選べます。"
                  + "起動音だけは MP3 も選べます。ユーザーフォルダの click / start / alert / caution へファイルを置くと一覧に追加されます"
                  + "(操作音・警告音・注意音はすぐ鳴らすため WAV だけです)。"
                  + "「1 クールの回数」は WAV を回数ぶんつなげて鳴らします(MP3 は続けて繰り返すだけで、間は入りません)。"
                  + "警告音・注意音は、ファイルの代わりに「電子音」(ピッ・ピピッなどを自分で作る音)も選べます。"
                  + "USB メモリのファイルは、設定「表示と操作 > USB メモリから取り込み」から取り込めます。"
                  + "音量と出力先は「システム」の設定に従います。"
        }
    }
}
