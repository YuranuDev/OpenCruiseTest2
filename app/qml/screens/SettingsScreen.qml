// 設定画面。3 つの見せ方を持つ。
//   最初の画面(front)   … よく使うものをその場で変える: 音量・案内の声・明るさのスライダー、タイル 12 個(uiSettings.settingsTiles)、
//                          下に「詳しい設定」の分類
//   詳しい設定(detail)  … 左に分類(groups)、上のタブで中身(categories)を切り替え、下にそのページ
//   探す(search)        … 言葉で探して、見つけた設定をその場で変える(SettingsSearch)
//
// 分類(groups)と中身(categories):
//   画面と見た目:   画面 / 見た目 / 文字・ユーザー / USB 取り込み
//   音:             音量・出力先 / 効果音 / マイク
//   車両:           車両データ / 警告・注意 / 安全装置
//   カメラ・レース: バックカメラ / カメラ・録画 / レースモード
//   スマホ:         Android Auto / スマホ通知
//   システム:       アップデート / ネットワーク / 初期セットアップ / 電源 / 描画 / 状態 / 情報
//
// ■ ページを足す
//   1. SettingsPage を土台にした新しい .qml を作る(例: SettingsPageAudio.qml)。
//   2. 下の categories の、入れたい分類(group)の所に SettingsCategory { key: "..."; group: "..."; icon: "..."; title: "...";
//      words: "..."; page: SettingsPageAudio {} } を 1 行足す(同じ分類はまとめて並べる)。
//   3. app/CMakeLists.txt の QML_FILES に新しい .qml を足す。
//   4. 漢字の読みが SettingsReadings.js に無ければ足す(ローマ字で探せるようにするため)。
//   設定の中で別の設定の場所を案内するときは「設定 > 分類 > ページ」と書く(例: 設定 > 音 > 効果音)。
//
// ■ 設定項目を足す
//   該当ページの SettingsSection の中へ、SettingsRow(+ SettingsChoice / SettingsSwitch など)や
//   SettingsInfoRow(読み取り専用)を足す。検索には自動で入る。部品の使い方は各 .qml の先頭コメントを参照。
import QtQuick
import OpenCruise

