// 設定「画面と見た目 > USB 取り込み」: USB メモリの画像(背景・飾り)と効果音(操作音・起動音・警告音・注意音)を取り込む。
//   imageImporter(ui/ImageImporter)が USB メモリを探してコピーする。取り込みはコピーなので、元のファイルは消えない。
//   USB メモリの中のフォルダ名で、取り込み先を自動で振り分けることもできる(backgrounds / decorations / click / start / alert / caution)。
import QtQuick
import OpenCruise

SettingsPage {
    id: page

    // 設定画面を開いたときに、画像フォルダを読み直し、USB メモリの中も探す
    Component.onCompleted: {
        themeSettings.refreshBackgroundImages()
        imageImporter.rescan()
    }

    // 選んだファイル(path → true)。候補が変わっても、今ある候補の分だけを数える(消えた分は自然に外れる)
    property var picked: ({})
    readonly property bool canImport: !imageImporter.scanning && !imageImporter.importing
                                      && updater.state !== "downloading" && updater.state !== "installing"
    readonly property var images: imageImporter.candidates.filter(c => c.type === "image")
    readonly property var sounds: imageImporter.candidates.filter(c => c.type === "sound")
    readonly property var kindNames: ({ background: "背景", decoration: "飾り", click: "操作音", start: "起動音", alert: "警告音", caution: "注意音" })

    function selectedOf(list) { return list.filter(c => picked[c.path] === true).map(c => c.path) }
    function setPicked(path, on) {
        const m = Object.assign({}, picked)
        if (on) m[path] = true; else delete m[path]
        picked = m
    }
    function setGroupPicked(list, on) {
        const m = Object.assign({}, picked)
        list.forEach(c => { if (on) m[c.path] = true; else delete m[c.path] })
        picked = m
    }
    function importTo(list, kind) {
        const paths = selectedOf(list)
        if (canImport && paths.length > 0) imageImporter.importFiles(paths, kind)
    }
    function sizeText(n) { return n >= 1048576 ? (n / 1048576).toFixed(1) + " MB" : Math.max(1, Math.round(n / 1024)) + " KB" }
    function suggestText(k) { return k === "" ? "" : kindNames[k] + "用のフォルダ" }
    function describe(c) {
        const where = c.folder !== "" ? c.device + "/" + c.folder : c.device
        const mp3 = c.file.toLowerCase().endsWith(".mp3") ? "MP3(起動音だけ)" : ""
        return [where, sizeText(c.size), mp3, suggestText(c.suggested)].filter(x => x !== "").join(" ・ ")
    }

    // 1 つの種類(画像 / 効果音)の一覧と操作
    component FileGroup: Column {
        id: grp
        property var list: []
        property string noun: ""            // 「画像」「効果音」
        property var targets: []            // [{ kind, text }] 取り込み先のボタン
        visible: list.length > 0
        width: parent ? parent.width : 0

        SettingsRow {
            id: pickRow
            label: grp.noun + "(" + grp.list.length + " 件)"
            keepDescription: true
            description: page.selectedOf(grp.list).length + " 件を選んでいます"
            stacked: true
            Flow {
                width: pickRow.width
                spacing: 12 * Theme.uiScale
                ActionButton { text: "すべて選ぶ"; onClicked: page.setGroupPicked(grp.list, true) }
                ActionButton { text: "選択を外す"; onClicked: page.setGroupPicked(grp.list, false) }
            }
        }
        Repeater {
            model: grp.list
            SettingsRow {
                required property var modelData
                label: modelData.file
                description: page.describe(modelData)
                SettingsSwitch {
                    checked: page.picked[modelData.path] === true
                    onToggled: (value) => page.setPicked(modelData.path, value)
                }
            }
        }
        SettingsRow {
            id: goRow
            label: "選んだ" + grp.noun + "を取り込む"
            description: page.selectedOf(grp.list).length > 0 ? "取り込み先を選んでください" : "取り込むものを上で選んでください"
            stacked: true
            Flow {
                width: goRow.width
                spacing: 12 * Theme.uiScale
                Repeater {
                    model: grp.targets
                    ActionButton {
                        required property var modelData
                        text: modelData.text
                        selected: true
                        opacity: page.canImport && page.selectedOf(grp.list).length > 0 ? 1 : 0.4
                        onClicked: page.importTo(grp.list, modelData.kind)
                    }
                }
            }
        }
    }

    // ---- 状態と全体の操作 ----
    SettingsSection {
        title: "USB メモリ"
        icon: "usb"

        SettingsNote {
            text: imageImporter.scanning ? "USB メモリを探しています…"
                  : !imageImporter.usbPresent ? "画像や効果音を入れた USB メモリを挿すと、ここに出ます"
                  : imageImporter.candidates.length === 0 ? "取り込めるファイルが見つかりません(3 階層目までを探します)"
                  : "画像 " + page.images.length + " 件・効果音 " + page.sounds.length + " 件が見つかりました"
        }
        SettingsNote {
            visible: imageImporter.omitted > 0
            text: "ファイルが多いので、先頭の " + imageImporter.candidates.length + " 件だけを出しています(ほかに " + imageImporter.omitted + " 件)。フォルダを分けて入れ直してください"
        }
        SettingsNote {
            visible: !page.canImport && !imageImporter.importing && !imageImporter.scanning
            text: "アプリの更新中は、取り込めません"
        }
        SettingsNote {
            visible: imageImporter.importing
            text: "取り込んでいます。終わるまで、アプリの更新と再起動はできません"
        }
        SettingsNote {
            visible: imageImporter.message !== "" && !imageImporter.importing
            text: imageImporter.message
            color: Theme.accent
        }
        SettingsRow {
            label: "フォルダ名で振り分けて取り込む"
            description: "USB メモリの中のフォルダ名で、取り込み先を決めます(画像: backgrounds / decorations、効果音: click / start / alert / caution)。"
                         + "対象は " + imageImporter.candidates.filter(c => c.suggested !== "").length + " 件です"
            ActionButton {
                text: "取り込む"
                selected: true
                opacity: page.canImport && imageImporter.candidates.some(c => c.suggested !== "") ? 1 : 0.4
                onClicked: {
                    const paths = imageImporter.candidates.filter(c => c.suggested !== "").map(c => c.path)
                    if (page.canImport && paths.length > 0) imageImporter.importFiles(paths, "auto")
                }
            }
        }
        SettingsRow {
            label: "USB メモリを探し直す"
            ActionButton {
                text: "探し直す"
                opacity: page.canImport ? 1 : 0.4
                onClicked: if (page.canImport) imageImporter.rescan()
            }
        }
    }

    // ---- 画像(背景・飾り) ----
    SettingsSection {
        visible: page.images.length > 0
        title: "画像"
        icon: "image"
        FileGroup {
            list: page.images
            noun: "画像"
            targets: [{ kind: "background", text: "背景へ" }, { kind: "decoration", text: "飾りへ" }]
        }
    }

    // ---- 効果音(操作音・起動音・警告音・注意音) ----
    SettingsSection {
        visible: page.sounds.length > 0
        title: "効果音"
        icon: "music_note"
        FileGroup {
            list: page.sounds
            noun: "効果音"
            targets: [{ kind: "click", text: "操作音へ" }, { kind: "start", text: "起動音へ" },
                      { kind: "alert", text: "警告音へ" }, { kind: "caution", text: "注意音へ" }]
        }
        SettingsNote {
            text: "WAV はどの効果音にも使えます。MP3 は起動音だけです(操作音・警告音・注意音はすぐ鳴らすため WAV だけ)。"
                  + "操作音・警告音・注意音は 8 MB まで、起動音は 32 MB までです。取り込んだら、設定「音 > 効果音」の一覧から選べます"
        }
    }

    SettingsSection {
        title: "取り込みについて"
        icon: "info"
        SettingsNote {
            text: "取り込みはコピーなので、USB メモリの元のファイルは消えず、本体へコピーされます。"
                  + "画像は PNG / JPEG / WebP / GIF(1 枚 32 MB・縦横 8192 px まで)、効果音は WAV / MP3 が対象です。"
                  + "同じ名前で中身が違うファイルは、名前に _2 などを付けて残します。同じ中身のファイルは飛ばします。"
                  + "本体の空きが少ないときは、アプリの更新ができなくならないよう、取り込みません"
        }
    }
}
