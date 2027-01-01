// 初期セットアップ(初回の起動で、起動画面のあとに出す。設定 > システム > 初期セットアップ からも開ける)。
//   機器の確認 → 音(テスト) → Wi-Fi → 画面(明るさ・見た目) → 完了
// 機種ごとのドライバーと音の経路は、この画面より前に OS 側(opencruise-hwsetup)が自動で合わせている。ここでは結果を確かめる。
// 途中でやめても(「あとで」)、変えた設定はそのまま残る。済んだかどうかは hardwareSetup.done が覚える。
import QtQuick
import OpenCruise

Item {
    id: root
    property int step: 0
    readonly property real unit: Theme.uiScale
    readonly property var steps: [
        { icon: "laptop_chromebook", title: "機器の確認", page: devicesPage },
        { icon: "volume_up",         title: "音",         page: audioPage },
        { icon: "wifi",              title: "Wi-Fi",      page: networkPage },
        { icon: "brightness_medium", title: "画面",       page: displayPage },
        { icon: "check_circle",      title: "完了",       page: donePage }
    ]
    readonly property bool last: step === steps.length - 1
    function go(n) {
        hardwareSetup.stopMicTest()
        step = Math.max(0, Math.min(steps.length - 1, n))
    }
    function finish() { hardwareSetup.finish() }

    Rectangle { anchors.fill: parent; color: Theme.background }
    MouseArea { anchors.fill: parent }   // 背後の画面を操作させない

    // ---- 見出し ----
    Text {
        id: heading
        anchors { left: parent.left; top: parent.top; leftMargin: Theme.margin * 1.5; topMargin: Theme.margin }
        height: 60 * root.unit
        verticalAlignment: Text.AlignVCenter
        font.family: Theme.fontFamily
        font.pixelSize: 34 * root.unit
        font.bold: true
        color: Theme.textPrimary
        text: "初期セットアップ"
    }
    ActionButton {
        anchors { right: parent.right; rightMargin: Theme.margin; verticalCenter: heading.verticalCenter }
        visible: !root.last
        text: "あとで"
        onClicked: root.finish()
    }

    // ---- 左: 段階 ----
    Column {
        id: rail
        anchors { left: parent.left; leftMargin: Theme.margin; top: heading.bottom; topMargin: Theme.margin }
        width: 250 * root.unit
        spacing: 8 * root.unit
        Repeater {
            model: root.steps
            Rectangle {
                id: stepItem
                required property var modelData
                required property int index
                readonly property bool current: index === root.step
                width: rail.width
                height: 66 * root.unit
                radius: Theme.radius
                color: current ? Theme.accentFill : "transparent"
                MaterialIcon {
                    id: stepIcon
                    anchors { left: parent.left; leftMargin: 14 * root.unit; verticalCenter: parent.verticalCenter }
                    name: stepItem.index < root.step ? "check" : stepItem.modelData.icon
                    size: 30 * root.unit
                    color: stepItem.current ? Theme.textOnAccent : stepItem.index < root.step ? Theme.ok : Theme.textSecondary
                }
                Text {
                    anchors { left: stepIcon.right; leftMargin: 14 * root.unit; verticalCenter: parent.verticalCenter }
                    font.family: Theme.fontFamily
                    font.pixelSize: 24 * root.unit
                    font.bold: stepItem.current
                    color: stepItem.current ? Theme.textOnAccent : Theme.textSecondary
                    text: stepItem.modelData.title
                }
                MouseArea { anchors.fill: parent; onClicked: root.go(stepItem.index) }
            }
        }
    }

    // ---- 右: 中身 ----
    Loader {
        anchors { left: rail.right; leftMargin: Theme.margin; right: parent.right; rightMargin: Theme.margin
                  top: heading.bottom; topMargin: Theme.margin; bottom: buttons.top; bottomMargin: Theme.margin }
        sourceComponent: root.steps[root.step].page
    }

    Row {
        id: buttons
        anchors { right: parent.right; rightMargin: Theme.margin; bottom: parent.bottom; bottomMargin: Theme.margin }
        spacing: 14 * root.unit
        ActionButton { visible: root.step > 0; text: "戻る"; onClicked: root.go(root.step - 1) }
        ActionButton {
            width: Math.max(implicitWidth, 180 * root.unit)
            selected: true
            tint: Theme.accentFill
            text: root.last ? "はじめる" : "次へ"
            onClicked: root.last ? root.finish() : root.go(root.step + 1)
        }
    }

    Component {
        id: devicesPage
        SettingsPage {
            SettingsSection {
                title: hardwareSetup.available ? hardwareSetup.machine : "この PC"
                icon: hardwareSetup.chromebook ? "laptop_chromebook" : "computer"

                SettingsNote {
                    text: hardwareSetup.available
                          ? "この PC に合わせて、音のドライバーと音の経路を設定しました。機器の認識の状態は次のとおりです。"
                          : "この環境には、機種ごとの自動の設定(opencruise-hwsetup)が入っていません。音・Wi-Fi・画面は、このまま確かめられます。"
                }
                HardwareList { visible: hardwareSetup.available }
                SettingsNote { visible: hardwareSetup.audioNote !== ""; text: hardwareSetup.audioNote; color: Theme.warn }
                SettingsRow {
                    visible: hardwareSetup.available
                    label: "機器を調べ直す"
                    keepDescription: true
                    description: "USB の機器をつなぎ直したときなど"
                    ActionButton { text: hardwareSetup.busy ? "調べています…" : "調べる"; onClicked: hardwareSetup.rescan() }
                }
            }
        }
    }

    Component {
        id: audioPage
        SettingsPage {
            Component.onDestruction: hardwareSetup.stopMicTest()
            SettingsSection {
                title: "音を鳴らす"
                icon: "volume_up"

                SettingsNote { visible: hardwareSetup.audioNote !== ""; text: hardwareSetup.audioNote; color: Theme.warn }
                SettingsRow {
                    visible: hardwareSetup.canTest
                    label: "テスト"
                    keepDescription: true
                    description: audioSettings.headphonePlugged === 1 ? "ヘッドホンが挿さっています" : "左右から正しく聞こえるか確かめます"
                    Row {
                        spacing: 12 * root.unit
                        ActionButton { text: "左"; onClicked: hardwareSetup.playTest("left") }
                        ActionButton { text: "右"; onClicked: hardwareSetup.playTest("right") }
                        ActionButton { text: "両方"; onClicked: hardwareSetup.playTest("both") }
                    }
                }
                SettingsRow {
                    label: "音量"
                    SettingsSlider {
                        value: audioSettings.masterVolume
                        onMoved: (v) => audioSettings.masterVolume = v
                        onReleased: hardwareSetup.playTest("both")
                    }
                }
                SettingsRow {
                    label: "聞こえないときは、出力先を選ぶ"
                    keepDescription: true
                    description: "マップ・音楽・システムの音をまとめて変えます。別々にするときは、あとで 設定 > 音 > 音量・出力先 で選べます"
                    stacked: true
                    SettingsDeviceList {
                        model: audioSettings.outputNames
                        currentIndex: audioSettings.musicDeviceIndex
                        onPicked: (i) => {
                            audioSettings.mapDeviceIndex = i
                            audioSettings.musicDeviceIndex = i
                            audioSettings.systemDeviceIndex = i
                            hardwareSetup.playTest("both")
                        }
                    }
                }
            }
            SettingsSection {
                title: "マイク"
                icon: "mic"
                visible: hardwareSetup.canTest

                SettingsRow {
                    label: "テスト"
                    keepDescription: true
                    description: hardwareSetup.micError !== "" ? hardwareSetup.micError
                                 : hardwareSetup.micTesting ? "話すと、右のバーが動きます(録音は残しません)"
                                 : hardwareSetup.micPeak > 0.25 ? "音が入っていました" : "話して、入力を確かめます"
                    Row {
                        spacing: 16 * root.unit
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 260 * root.unit
                            height: 18 * root.unit
                            radius: height / 2
                            color: Theme.background
                            border.width: 1
                            border.color: Theme.panelBorder
                            Rectangle {
                                width: Math.max(parent.height, parent.width * hardwareSetup.micLevel)
                                visible: hardwareSetup.micLevel > 0.02
                                height: parent.height
                                radius: height / 2
                                color: hardwareSetup.micLevel > 0.95 ? Theme.warn : Theme.ok
                            }
                        }
                        ActionButton {
                            text: hardwareSetup.micTesting ? "止める" : "始める"
                            onClicked: hardwareSetup.micTesting ? hardwareSetup.stopMicTest() : hardwareSetup.startMicTest()
                        }
                    }
                }
                SettingsRow {
                    label: "動かないときは、入力元を選ぶ"
                    stacked: true
                    SettingsDeviceList {
                        model: audioSettings.inputNames
                        currentIndex: audioSettings.micDeviceIndex
                        onPicked: (i) => { hardwareSetup.stopMicTest(); audioSettings.micDeviceIndex = i }
                    }
                }
            }
        }
    }

    Component { id: networkPage; SettingsPageNetwork {} }

    Component {
        id: displayPage
        SettingsPage {
            SettingsSection {
                title: "明るさ"
                icon: "brightness_medium"
                SettingsRow {
                    label: "昼"
                    keepDescription: true
                    description: brightnessController.nightMode ? "昼の表示になったときの明るさ" : "今の画面にすぐ反映します"
                    SettingsSlider {
                        from: brightnessController.minimum
                        iconName: "brightness_high"; iconMinName: "brightness_low"
                        value: brightnessController.dayBrightness
                        onMoved: (v) => brightnessController.dayBrightness = v
                    }
                }
                SettingsRow {
                    label: "夜"
                    keepDescription: true
                    description: brightnessController.nightMode ? "今の画面にすぐ反映します" : "ライトを点けて夜の表示になったときの明るさ"
                    SettingsSlider {
                        from: brightnessController.minimum
                        iconName: "brightness_high"; iconMinName: "brightness_low"
                        value: brightnessController.nightBrightness
                        onMoved: (v) => brightnessController.nightBrightness = v
                    }
                }
            }
            SettingsSection {
                title: "見た目"
                icon: "palette"
                SettingsRow {
                    label: "テーマ"
                    keepDescription: true
                    description: "昼と夜の両方に使います。色・壁紙は、あとで 設定 > 画面と見た目 > 見た目 で細かく変えられます"
                    stacked: true
                    SettingsChoice {
                        model: ["シンプル", "クラシック"]
                        currentIndex: themeSettings.dayProfile.style === "classic" ? 1 : 0
                        onPicked: (i) => {
                            const style = i === 1 ? "classic" : "simple"
                            themeSettings.dayProfile = Object.assign({}, themeSettings.dayProfile, { style: style })
                            themeSettings.nightProfile = Object.assign({}, themeSettings.nightProfile, { style: style })
                        }
                    }
                }
                SettingsRow {
                    label: "画面の向き"
                    SettingsChoice {
                        model: ["0°", "90°", "180°", "270°"]
                        currentIndex: displaySettings.rotation / 90
                        onPicked: (i) => displaySettings.rotation = i * 90
                    }
                }
            }
        }
    }

    Component {
        id: donePage
        SettingsPage {
            SettingsSection {
                title: "準備ができました"
                icon: "check_circle"
                SettingsInfoRow {
                    label: "音"
                    value: audioSettings.outputNames[audioSettings.musicDeviceIndex] || "--"
                    valueColor: hardwareSetup.audioState === "warn" || hardwareSetup.audioState === "none" ? Theme.warn : Theme.textPrimary
                }
                SettingsInfoRow { label: "Wi-Fi"; value: wifi.connectedSsid !== "" ? wifi.connectedSsid : "つないでいません" }
                SettingsInfoRow { label: "明るさ"; value: "昼 " + brightnessController.dayBrightness + " % ・ 夜 " + brightnessController.nightBrightness + " %" }
                SettingsNote { text: "この画面は、設定 > システム > 初期セットアップ からいつでも開けます。" }
            }
        }
    }
}
