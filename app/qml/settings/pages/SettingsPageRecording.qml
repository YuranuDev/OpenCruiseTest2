// 設定「カメラ・レース > カメラ・録画」: カメラ画面(CameraStudioScreen)で録る動画の形式と、保存先。
// カメラ 1 台ずつの解像度・fps は、カメラ画面で置いたカメラを選んで決める(ここは録画する動画の形式)。
import QtQuick
import OpenCruise

SettingsPage {
    id: page
    Component.onCompleted: { cameraStudio.refreshRecordings(); cameraStudio.refreshUsb() }

    function sizeText(bytes) {
        if (bytes >= 1024 * 1024 * 1024) return (bytes / 1024 / 1024 / 1024).toFixed(1) + " GB"
        return Math.round(bytes / 1024 / 1024) + " MB"
    }
    // 手動の解像度の候補(16:9)
    readonly property var sizes: [
        { w: 640, h: 360 }, { w: 854, h: 480 }, { w: 1280, h: 720 }, { w: 1600, h: 900 }, { w: 1920, h: 1080 }
    ]
    readonly property int sizeIndex: {
        for (let i = 0; i < sizes.length; ++i)
            if (sizes[i].w === cameraStudio.manualWidth && sizes[i].h === cameraStudio.manualHeight) return i
        return -1
    }

    SettingsSection {
        title: "録画する動画"
        icon: "movie"

        SettingsNote {
            visible: !cameraStudio.available
            color: Theme.warn
            text: "この環境では録画できません(GStreamer の H.264 エンコーダーか MP4 の書き出しが見つかりません)。カメラの映像を見ることはできます"
        }
        SettingsRow {
            label: "決め方"
            description: "プリセットから選ぶか、解像度・fps・ビットレートを自分で決めます"
            SettingsChoice {
                model: ["プリセット", "手動"]
                currentIndex: cameraStudio.videoManual ? 1 : 0
                onPicked: (i) => cameraStudio.videoManual = i === 1
            }
        }
        SettingsRow {
            visible: !cameraStudio.videoManual
            label: "プリセット"
            stacked: true
            SettingsDeviceList {
                model: cameraStudio.presets.map(p => p.label + "(" + (p.bitrate / 1000).toFixed(1) + " Mbps)")
                currentIndex: cameraStudio.presets.findIndex(p => p.id === cameraStudio.videoPreset)
                onPicked: (i) => cameraStudio.videoPreset = cameraStudio.presets[i].id
            }
        }
        SettingsRow {
            visible: cameraStudio.videoManual
            label: "解像度"
            description: "幅と高さを細かく決めるときは、下の「幅」「高さ」で"
            stacked: true
            SettingsChoice {
                model: page.sizes.map(s => s.w + "×" + s.h)
                currentIndex: page.sizeIndex
                onPicked: (i) => { cameraStudio.manualWidth = page.sizes[i].w; cameraStudio.manualHeight = page.sizes[i].h }
            }
        }
        SettingsRow {
            visible: cameraStudio.videoManual
            label: "幅"
            WSStepper { value: cameraStudio.manualWidth; from: 160; to: 3840; step: 16; suffix: " px"; onMoved: (v) => cameraStudio.manualWidth = v }
        }
        SettingsRow {
            visible: cameraStudio.videoManual
            label: "高さ"
            WSStepper { value: cameraStudio.manualHeight; from: 120; to: 2160; step: 8; suffix: " px"; onMoved: (v) => cameraStudio.manualHeight = v }
        }
        SettingsRow {
            visible: cameraStudio.videoManual
            label: "フレームレート"
            WSStepper { value: cameraStudio.manualFps; from: 1; to: 60; step: 1; suffix: " fps"; onMoved: (v) => cameraStudio.manualFps = v }
        }
        SettingsRow {
            visible: cameraStudio.videoManual
            label: "ビットレート"
            description: "大きいほどきれいで、ファイルも大きくなります(1 Mbps で 1 分あたり約 7.5 MB)"
            WSStepper { value: cameraStudio.manualBitrate / 1000; from: 0.5; to: 20; step: 0.5; decimals: 1; suffix: " Mbps"
                        onMoved: (v) => cameraStudio.manualBitrate = Math.round(v * 1000) }
        }
        SettingsInfoRow {
            label: "今の形式"
            value: cameraStudio.videoWidth + "×" + cameraStudio.videoHeight + "  " + cameraStudio.videoFps + " fps  "
                   + (cameraStudio.videoBitrate / 1000).toFixed(1) + " Mbps(1 分あたり約 "
                   + Math.round(cameraStudio.videoBitrate * 60 / 8 / 1000) + " MB)"
        }
        SettingsInfoRow {
            visible: cameraStudio.available
            label: "エンコーダー"
            value: cameraStudio.encoderName + (cameraStudio.encoderName.indexOf("va") === 0 ? "(GPU)" : "(CPU)")
        }
    }

    SettingsSection {
        title: "録音・記録"
        icon: "mic"

        SettingsRow {
            label: "車内の音を録音する"
            description: cameraStudio.audioAvailable ? "マイク(設定 > 音 > マイク で選んだもの)の音を動画に入れます。同乗者の会話も入ります。カメラ画面のマイクのボタンでも切り替えられます"
                                                     : "この環境では録音できません(音のエンコーダーが見つかりません)。動画だけを録画します"
            SettingsSwitch {
                enabled: cameraStudio.audioAvailable
                opacity: enabled ? 1 : 0.5
                checked: cameraStudio.recordAudio && cameraStudio.audioAvailable
                onToggled: (value) => cameraStudio.recordAudio = value
            }
        }
        SettingsRow {
            label: "軌跡と車のデータを残す"
            description: "動画と同じ名前で、走った軌跡(.gpx。地図アプリで開けます)と、車速・回転数など(.csv。表計算ソフトで開けます)を保存します。動画と一緒に書き出し・削除します"
            SettingsSwitch {
                checked: cameraStudio.recordLog
                onToggled: (value) => cameraStudio.recordLog = value
            }
        }
        SettingsRow {
            label: "地点を通ったらラップを区切る"
            keepDescription: true
            description: cameraStudio.lapPointSet ? "カメラ画面で決めた地点を通るたびに、ラップを区切ります" : "カメラ画面で「タイマー(ラップ)」を置き、その設定で地点を決めると使えます"
            SettingsSwitch {
                checked: cameraStudio.lapAuto
                onToggled: (value) => cameraStudio.lapAuto = value
            }
        }
    }

    SettingsSection {
        title: "保存先"
        icon: "save"

        SettingsRow {
            label: "保存のしかた"
            description: "本体に保存して、あとでカメラ画面から USB メモリへ書き出すか、最初から USB メモリに保存します"
            stacked: true
            SettingsChoice {
                model: ["本体に保存してから書き出す", "最初から USB メモリに保存"]
                currentIndex: cameraStudio.storageMode
                onPicked: (i) => cameraStudio.storageMode = i
            }
        }
        SettingsNote {
            visible: cameraStudio.storageMode === 1 && cameraStudio.usbTargets.length === 0
            color: Theme.warn
            text: "書き込める USB メモリが見つかりません。USB メモリを挿すと、その中の OpenCruise フォルダに保存します"
        }
        SettingsRow {
            label: "ファイルを分ける"
            description: "長く録るとき、決めた時間ごとに次のファイルへ切り替えます(1 本が大きくなりすぎないように)"
            SettingsChoice {
                readonly property var mins: [0, 1, 3, 5, 10, 30]
                model: ["分けない", "1 分", "3 分", "5 分", "10 分", "30 分"]
                currentIndex: mins.indexOf(cameraStudio.segmentMinutes)
                onPicked: (i) => cameraStudio.segmentMinutes = mins[i]
            }
        }
        SettingsRow {
            label: "書き出したら本体から消す"
            description: "USB メモリへ書き出し終わったファイルを、本体から消します"
            SettingsSwitch {
                checked: cameraStudio.deleteAfterExport
                onToggled: (value) => cameraStudio.deleteAfterExport = value
            }
        }
        SettingsInfoRow {
            label: "本体の保存先"
            value: cameraStudio.internalDir + "(空き " + page.sizeText(cameraStudio.internalFree) + ")"
        }
        SettingsInfoRow {
            label: "USB メモリ"
            value: cameraStudio.usbTargets.length === 0 ? "なし"
                 : cameraStudio.usbTargets.map(u => u.device + "(空き " + page.sizeText(u.free) + ")").join("、")
        }
        SettingsNote {
            text: "空きが 300 MB を切ると録画を止めます。録画中のファイルは 1 秒ごとに区切って書くので、途中で電源が切れてもそこまでは再生できます"
        }
    }
}
