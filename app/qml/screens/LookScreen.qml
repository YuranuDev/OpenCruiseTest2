// 見た目を変える画面: 左に今のホーム画面の見本、右に選んだ部品の設定。変えた結果が見本にすぐ映る。
//   見本の中を押すと、その部品(ウィジェット・バー・背景)の設定が右に出る。下の並びからも選べる。見本を左右に払うとページが変わる。
//   昼 / 夜を選んで、時間帯に関係なく両方を変えられる(この画面を閉じると、実際の昼夜に戻る)。「元に戻す」で 1 つずつ戻せる。
// 見本は、本物のホーム画面(後ろで動いている)・バー・背景を、そのまま縮めて映したもの(ShaderEffectSource)。
// ホーム画面が隠れると絵が更新されないので、StackView には積まず、Main.qml がホームの上に重ねて出す。
// 走行中は使えない(DrivingLock)。
import QtQuick
import OpenCruise

Rectangle {
    id: root
    signal back()
    signal decorRequested()                  // 飾りの画像の編集(ホームの編集モード)へ
    readonly property string screenId: "look"
    property Item launcher: null             // ホーム画面(LauncherScreen)
    property Item pages: null                // そのウィジェットのページ(WidgetPages)
    property Item bar: null                  // バー(NavBar)
    property Item backdrop: null             // 背景(ThemeBackground)
    property Item frame: null                // 画面全体(見本の縦横比と、部品の位置の基準)

    readonly property real u: Theme.uiScale
    readonly property real edge: 16 * u
    property bool night: false               // 変える対象(昼用 / 夜用)。画面の表示もこれに合わせる
    readonly property bool themePreviewActive: true
    readonly property bool themePreviewNight: night
    property string part: "theme"            // background / theme / widget / font / bar
    property string wid: ""                  // 選んでいるウィジェット
    readonly property Item area: pages ? pages.currentArea : null
    readonly property string wtype: area && area.revision >= 0 && wid !== "" ? area.typeOf(wid) : ""
    readonly property var def: wtype !== "" ? WidgetRegistry.find(wtype) : null
    readonly property bool hasWidgetSettings: part === "widget" && def !== null && def.settings !== undefined && def.settings !== null
    readonly property var profile: night ? themeSettings.nightProfile : themeSettings.dayProfile
    // 背景の選択肢(模様と、取り込んだ画像)
    readonly property var backgrounds: [
        { label: "テーマに合わせる", value: "auto", file: "" }, { label: "無地", value: "none", file: "" }, { label: "カーボン", value: "carbon", file: "" },
        { label: "ヘアライン", value: "brushed", file: "" }, { label: "パンチング", value: "dots", file: "" }, { label: "ストライプ", value: "stripes", file: "" }
    ].concat(themeSettings.backgroundImages.length > 0 ? themeSettings.backgroundImages.map(f => ({ label: f, value: "image", file: f }))
                                                       : [{ label: "画像を使う", value: "image", file: "" }])
    color: Theme.background
    MouseArea { anchors.fill: parent }

    Component.onCompleted: {
        night = androidAuto.nightActive
        themeSettings.refreshBackgroundImages()
        history.begin()
    }
    function setProfile(values, tag) {
        const next = Object.assign({}, profile, values)
        if (night) themeSettings.nightProfile = next
        else themeSettings.dayProfile = next
        history.note(tag || "")
    }
    // ウィジェットの設定(「同じ種類も一緒に」なら、全ページの同じ種類にも入れる)
    property bool together: false
    function setWidget(key, value, keep) {
        if (!area || wid === "") return
        const write = (a, w) => { if (keep) a.setConfigValue(w, key, value); else a.previewConfigValue(w, key, value) }
        write(area, wid)
        if (together) {
            for (let i = 0; i < pages.count; ++i) {
                const a = pages.areaAt(i)
                if (!a) continue
                for (const e of a.widgetEntries()) {
                    if ((a === area && e.wid === wid) || !WidgetRegistry.canEditTogether(wtype, e.wtype)) continue
                    if (WidgetRegistry.copiesTogether(e.wtype, key)) write(a, e.wid)
                }
            }
        }
        if (keep) history.note("w." + wid + "." + key)
    }
    EditHistory {
        id: history
        capture: () => ({ day: themeSettings.dayProfile, night: themeSettings.nightProfile, font: appSettings.fontFamily, number: appSettings.numberFontFamily,
                          italic: appSettings.numberItalic, edge: displaySettings.barEdge, actions: Array.from(uiSettings.barActions),
                          pages: root.pages ? root.pages.snapshot() : null })
        restore: (s) => {
            themeSettings.dayProfile = s.day; themeSettings.nightProfile = s.night
            appSettings.fontFamily = s.font; appSettings.numberFontFamily = s.number; appSettings.numberItalic = s.italic
            displaySettings.barEdge = s.edge; uiSettings.barActions = s.actions
            if (root.pages && s.pages) root.pages.restoreSnapshot(s.pages)
        }
    }
    Connections { target: uiSettings; function onBarActionsChanged() { history.note("bar") } }

    // 見本に映す部品の場所は mapToItem で求めるが、親の移動では束縛が動かない。バーを動かしたとき・大きさが変わったときに、
    // 並べ直しが済んでから数を増やして、読み直させる
    property int layoutTick: 0
    function touchLayout() { layoutTick++ }
    function at(item) { return layoutTick >= 0 && item && frame ? item.mapToItem(frame, 0, 0) : Qt.point(0, 0) }
    Connections {
        target: root.bar
        function onXChanged() { Qt.callLater(root.touchLayout) }
        function onYChanged() { Qt.callLater(root.touchLayout) }
        function onWidthChanged() { Qt.callLater(root.touchLayout) }
        function onHeightChanged() { Qt.callLater(root.touchLayout) }
    }
    onWidthChanged: Qt.callLater(touchLayout)
    onHeightChanged: Qt.callLater(touchLayout)

    // 見本で押した所の部品を選ぶ(p は画面全体の中の位置)
    function pick(p) {
        const b = bar.mapFromItem(frame, p.x, p.y)
        if (b.x >= 0 && b.y >= 0 && b.x < bar.width && b.y < bar.height) { part = "bar"; return }
        if (area) {
            const a = area.mapFromItem(frame, p.x, p.y)
            const c = a.x / area.cellW, r = a.y / area.cellH
            for (const e of area.widgetEntries()) {
                const s = area.sizeOf(e.wid)
                if (c >= e.col && c < e.col + s.w && r >= e.row && r < e.row + s.h) { wid = e.wid; part = "widget"; return }
            }
        }
        part = "background"
    }
    // 今のページの、最初のメーター(「メーター」を押したとき、まだ何も選んでいなければ使う)
    function pickFirstWidget() {
        if (!area) return
        const list = area.widgetEntries()
        if (list.some(e => e.wid === wid)) return
        const gauges = list.filter(e => { const d = WidgetRegistry.find(e.wtype); return d && d.settings === WidgetRegistry.gaugeSettings })
        wid = gauges.length > 0 ? gauges[0].wid : list.length > 0 ? list[0].wid : ""
    }
    onAreaChanged: if (part === "widget") { wid = ""; pickFirstWidget() }

    // ---------------------------------------------------------------- 上: 戻る・昼夜・元に戻す
    Item {
        id: header
        anchors { top: parent.top; left: parent.left; right: parent.right; margins: root.edge; topMargin: 10 * root.u }
        height: 66 * root.u
        RaceButton { id: backButton; anchors { left: parent.left; verticalCenter: parent.verticalCenter } height: 62 * root.u; icon: "arrow_back"; text: "戻る"; onClicked: root.back() }
        Text {
            anchors { left: backButton.right; leftMargin: 20 * root.u; verticalCenter: parent.verticalCenter }
            font.family: Theme.fontFamily; font.pixelSize: 31 * root.u; font.bold: true; color: Theme.textPrimary
            text: "見た目"
        }
        Row {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            spacing: 10 * root.u
            RaceButton { height: 62 * root.u; icon: "brightness_5"; text: "昼用"; selected: !root.night; onClicked: root.night = false }
            RaceButton { height: 62 * root.u; icon: "brightness_2"; text: "夜用"; selected: root.night; onClicked: root.night = true }
            RaceButton { height: 62 * root.u; icon: "undo"; text: "元に戻す"; dimmed: !history.canUndo; onClicked: history.undo() }
        }
    }

    // ---------------------------------------------------------------- 左: 見本
    Item {
        id: stage
        anchors { left: parent.left; top: header.bottom; bottom: parts.top; margins: root.edge; topMargin: 10 * root.u; bottomMargin: 10 * root.u }
        width: (parent.width - 3 * root.edge) * 0.6
        Rectangle {
            id: sample
            readonly property real k: root.frame ? Math.min(stage.width / root.frame.width, stage.height / root.frame.height) : 1
            anchors.centerIn: parent
            width: root.frame ? root.frame.width * k : 0
            height: root.frame ? root.frame.height * k : 0
            color: "transparent"
            clip: true
            component Mirror: ShaderEffectSource {
                id: mirror
                property Item from: null
                sourceItem: from
                live: true
                smooth: true
                mipmap: true
                readonly property point place: root.at(from)   // 画面全体の中の位置をそのまま縮める
                x: place.x * sample.k; y: place.y * sample.k
                width: from ? from.width * sample.k : 0
                height: from ? from.height * sample.k : 0
            }
            Mirror { from: root.backdrop }
            Mirror { id: homeMirror; from: root.launcher }
            Mirror { from: root.bar }
            // 選んでいる部品の枠
            Rectangle {
                id: mark
                readonly property rect box: {
                    if (!root.frame) return Qt.rect(0, 0, 0, 0)
                    if (root.part === "bar") { const p = root.at(root.bar); return Qt.rect(p.x, p.y, root.bar.width, root.bar.height) }
                    if (root.part === "widget" && root.area && root.wid !== "" && root.area.revision >= 0) {
                        const e = root.area.widgetEntries().find(w => w.wid === root.wid)
                        if (e) {
                            const s = root.area.sizeOf(root.wid), p = root.at(root.area)
                            return Qt.rect(p.x + e.col * root.area.cellW, p.y + e.row * root.area.cellH, s.w * root.area.cellW, s.h * root.area.cellH)
                        }
                    }
                    return Qt.rect(0, 0, root.part === "background" ? root.frame.width : 0, root.frame.height)
                }
                visible: box.width > 0
                x: box.x * sample.k; y: box.y * sample.k; width: box.width * sample.k; height: box.height * sample.k
                color: "transparent"
                radius: 12 * root.u
                border.width: 4 * root.u
                border.color: Theme.warn
            }
            MouseArea {
                anchors.fill: parent
                property point from
                onPressed: (m) => from = Qt.point(m.x, m.y)
                onReleased: (m) => {
                    const dx = m.x - from.x
                    if (Math.abs(dx) > 60 * root.u && Math.abs(dx) > Math.abs(m.y - from.y) * 1.5) { root.pages.setCurrent(root.pages.current + (dx < 0 ? 1 : -1)); return }
                    root.pick(Qt.point(m.x / sample.k, m.y / sample.k))
                }
            }
        }
        Rectangle { anchors.fill: sample; color: "transparent"; border.width: 2; border.color: Theme.panelBorder }
    }
    // 変える部品
    Row {
        id: parts
        anchors { left: stage.left; right: stage.right; bottom: parent.bottom; bottomMargin: root.edge }
        height: 88 * root.u
        spacing: 9 * root.u
        readonly property var list: [
            { id: "theme", icon: "palette", title: "テーマ・色" }, { id: "background", icon: "wallpaper", title: "背景" },
            { id: "widget", icon: "speed", title: "ウィジェット" }, { id: "font", icon: "text_fields", title: "文字" }, { id: "bar", icon: "view_sidebar", title: "バー" }
        ]
        Repeater {
            model: parts.list
            LauncherTile {
                required property var modelData
                width: (parts.width - 4 * parts.spacing) / 5; height: parts.height; unit: root.u * 0.84
                icon: modelData.icon; title: modelData.title
                selected: root.part === modelData.id
                onClicked: { if (modelData.id === "widget") root.pickFirstWidget(); root.part = modelData.id }
            }
        }
    }

    // ---------------------------------------------------------------- 右: 選んだ部品の設定
    Panel {
        id: side
        anchors { left: stage.right; leftMargin: root.edge; right: parent.right; rightMargin: root.edge; top: stage.top; bottom: parts.bottom }
        radius: Theme.radius + 6
        // 設定の部品は設定画面用で大きいので、幅に合わせて縮める
        readonly property real k: Math.min(1, (width - 32 * root.u) / (560 * root.u))

        Text {
            id: sideTitle
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18 * root.u; topMargin: 14 * root.u }
            elide: Text.ElideRight
            font.family: Theme.fontFamily; font.pixelSize: 24 * root.u; font.bold: true; color: Theme.textPrimary
            text: root.part === "widget" ? (root.def ? root.def.name : "ウィジェット") : parts.list.find(p => p.id === root.part).title + (root.part === "theme" || root.part === "background" ? (root.night ? "(夜用)" : "(昼用)") : "")
        }
        // ウィジェットの設定の分け方(GaugeSettings などの WidgetSettingsGroup)
        Flickable {
            id: groupTabs
            anchors { left: parent.left; right: parent.right; top: sideTitle.bottom; margins: 14 * root.u; topMargin: 8 * root.u }
            height: visible ? 50 * root.u : 0
            visible: root.part === "widget" && groupRow.keys.length > 1
            clip: true
            contentWidth: groupRow.width
            flickableDirection: Flickable.HorizontalFlick
            boundsBehavior: Flickable.StopAtBounds
            Row {
                id: groupRow
                height: parent.height
                spacing: 7 * root.u
                readonly property var keys: root.hasWidgetSettings && body.item && body.item.tabs !== undefined ? body.item.tabs : []
                property string current: ""
                Repeater {
                    model: groupRow.keys.length
                    Rectangle {
                        id: groupTab
                        required property int index
                        readonly property var info: groupRow.keys[index] || ({ key: "", title: "" })
                        readonly property bool on: info.key === groupRow.current || (index === 0 && !groupRow.keys.some(t => t.key === groupRow.current))
                        width: groupText.implicitWidth + 30 * root.u; height: groupRow.height; radius: height / 2
                        color: Theme.mix(Theme.panel, Theme.accent, on ? 0.18 : 0)
                        border.width: on ? 2 : 1; border.color: on ? Theme.accent : Theme.panelBorder
                        Text { id: groupText; anchors.centerIn: parent; font.family: Theme.fontFamily; font.pixelSize: 18 * root.u; font.bold: true; color: Theme.textPrimary; text: groupTab.info.title }
                        MouseArea { anchors.fill: parent; onClicked: { groupRow.current = groupTab.info.key; scroll.contentY = 0 } }
                    }
                }
            }
        }
        Flickable {
            id: scroll
            anchors { left: parent.left; right: parent.right; top: groupTabs.bottom; bottom: togetherRow.top; margins: 16 * root.u; topMargin: 6 * root.u; bottomMargin: 6 * root.u }
            clip: true
            contentHeight: body.height * side.k
            boundsBehavior: Flickable.StopAtBounds
            Loader {
                id: body
                width: scroll.width / side.k
                scale: side.k
                transformOrigin: Item.TopLeft
                sourceComponent: root.part === "widget" ? (root.hasWidgetSettings ? root.def.settings : noSettings)
                               : root.part === "theme" ? themePart : root.part === "background" ? backgroundPart : root.part === "font" ? fontPart : barPart
                onLoaded: scroll.contentY = 0
            }
        }
        Binding { target: body.item; property: "config"; when: root.hasWidgetSettings && body.item !== null && body.item.groups !== undefined; value: root.area && root.area.revision >= 0 && root.wid !== "" ? root.area.configOf(root.wid) : ({}) }
        Binding { target: body.item; property: "currentKey"; when: root.hasWidgetSettings && body.item !== null && body.item.groups !== undefined; value: groupRow.keys.some(t => t.key === groupRow.current) ? groupRow.current : groupRow.keys.length > 0 ? groupRow.keys[0].key : "" }
        Connections {
            target: root.hasWidgetSettings ? body.item : null
            ignoreUnknownSignals: true
            function onEdit(key, value) { root.setWidget(key, value, true) }
            function onPreview(key, value) { root.setWidget(key, value, false) }
        }
        Item {
            id: togetherRow
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 18 * root.u; rightMargin: 14 * root.u; bottomMargin: 8 * root.u }
            visible: root.part === "widget" && root.def !== null
            height: visible ? 56 * root.u : 0
            Text {
                anchors { left: parent.left; right: togetherSwitch.left; rightMargin: 8 * root.u; verticalCenter: parent.verticalCenter }
                wrapMode: Text.WordWrap
                font.family: Theme.fontFamily; font.pixelSize: 17 * root.u; font.bold: true; color: Theme.textPrimary
                text: "同じ種類のウィジェットも一緒に変える"
            }
            Item {
                id: togetherSwitch
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                width: inner.width * 0.72; height: inner.height * 0.72
                SettingsSwitch { id: inner; scale: 0.72; transformOrigin: Item.TopLeft; checked: root.together; onToggled: (v) => root.together = v }
            }
        }
    }

    Component {
        id: noSettings
        SettingsNote { text: root.def ? "このウィジェットには、見た目の設定がありません" : "見本の中のウィジェットを押してください" }
    }
    Component {
        id: themePart
        Column {
            width: body.width
            SettingsRow {
                label: "テーマ"
                stacked: true
                SettingsChoice { model: ["シンプル", "クラシック"]; currentIndex: root.profile.style === "classic" ? 1 : 0; onPicked: (i) => root.setProfile({ style: i === 1 ? "classic" : "simple" }) }
            }
            SettingsRow {
                label: "アクセント色"
                stacked: true
                Flow {
                    width: body.width
                    spacing: 12 * root.u
                    Repeater {
                        model: Theme.accentPresetsFor(root.profile.style)
                        Rectangle {
                            id: swatch
                            required property int index
                            required property var modelData
                            readonly property bool on: root.profile.accentCustom === "" && root.profile.accentIndex === index
                            width: 62 * root.u; height: width; radius: width / 2
                            color: modelData
                            border.width: on ? 5 : 1
                            border.color: on ? Theme.textPrimary : Theme.panelBorder
                            MaterialIcon { anchors.centerIn: parent; visible: swatch.on; name: "check"; size: parent.width * 0.55; color: "#111111" }
                            MouseArea { anchors.fill: parent; onClicked: root.setProfile({ accentCustom: "", accentIndex: swatch.index }) }
                        }
                    }
                }
            }
            SettingsRow {
                label: "自由に選ぶ"
                stacked: true
                SettingsColorPicker {
                    width: body.width
                    color: root.profile.accentCustom !== "" ? root.profile.accentCustom : String(Theme.accentBase)
                    onPicked: (c) => root.setProfile({ accentCustom: c }, "accent")
                }
            }
        }
    }
    Component {
        id: backgroundPart
        Column {
            width: body.width
            readonly property bool plain: root.profile.background === "none" || (root.profile.background === "auto" && root.profile.style !== "classic")
            SettingsRow {
                label: "背景の種類"
                stacked: true
                Flow {
                    width: body.width
                    spacing: 12 * root.u
                    Repeater {
                        model: root.backgrounds
                        Rectangle {
                            id: kind
                            required property var modelData
                            readonly property bool image: modelData.value === "image"
                            readonly property bool on: root.profile.background === modelData.value && (!image || modelData.file === "" || root.profile.backgroundImage === modelData.file)
                            width: (body.width - 24 * root.u) / 3; height: width * 0.74
                            radius: Theme.radius
                            color: Theme.mix(Theme.panel, Theme.accent, kindMouse.pressed ? 0.3 : 0)
                            border.width: on ? 4 : 1
                            border.color: on ? Theme.accent : Theme.panelBorder
                            Item {
                                anchors { fill: parent; margins: 7 * root.u; bottomMargin: 32 * root.u }
                                clip: true
                                ThemeBackground { anchors.fill: parent; visible: !kind.image; kindOverride: kind.image ? "none" : kind.modelData.value; opacityOverride: 100 }
                                Image { anchors.fill: parent; visible: kind.image && kind.modelData.file !== ""; source: visible ? themeSettings.backgroundUrl(kind.modelData.file) : ""; asynchronous: true; sourceSize.width: 320; fillMode: Image.PreserveAspectCrop }
                                MaterialIcon { anchors.centerIn: parent; visible: kind.image && kind.modelData.file === ""; name: "image"; size: 40 * root.u; color: Theme.textSecondary }
                            }
                            Text {
                                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 6 * root.u }
                                horizontalAlignment: Text.AlignHCenter; elide: Text.ElideMiddle
                                font.family: Theme.fontFamily; font.pixelSize: 17 * root.u; color: Theme.textPrimary
                                text: kind.modelData.label
                            }
                            MouseArea {
                                id: kindMouse
                                anchors.fill: parent
                                onClicked: {
                                    if (kind.image && kind.modelData.file === "") { notifications.show("背景の画像がありません", "設定 > 画面と見た目 > USB 取り込み で追加できます", 2, "image"); return }
                                    root.setProfile(kind.image ? { background: "image", backgroundImage: kind.modelData.file } : { background: kind.modelData.value })
                                }
                            }
                        }
                    }
                }
            }
            SettingsRow {
                visible: root.profile.background === "image"
                label: "画像の置き方"
                stacked: true
                SettingsChoice { model: ["並べる", "埋める", "引き伸ばす"]; currentIndex: root.profile.backgroundFit; onPicked: (i) => root.setProfile({ backgroundFit: i }) }
            }
            SettingsRow {
                visible: !parent.plain
                label: "濃さ"
                stacked: true
                SettingsSlider { width: body.width; iconName: "opacity"; iconMinName: "opacity"; value: root.profile.backgroundOpacity; onMoved: (v) => root.setProfile({ backgroundOpacity: v }, "opacity") }
            }
            SettingsRow {
                label: "飾りの画像"
                keepDescription: true
                description: "ホームの編集モードで、好きな所に置けます"
                ActionButton { text: "開く"; onClicked: root.decorRequested() }
            }
        }
    }
    Component {
        id: fontPart
        Column {
            width: body.width
            SettingsRow {
                label: "文字のフォント"
                stacked: true
                SettingsChoice { model: appSettings.fontFamilies; currentIndex: appSettings.fontFamilies.indexOf(appSettings.fontFamily); onPicked: (i) => { appSettings.fontFamily = appSettings.fontFamilies[i]; history.note("") } }
            }
            SettingsRow {
                label: "数字のフォント"
                stacked: true
                SettingsChoice {
                    model: ["文章と同じ"].concat(appSettings.fontFamilies)
                    currentIndex: appSettings.numberFontFamily === "" ? 0 : appSettings.fontFamilies.indexOf(appSettings.numberFontFamily) + 1
                    onPicked: (i) => { appSettings.numberFontFamily = i === 0 ? "" : appSettings.fontFamilies[i - 1]; history.note("") }
                }
            }
            SettingsRow {
                label: "数字を斜めにする"
                SettingsSwitch { checked: appSettings.numberItalic; onToggled: (v) => { appSettings.numberItalic = v; history.note("") } }
            }
        }
    }
    Component {
        id: barPart
        Column {
            width: body.width
            SettingsRow {
                label: "バーの位置"
                stacked: true
                SettingsChoice { model: ["左", "右", "下"]; currentIndex: displaySettings.barEdge - 1; onPicked: (i) => { displaySettings.barEdge = i + 1; history.note("") } }
            }
            SettingsRow {
                label: "並べるボタン"
                ActionButton { text: "選ぶ"; onClicked: QuickActions.requested("pick:bar") }
            }
        }
    }

    DrivingCover { anchors { left: parent.left; right: parent.right; top: header.bottom; bottom: parent.bottom } }
}
