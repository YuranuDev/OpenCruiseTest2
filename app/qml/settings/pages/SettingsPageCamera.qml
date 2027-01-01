// 設定「カメラ・レース > バックカメラ」: バックカメラ(バック信号での自動切り替え・使うカメラ・映し方)。
// バック信号は今はダミーだけ(キーボードの Ctrl+Shift+R か、下のスイッチ)。将来は外部マイコンから受ける。
import QtQuick
import OpenCruise

SettingsPage {
    Component.onCompleted: reverseCamera.refreshDevices()

    SettingsSection {
        title: "バックカメラ"
        icon: "videocam"

        SettingsRow {
            label: "バックで自動で切り替える"
            description: "バック信号が入ると、どの画面でもカメラの映像に切り替えます"
            SettingsSwitch {
                checked: reverseCamera.autoSwitch
                onToggled: (value) => reverseCamera.autoSwitch = value
            }
        }
        SettingsRow {
            label: "元の画面に戻るまで"
            description: "バック信号が切れてから戻るまでの時間。切り返しで何度も切り替わらないようにします"
            SettingsChoice {
                readonly property var secs: [0, 1, 2, 3, 5]
                model: ["すぐ", "1 秒", "2 秒", "3 秒", "5 秒"]
                currentIndex: secs.indexOf(reverseCamera.returnDelay)
                onPicked: (i) => reverseCamera.returnDelay = secs[i]
            }
        }
        SettingsRow {
            label: "映像を確認"
            description: "バック信号に関係なく、今の設定でカメラの映像を出します(右上の「確認を終わる」で戻ります)"
            ActionButton {
                text: "映像を確認"
                onClicked: reverseCamera.setPreview(true)
            }
        }
    }

    SettingsSection {
        title: "使うカメラ"
        icon: "mdi:video-input-component"

        SettingsRow {
            label: "カメラ"
            description: "UVC で認識されるキャプチャーボード・USB カメラから選びます。「自動」は最初に見つかったカメラです"
            stacked: true
            SettingsDeviceList {
                model: reverseCamera.deviceNames
                currentIndex: reverseCamera.deviceIndex
                onPicked: (i) => reverseCamera.deviceIndex = i
            }
        }
        SettingsNote {
            visible: reverseCamera.missingDevice !== ""
            color: Theme.warn
            text: "選んでいたカメラ「" + reverseCamera.missingDevice + "」が見つかりません。つなぐと自動で使います(ほかのカメラには替えません)"
        }
        SettingsNote {
            visible: reverseCamera.deviceNames.length <= 1
            text: "カメラが見つかりません。キャプチャーボード・USB カメラをつなぐと、ここに出ます"
        }
        SettingsInfoRow {
            visible: reverseCamera.cameraState === "active"
            label: "使用中"
            value: reverseCamera.activeDescription
        }
        SettingsRow {
            label: "一覧を読み直す"
            ActionButton {
                text: "読み直す"
                onClicked: reverseCamera.refreshDevices()
            }
        }
    }

    SettingsSection {
        title: "映し方"
        icon: "tune"

        SettingsRow {
            label: "左右反転"
            description: "カメラが鏡像(ミラー)で出力しない場合にオンにします。バックカメラは通常、鏡像で映します"
            SettingsSwitch {
                checked: reverseCamera.mirror
                onToggled: (value) => reverseCamera.mirror = value
            }
        }
        SettingsRow {
            label: "アシスト線"
            description: "距離の目安の線(赤 0.5 m まで・黄 1 m まで・緑はその先)を重ねます"
                         + (reverseCamera.guide.adjusted ? "" : "。まだ合わせていないので、距離は正しくありません")
            SettingsSwitch {
                checked: reverseCamera.guides
                onToggled: (value) => reverseCamera.guides = value
            }
        }
        SettingsRow {
            visible: reverseCamera.guides
            label: "線を合わせる"
            description: "車の後ろの地面に、幅と距離の分かる目印を置き、映像の上で 4 つの角を指で合わせます。バック中も画面右下のボタンで変えられます"
            ActionButton {
                text: "線を合わせる"
                onClicked: reverseCamera.openAdjust()
            }
        }
        SettingsRow {
            visible: reverseCamera.guides
            label: "ハンドルに合わせて曲げる"
            description: "舵角が分かるとき、下がる道すじに線を曲げます。オフなら、いつもまっすぐです"
            SettingsSwitch {
                checked: reverseCamera.guideSteer
                onToggled: (value) => reverseCamera.guideSteer = value
            }
        }
        SettingsRow {
            label: "表示のしかた"
            SettingsChoice {
                model: ["全体を表示", "画面を埋める"]
                currentIndex: reverseCamera.fill ? 1 : 0
                onPicked: (i) => reverseCamera.fill = i === 1
            }
        }
        SettingsRow {
            label: "すぐに映す"
            description: "カメラを常に動かしておき、バックに入れたらすぐに映します(電力・CPU を少し多く使います)。"
                         + "オフなら、バックに入れてからカメラを動かします(映るまで少し待つことがあります)"
            SettingsSwitch {
                checked: reverseCamera.keepWarm
                onToggled: (value) => reverseCamera.keepWarm = value
            }
        }
    }

    SettingsSection {
        title: "舵角(ハンドルの角度)"
        icon: "mdi:steering"

        SettingsRow {
            label: "使う値"
            description: "「自動」は、車から取れた舵角 → ジャイロからの推定 → ダミー の順に、あるものを使います。"
                         + "車・ジャイロ(外付けセンサー)との通信はまだ無いので、今は下のダミーをオンにしたときだけ値があります"
            SettingsChoice {
                model: ["自動", "車の舵角", "ジャイロから推定"]
                currentIndex: motion.steerSource
                onPicked: (i) => motion.steerSource = i
            }
        }
        SettingsInfoRow {
            label: "今の舵角"
            value: ({ none: "データなし", sensor: "車の舵角 ", gyro: "ジャイロから推定 ", mock: "ダミー " })[motion.steerOrigin]
                   + (motion.steerAvailable ? (motion.steeringWheelDeg >= 0 ? "右 " : "左 ") + Math.abs(motion.steeringWheelDeg).toFixed(0) + "°" : "")
        }
        SettingsRow {
            label: "中央の位置"
            description: "ハンドルをまっすぐにして押すと、今の値を中央として覚えます(今のずれ " + motion.steerCenter.toFixed(1) + "°)"
            enabled: motion.steerOrigin === "sensor"
            opacity: enabled ? 1 : 0.5
            ActionButton {
                text: "今の位置を中央にする"
                onClicked: motion.centerSteering()
            }
        }
        SettingsRow {
            label: "ギア比"
            description: "ハンドルの角度 ÷ 前輪の角度。ロックからロックまでの角度を、前輪の切れ角の合計で割った値です(軽自動車はおよそ 16〜20)"
            WSStepper {
                value: motion.steerRatio; from: 8; to: 30; step: 0.5; decimals: 1
                onMoved: (v) => motion.steerRatio = v
            }
        }
        SettingsRow {
            label: "ホイールベース"
            WSStepper {
                value: motion.wheelbase; from: 1.5; to: 4; step: 0.01; decimals: 2; suffix: " m"
                onMoved: (v) => motion.wheelbase = v
            }
        }
        SettingsRow {
            label: "舵角の左右を入れ替える"
            description: "ハンドルを右に切って、線が左へ曲がるときにオンにします"
            SettingsSwitch { checked: motion.steerInvert; onToggled: (value) => motion.steerInvert = value }
        }
        SettingsRow {
            label: "ジャイロの左右を入れ替える"
            description: "推定で、線が逆へ曲がるときにオンにします(センサーの取り付け向きで変わります)"
            SettingsSwitch { checked: motion.yawInvert; onToggled: (value) => motion.yawInvert = value }
        }
        SettingsRow {
            label: "ダミーの舵角・位置"
            description: "動きを確かめるためのものです。オンにすると、ダミーの車のデータを使っている間、舵角・ジャイロ・位置(軌跡)もダミーを作ります。本物の値が来たら、そちらを使います"
            SettingsSwitch { checked: motion.mockMotion; onToggled: (value) => motion.mockMotion = value }
        }
    }

    SettingsSection {
        title: "バック信号"
        icon: "mdi:car-back"

        SettingsRow {
            label: "入力元"
            description: reverseCamera.signalSource === 1
                         ? "外部マイコンからのバック信号を使います(外部マイコンとの通信はまだ無いので、今はバックになりません)"
                         : "ダミーのバック信号を使います(下のスイッチか Ctrl+Shift+R で入/切)"
            SettingsChoice {
                model: ["ダミー", "外部マイコン"]
                currentIndex: reverseCamera.signalSource
                onPicked: (index) => reverseCamera.signalSource = index
            }
        }
        SettingsRow {
            visible: reverseCamera.signalSource === 0
            label: "ダミーのバック信号"
            description: "キーボードの Ctrl+Shift+R でも入/切できます"
            SettingsSwitch {
                checked: reverseCamera.mockReverse
                onToggled: (value) => reverseCamera.mockReverse = value
            }
        }
        SettingsInfoRow {
            label: "今の状態"
            value: reverseCamera.reverse ? "バック(R)" : "バックではない"
            valueColor: reverseCamera.reverse ? Theme.error : Theme.textPrimary
        }
    }
}