Rectangle {
    id: root
    color: "transparent"   // 背景は Main.qml の ThemeBackground(テーマの背景色・模様・画像)
    signal back()
    readonly property string screenId: "settings"

    readonly property real unit: Theme.uiScale
    readonly property real edge: 16 * unit
    property string mode: "front"           // front / detail / search
    property int currentIndex: 0            // 表示中のページ(categories の番号)
    property string cameFrom: "front"       // 検索から戻る先

    readonly property var groups: [
        { id: "look",    title: "画面と見た目",   icon: "monitor" },
        { id: "sound",   title: "音",             icon: "volume_up" },
        { id: "vehicle", title: "車両",           icon: "directions_car" },
        { id: "camera",  title: "カメラ・レース", icon: "videocam" },
        { id: "phone",   title: "スマホ",         icon: "smartphone" },
        { id: "system",  title: "システム",       icon: "settings" }
    ]
    property list<SettingsCategory> categories: [
        SettingsCategory { key: "display";       group: "look";    icon: "monitor";       title: "画面";           words: "display screen";              page: SettingsPageDisplay {} },
        SettingsCategory { key: "theme";         group: "look";    icon: "palette";       title: "見た目";         words: "theme haikei kabegami iro";   page: SettingsPageTheme {} },
        SettingsCategory { key: "general";       group: "look";    icon: "text_fields";   title: "文字・ユーザー"; words: "font name";                   page: SettingsPageGeneral {} },
        SettingsCategory { key: "usb";           group: "look";    icon: "usb";           title: "USB 取り込み";   words: "usb memori gazou image";      page: SettingsPageUsb {} },
        SettingsCategory { key: "audio";         group: "sound";   icon: "volume_up";     title: "音量・出力先";   words: "volume speaker";              page: SettingsPageAudio {} },
        SettingsCategory { key: "sounds";        group: "sound";   icon: "music_note";    title: "効果音";         words: "sound beep";                  page: SettingsPageSounds {} },
        SettingsCategory { key: "microphone";    group: "sound";   icon: "mic";           title: "マイク";         words: "mic microphone";              page: SettingsPageMicrophone {} },
        SettingsCategory { key: "vehicle";       group: "vehicle"; icon: "speed";         title: "車両データ";     words: "ecu can obd dummy";           page: SettingsPageVehicle {} },
        SettingsCategory { key: "alerts";        group: "vehicle"; icon: "warning";       title: "警告・注意";     words: "alert warning rule";          page: SettingsPageAlerts {} },
        SettingsCategory { key: "safety";        group: "vehicle"; icon: "security";      title: "安全装置";       words: "lock soukou safety kaijo";    page: SettingsPageSafety {} },
        SettingsCategory { key: "reverse";       group: "camera";  icon: "camera_rear";   title: "バックカメラ";   words: "back camera reverse";         page: SettingsPageCamera {} },
        SettingsCategory { key: "recording";     group: "camera";  icon: "movie";         title: "カメラ・録画";   words: "rec record video dorareko";   page: SettingsPageRecording {} },
        SettingsCategory { key: "race";          group: "camera";  icon: "timer";         title: "レースモード";   words: "race lap shift";              page: SettingsPageRace {} },
        SettingsCategory { key: "androidAuto";   group: "phone";   icon: "smartphone";    title: "Android Auto";   words: "aa navi sumaho";              page: SettingsPageAndroidAuto {} },
        SettingsCategory { key: "notifications"; group: "phone";   icon: "notifications"; title: "スマホ通知";     words: "notification";                page: SettingsPageNotifications {} },
        SettingsCategory { key: "update";        group: "system";  icon: "system_update"; title: "アップデート";   words: "update koushin version";      page: SettingsPageUpdate {} },
        SettingsCategory { key: "network";       group: "system";  icon: "wifi";          title: "ネットワーク";   words: "wifi wi-fi network lan";      page: SettingsPageNetwork {} },
        SettingsCategory { key: "setup";         group: "system";  icon: "checklist";     title: "初期セットアップ";       words: "setup setoappu hardware";     page: SettingsPageSetup {} },
        SettingsCategory { key: "power";         group: "system";  icon: "power_settings_new"; title: "電源";      words: "power acc";                   page: SettingsPagePower {} },
        SettingsCategory { key: "rendering";     group: "system";  icon: "memory";        title: "描画";           words: "render vsync fps gpu";        page: SettingsPageRendering {} },
        SettingsCategory { key: "system";        group: "system";  icon: "monitor_heart"; title: "状態";           words: "cpu gpu memory status";       page: SettingsPageSystem {} },
        SettingsCategory { key: "about";         group: "system";  icon: "info";          title: "情報";           words: "version log license about";   page: SettingsPageAbout {} }
    ]
    readonly property var current: categories.length > 0 ? categories[currentIndex] : null
    function groupOf(id) { for (const g of groups) if (g.id === id) return g; return groups[0] }
    readonly property bool updateWaiting: QuickActions.stateOf("update").dot === true

    property var lastInGroup: ({})          // 分類ごとに、最後に見ていたページ
    onCurrentIndexChanged: if (current) lastInGroup[current.group] = currentIndex
    function openGroup(id) {
        let index = lastInGroup[id]
        if (index === undefined) for (let i = 0; i < categories.length; ++i) if (categories[i].group === id) { index = i; break }
        if (index === undefined) return
        currentIndex = index
        mode = "detail"
    }
    // ほかの画面から、ページを直接開く
    function openPage(key) {
        for (let i = 0; i < categories.length; ++i) if (categories[i].key === key) { currentIndex = i; mode = "detail"; return }
        mode = "front"
    }
    function openSearch() {
        if (!DrivingLock.allow("設定を探す")) return
        if (mode !== "search") cameFrom = mode
        mode = "search"
    }
    function goBack() {
        if (mode === "search") { search.leave(); mode = cameFrom }
        else if (mode === "detail") mode = "front"
        else back()
    }

    // ---------------------------------------------------------------- 上: 戻る・見出し・探す
    Item {
        id: header
        anchors { top: parent.top; left: parent.left; right: parent.right; margins: root.edge; topMargin: 10 * root.unit }
        height: 66 * root.unit
        RaceButton {
            id: backButton
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            height: 62 * root.unit
            icon: "arrow_back"; text: "戻る"
            onClicked: root.goBack()
        }
        Text {
            visible: root.mode !== "search"
            anchors { left: backButton.right; leftMargin: 20 * root.unit; verticalCenter: parent.verticalCenter }
            font.family: Theme.fontFamily; font.pixelSize: 31 * root.unit; font.bold: true
            color: Theme.textPrimary
            text: root.mode === "detail" ? "詳しい設定" : "設定"
        }
        Row {
            visible: root.mode !== "search"
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            spacing: 10 * root.unit
            RaceButton { visible: root.mode === "front"; height: 62 * root.unit; icon: "swap_horiz"; text: "並べ替え"; onClicked: QuickActions.requested("pick:settings") }
            RaceButton { height: 62 * root.unit; icon: "search"; text: "設定を探す"; dimmed: DrivingLock.locked; onClicked: root.openSearch() }
        }
        // 検索の入力欄(検索中だけ)
        WSTextField {
            id: searchField
            visible: root.mode === "search"
            anchors { left: backButton.right; leftMargin: 14 * root.unit; right: parent.right; verticalCenter: parent.verticalCenter }
            height: 62 * root.unit
            maxLength: 40
            placeholder: "例: akarusa、明るさ、wifi"
            leftPadding: 58 * root.unit
            inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
            onVisibleChanged: { if (visible) { text = ""; forceActiveFocus() } else focus = false }   // 離れたら、画面キーボードもしまう
            MaterialIcon { anchors { left: parent.left; leftMargin: 18 * root.unit; verticalCenter: parent.verticalCenter } name: "search"; size: 30 * root.unit; color: Theme.accent }
            MaterialIcon {
                visible: searchField.text !== ""
                anchors { right: parent.right; rightMargin: 16 * root.unit; verticalCenter: parent.verticalCenter }
                name: "close"; size: 30 * root.unit; color: Theme.textSecondary
                MouseArea { anchors { fill: parent; margins: -14 * root.unit } onClicked: { searchField.text = ""; searchField.forceActiveFocus() } }
            }
        }
    }

    // ---------------------------------------------------------------- 最初の画面
    Item {
        id: front
        anchors { top: header.bottom; topMargin: 10 * root.unit; left: parent.left; right: parent.right; bottom: parent.bottom; margins: root.edge }
        visible: root.mode === "front"
        Component.onCompleted: wifi.refresh(false)
        Panel {
            id: levels
            anchors { left: parent.left; top: parent.top; bottom: more.top; bottomMargin: 12 * root.unit }
            width: parent.width * 0.32
            radius: Theme.radius + 6
            Row {
                id: levelRow
                anchors { fill: parent; margins: 14 * root.unit }
                LevelSlider {
                    width: levelRow.width / 3; height: levelRow.height
                    label: "音量"; icon: audioSettings.masterVolume === 0 ? "volume_off" : "volume_up"
                    value: audioSettings.masterVolume
                    onMoved: (v) => audioSettings.masterVolume = v
                    onReleased: systemSound.play("click")
                }
                LevelSlider {
                    width: levelRow.width / 3; height: levelRow.height
                    label: "案内の声"; icon: "navigation"
                    value: audioSettings.mapVolume
                    onMoved: (v) => audioSettings.mapVolume = v
                }
                LevelSlider {
                    width: levelRow.width / 3; height: levelRow.height
                    label: "明るさ"; icon: "brightness_medium"
                    from: brightnessController.minimum
                    value: brightnessController.brightness
                    onMoved: (v) => brightnessController.brightness = v
                }
            }
        }
        Item {
            id: tiles
            anchors { left: levels.right; leftMargin: 12 * root.unit; right: parent.right; top: levels.top; bottom: levels.bottom }
            readonly property var ids: QuickActions.visibleOf(uiSettings.settingsTiles)
            readonly property real gap: 12 * root.unit
            Repeater {
                model: tiles.ids.length
                QuickTile {
                    required property int index
                    actionId: tiles.ids[index] || ""
                    width: (tiles.width - 3 * tiles.gap) / 4
                    height: (tiles.height - 2 * tiles.gap) / 3
                    x: (index % 4) * (width + tiles.gap)
                    y: Math.floor(index / 4) * (height + tiles.gap)
                }
            }
        }
        Panel {
            id: more
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: 150 * root.unit
            radius: Theme.radius + 6
            Text {
                id: moreTitle
                x: 18 * root.unit; y: 10 * root.unit
                font.family: Theme.fontFamily; font.pixelSize: 18 * root.unit; font.bold: true; color: Theme.textSecondary
                text: "詳しい設定"
            }
            Row {
                id: groupRow
                anchors { left: parent.left; right: parent.right; top: moreTitle.bottom; bottom: parent.bottom; margins: 14 * root.unit; topMargin: 8 * root.unit }
                spacing: 11 * root.unit
                Repeater {
                    model: root.groups
                    LauncherTile {
                        id: groupTile
                        required property var modelData
                        width: (groupRow.width - 5 * groupRow.spacing) / 6; height: groupRow.height; unit: root.unit * 0.86
                        icon: modelData.icon; title: modelData.title
                        onClicked: root.openGroup(modelData.id)
                        Rectangle {
                            visible: groupTile.modelData.id === "system" && root.updateWaiting
                            anchors { right: parent.right; top: parent.top; margins: 12 * root.unit }
                            width: 13 * root.unit; height: width; radius: width / 2; color: Theme.warn
                        }
                    }
                }
            }
        }
    }

    // ---------------------------------------------------------------- 詳しい設定
    Item {
        id: detail
        anchors { top: header.bottom; topMargin: 10 * root.unit; left: parent.left; right: parent.right; bottom: parent.bottom; margins: root.edge }
        visible: root.mode === "detail"

        // 左: 分類
        Panel {
            id: side
            anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
            width: 250 * root.unit
            radius: Theme.radius + 6
            Column {
                id: sideColumn
                anchors { fill: parent; margins: 10 * root.unit }
                spacing: 6 * root.unit
                Repeater {
                    model: root.groups
                    Rectangle {
                        id: groupButton
                        required property var modelData
                        readonly property bool on: root.current !== null && root.current.group === modelData.id
                        width: sideColumn.width
                        height: Math.min(92 * root.unit, (sideColumn.height - 5 * sideColumn.spacing) / 6)
                        radius: Theme.radius + 2
                        color: Theme.mix(Theme.panel, Theme.accent, groupMouse.pressed ? 0.3 : on ? 0.16 : 0)
                        border.width: on ? 2 : 0
                        border.color: Theme.accent
                        MaterialIcon {
                            id: groupIcon
                            anchors { left: parent.left; leftMargin: 16 * root.unit; verticalCenter: parent.verticalCenter }
                            name: groupButton.modelData.icon; size: 32 * root.unit
                            color: groupButton.on ? Theme.accent : Theme.textSecondary
                        }
                        Text {
                            anchors { left: groupIcon.right; leftMargin: 14 * root.unit; right: parent.right; rightMargin: 8 * root.unit; verticalCenter: parent.verticalCenter }
                            fontSizeMode: Text.HorizontalFit; minimumPixelSize: 10
                            font.family: Theme.fontFamily; font.pixelSize: 22 * root.unit; font.bold: true
                            color: Theme.textPrimary
                            text: groupButton.modelData.title
                        }
                        Rectangle {
                            visible: groupButton.modelData.id === "system" && root.updateWaiting
                            anchors { right: parent.right; rightMargin: 14 * root.unit; verticalCenter: parent.verticalCenter }
                            width: 13 * root.unit; height: width; radius: width / 2; color: Theme.warn
                        }
                        MouseArea { id: groupMouse; anchors.fill: parent; onClicked: root.openGroup(groupButton.modelData.id) }
                    }
                }
            }
        }

        // 上: 分類の中のタブ(入りきらないときは横に動かせる)
        Flickable {
            id: tabs
            anchors { left: side.right; leftMargin: 14 * root.unit; right: parent.right; top: parent.top }
            height: 60 * root.unit
            clip: true
            contentWidth: tabRow.width
            flickableDirection: Flickable.HorizontalFlick
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentWidth > width
            // 選んだタブが見える位置まで送る
            function reveal(item) { contentX = Math.max(0, Math.min(Math.max(0, contentWidth - width), item.x + item.width / 2 - width / 2)) }
            Row {
                id: tabRow
                height: parent.height
                spacing: 8 * root.unit
                Repeater {
                    model: root.categories.length
                    Rectangle {
                        id: tab
                        required property int index
                        readonly property var cat: root.categories[index]
                        readonly property bool on: index === root.currentIndex
                        visible: root.current !== null && cat.group === root.current.group
                        width: tabText.implicitWidth + 36 * root.unit
                        height: tabRow.height
                        radius: height / 2
                        color: Theme.mix(Theme.panel, Theme.accent, tabMouse.pressed ? 0.3 : on ? 0.18 : 0)
                        border.width: on ? 2 : 1
                        border.color: on ? Theme.accent : Theme.panelBorder
                        onOnChanged: if (on) Qt.callLater(tabs.reveal, tab)
                        Text {
                            id: tabText
                            anchors.centerIn: parent
                            font.family: Theme.fontFamily; font.pixelSize: 19 * root.unit; font.bold: true
                            color: tab.on ? Theme.textPrimary : Theme.textSecondary
                            text: tab.cat.title
                        }
                        Rectangle {
                            visible: tab.cat.key === "update" && root.updateWaiting
                            anchors { right: parent.right; top: parent.top; margins: 8 * root.unit }
                            width: 12 * root.unit; height: width; radius: width / 2; color: Theme.warn
                        }
                        MouseArea { id: tabMouse; anchors.fill: parent; onClicked: root.currentIndex = tab.index }
                    }
                }
            }
        }

        Loader {
            id: pageLoader
            anchors { top: tabs.bottom; topMargin: 12 * root.unit; left: tabs.left; right: parent.right; bottom: parent.bottom }
            // 見えている間だけ作る(ページには、開いている間だけ動くものがある: Wi-Fi の一覧など)
            active: root.mode === "detail"
            sourceComponent: root.current ? root.current.page : null
            // 切り替えたとき、中身がぱっと変わらないよう軽くフェードインする
            onLoaded: fadeIn.restart()
            NumberAnimation { id: fadeIn; target: pageLoader; property: "opacity"; from: 0; to: 1; duration: 160; easing.type: Easing.OutCubic }
        }
    }

    // ---------------------------------------------------------------- 探す
    SettingsSearch {
        id: search
        anchors { top: header.bottom; topMargin: 10 * root.unit; left: parent.left; right: parent.right; bottom: parent.bottom; margins: root.edge }
        active: root.mode === "search"
        query: searchField.text
        categories: root.categories
        groupTitle: (id) => root.groupOf(id).title
        onPageRequested: (key) => { leave(); root.openPage(key) }
        onSuggested: (text) => searchField.text = text
        onScrolled: searchField.focus = false
    }
}
