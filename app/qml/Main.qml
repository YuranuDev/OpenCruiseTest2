// アプリのルート。メイン画面とほかの画面を StackView で切り替える。画面を移るボタンは、どの画面でも出ているバー(NavBar)にあり、
// 移り方はすべて openScreen() / handleAction() にまとめている(QuickActions の requested を受ける)。
import QtQuick
import QtQuick.Controls
import OpenCruise

ApplicationWindow {
    id: window
    width: 1280
    height: 720
    visible: true
    // アプリのテーマ(昼夜・アクセント色)を Theme へ反映する。Theme 側で補間アニメーションされる
    // (切り替えは themeSnap が受け持つ: 切り替え前の画面を画像にして重ね、テーマを一度で変えてから画像を薄くする)
    // 見た目を変える画面と、編集モードの飾りでは、選んだ側(昼 / 夜)を一時的に映し、閉じると実際の昼夜へ戻す。
    readonly property bool wantNight: androidAuto.nightActive
    readonly property Item previewItem: lookLoader.item ? lookLoader.item : stack.currentItem && stack.currentItem.themePreviewActive === true ? stack.currentItem : null
    readonly property bool displayNight: previewItem ? previewItem.themePreviewNight : wantNight
    readonly property int wantAccent: displayNight ? themeSettings.nightProfile.accentIndex : themeSettings.dayProfile.accentIndex
    readonly property string wantAccentCustom: displayNight ? themeSettings.nightProfile.accentCustom : themeSettings.dayProfile.accentCustom
    readonly property string wantStyle: displayNight ? themeSettings.nightProfile.style : themeSettings.dayProfile.style
    property bool themeReady: false
    onDisplayNightChanged: themeSnap.request()
    onWantAccentChanged: themeSnap.request()
    onWantAccentCustomChanged: themeSnap.request()
    onWantStyleChanged: themeSnap.request()
    // 画面サイズに応じた拡大率(1280x720 基準)。設定画面など、寸法を拡大率で決める部品が Theme.uiScale を参照する
    Binding { target: Theme; property: "uiScale"; value: Math.max(0.6, Math.min(rotor.width / 1280, rotor.height / 720)) }
    // 選択中のフォント。同梱フォントを読み込めず空のときは OS 既定のまま
    Binding { target: Theme; property: "fontFamily"; value: appSettings.fontFamily; when: appSettings.fontFamily !== "" }
    // 数値用のフォント(空なら文章と同じ)と、数値の斜体
    Binding { target: Theme; property: "numberFontFamily"; value: appSettings.numberFontFamily !== "" ? appSettings.numberFontFamily : Theme.fontFamily }
    Binding { target: Theme; property: "numberItalic"; value: appSettings.numberItalic }
    // 表示中テーマの設定プロファイルをそろえる。Theme の昼夜は themeSnap の切替完了後に変わるため、背景や明るさも同時に切り替わる
    Binding { target: themeSettings; property: "nightMode"; value: Theme.night }
    Binding { target: brightnessController; property: "nightMode"; value: Theme.night; when: window.themeReady }

    // 映像表示中かつ「接続後フルスクリーン」設定が有効で、メイン画面を見ているとき
    readonly property bool immersive: androidAuto.fullscreenOnStream && androidAuto.stateKey === "streaming"
                                      && showAa && stack.depth === 1
    // Android Auto 画面を表示中か。映像が出始めたら自動で切り替え、止まったら初期画面へ戻す
    property bool showAa: false
    readonly property bool streaming: androidAuto.stateKey === "streaming"
    onStreamingChanged: showAa = streaming
    visibility: (startFullscreen || immersive) ? Window.FullScreen : Window.Windowed
    title: "OpenCruise"

    // ---- 表示する画面(設定「表示 > 画面」)。選んだ画面が無ければメイン画面に出し、つながったら戻る ----
    function findScreen(name) {
        const list = Qt.application.screens
        for (let i = 0; i < list.length; ++i) {
            if (list[i].name === name) return list[i]
        }
        return list.length > 0 ? list[0] : null
    }
    // eglfs では、ウィンドウを作った後に別の画面へ移すと描画先が無くなり("Cannot sync before platform init!")
    // 何も表示されない。eglfs では操作する画面(DrmDisplay が起動前に決める)に任せ、画面は動かさない
    Component.onCompleted: {
        themeSnap.apply()   // 起動時はそのまま反映する
        themeReady = true   // 初回テーマを適用してから昼夜別輝度を選ぶ(起動時の一瞬の誤切替を防ぐ)
        if (!displaySettings.isEglfs)
            window.screen = Qt.binding(() => window.findScreen(displaySettings.targetScreenName))
        // 起動音は、オープニングが始まるときに鳴らす(SplashScreen)。オープニングを出さない起動(--skip-boot など)では、ここで鳴らす。
        // 起動画面の書き出し(--export-splash)では鳴らさない
        if (!splashExport && !splash.openingEnabled) systemSound.play("start")
    }
    onScreenChanged: if (!displaySettings.isEglfs) Qt.callLater(window.placeOnScreen)
    // 画面を移ったとき: 全画面なら一度ウィンドウに戻して出し直し、ウィンドウ表示なら新しい画面の中央へ置く
    function placeOnScreen() {
        if (!window.screen) return
        if (window.visibility === Window.FullScreen) {
            window.visibility = Window.Windowed
            window.x = window.screen.virtualX
            window.y = window.screen.virtualY
            window.visibility = Qt.binding(() => (startFullscreen || window.immersive) ? Window.FullScreen : Window.Windowed)
        } else {
            window.x = window.screen.virtualX + Math.max(0, (window.screen.width - window.width) / 2)
            window.y = window.screen.virtualY + Math.max(0, (window.screen.height - window.height) / 2)
        }
    }
    color: Theme.background

    // 起動音の音量・出力先は、設定の「システム」に従う

    // ---- 初期セットアップ(SetupScreen)。初回の起動で出し、済んだら出さない。設定から開き直せる(hardwareSetup.reset) ----
    property bool setupSuppressed: (bootSkipped || startOnSettings || splashExport) && openSetupStep < 0
    readonly property bool setupShown: !setupSuppressed && (!hardwareSetup.done || openSetupStep >= 0) && !setupClosed
    property bool setupClosed: false
    Connections {
        target: hardwareSetup
        function onDoneChanged() {
            window.setupSuppressed = false
            window.setupClosed = hardwareSetup.done
        }
    }

    // ---- 画面の移り方 ----
    // クイックパネル・バーを使える状態か(起動画面・初期セットアップ・終了の画面などの間は使えない)
    readonly property bool uiReady: !boot.active && splash.openingDone && !splash.noticeShowing && !exitConfirmation.opened
                                    && !setupShown && shutdownManager.state === "idle"
    readonly property Item home: homeLoader.item
    // 今の画面(QuickActions の id。バーの選んだ色に使う)
    readonly property string screenId: lookLoader.item ? "look" : stack.depth > 1 || stack.currentItem !== home
                                       ? (stack.currentItem && stack.currentItem.screenId ? stack.currentItem.screenId : "") : showAa ? "androidAuto" : "home"
    function toggleMenu() {
        if (!uiReady && !quickPanel.open) return
        quickPanel.toggle()
    }
    // メイン画面へ戻る(--open-settings 起動などで、まだ作っていなければ作る)
    function goMain() {
        closeLook()
        if (home) { if (stack.currentItem !== home) stack.pop(home) }
        else { if (stack.depth > 0) stack.clear(StackView.Immediate); homeLoader.create() }
    }
    // ほかの画面を開く。すでにほかの画面にいるなら、それと入れ替える(重ねない。「戻る」はいつもメイン画面へ)
    function openScreen(id, component, properties) {
        closeLook()
        if (home) home.stopEditing()
        if (stack.currentItem && stack.currentItem.screenId === id) return stack.currentItem
        if (stack.currentItem && stack.currentItem !== home) return stack.replace(stack.currentItem, component, properties || {})
        return stack.push(component, properties || {})
    }
    function openSettings(page) {
        const screen = openScreen("settings", settingsComponent)
        if (!screen) return
        if (page) screen.openPage(page)
        else screen.mode = "front"
    }
    // 見た目を変える画面: ホーム画面を見本に使うので、ホームへ戻ってから、その上に重ねる
    property bool lookFromSettings: false
    function openLook() {
        if (!DrivingLock.allow("見た目を変える画面")) return
        if (lookLoader.item) return
        const fromSettings = screenId === "settings"
        goMain()
        if (!home) return
        home.stopEditing()
        showAa = false
        lookFromSettings = fromSettings
        lookLoader.active = true
    }
    function closeLook() { lookLoader.active = false }
    function handleAction(id) {
        if (!uiReady) return
        if (id !== "quick") quickPanel.hide()
        if (id.startsWith("page:")) { openSettings(id.substring(5)); return }
        if (id.startsWith("pick:")) { actionPicker.show(id.substring(5)); return }
        switch (id) {
        case "home": goMain(); if (home) home.stopEditing(); showAa = false; break
        case "androidAuto":
            if (!streaming) { notifications.show("Android Auto", "スマートフォンが接続されていません", 0, "mdi:android"); break }
            goMain(); if (home) home.stopEditing(); showAa = true
            break
        case "vehicle": openScreen("vehicle", vehicleComponent); break
        case "dtc": { const v = openScreen("vehicle", vehicleComponent); if (v) v.openPage("dtc"); break }
        case "camera": openScreen("camera", cameraComponent); break
        case "race": openScreen("race", raceComponent); break
        case "accel": { const r = openScreen("race", raceComponent); if (r) r.tab = 2; break }
        case "settings": openSettings(""); break
        case "drivingLock": openSettings("safety"); break
        case "androidAutoInfo": openSettings("androidAuto"); break
        case "alertRules": openSettings("alerts"); break
        case "update": openSettings("update"); break
        case "system": openSettings("system"); break
        case "look": openLook(); break
        case "edit": goMain(); if (home) home.toggleEditing(); break
        case "volume": brightnessOsd.hide(); volumeOsd.show(); break
        case "brightness": volumeOsd.hide(); brightnessOsd.show(); break
        case "quick": quickPanel.show(); break
        case "power": exitConfirmation.open(); break
        }
    }
    Connections {
        target: QuickActions
        function onRequested(id) { window.handleAction(id) }
    }

    // 起動画面中の Esc はスキップ。クイックパネルなどが開いていれば閉じ、フルスクリーン中はクイックパネルを開き、ホームでは終了確認を出す。
    Shortcut {
        sequence: "Esc"
        onActivated: {
            if (shutdownManager.state !== "idle") {
                return   // 終了の準備中は何もしない
            } else if (exitConfirmation.opened) {
                exitConfirmation.close()
            } else if (notifications.historyOpen) {
                notifications.historyOpen = false // 通知履歴を開いている間は、まずそれを閉じる
            } else if (!splash.openingDone) {
                splash.skipOpening()     // オープニングの間の Esc は、画面を押したときと同じ(待ちは打ち切らない)
            } else if (boot.active) {
                boot.skip()
            } else if (splash.noticeShowing) {
                splash.dismissNotice()   // 注意事項の表示中の Esc は「確認してメイン画面へ」
            } else if (window.setupShown) {
                if (setupLoader.item) setupLoader.item.go(setupLoader.item.step - 1)   // 初期セットアップでは 1 つ前へ
            } else if (actionPicker.open) {
                actionPicker.close()
            } else if (quickPanel.open) {
                quickPanel.hide()
            } else if (lookLoader.item) {
                lookLoader.item.back()
            } else if (window.immersive) {
                quickPanel.show()
            } else if (window.screenId === "settings") {
                stack.currentItem.goBack()        // 探す → 詳しい設定 → 最初の画面 → メイン画面
            } else if (stack.depth > 1) {
                stack.pop()
            } else {
                exitConfirmation.open()
            }
        }
    }

    Shortcut {
        sequences: ["F10", "Menu"]
        onActivated: window.toggleMenu()
    }

    // ---- 音量・明るさのショートカット ----
    // 既存のキー(Esc / F10 / Menu / Meta・Super)や、OS・ブラウザが奪いやすい
    // メディアキー(Volume Up など。OS 側の音量とも二重になる)・Alt 系・Ctrl+Alt+矢印は使わない。
    // すべて Ctrl+Shift+文字。将来の物理ボタンも、同じキーイベントを送れば同じ動作になる。
    // どちらも「キーボードで左のキー = 下げる、右のキー = 上げる」にそろえる(隣り合う 2 つのキー)。
    //   Ctrl+Shift+V / B   マスター音量を下げる / 上げる(V = Volume。各系統の個別音量はそのまま。
    //                      Ctrl+Shift を押さえた左手の人差し指で届く)
    //   Ctrl+Shift+K / L   画面の明るさを下げる / 上げる(L = Light)
    // 押しっぱなしで連続して変わる。操作すると、対応する表示が出て、しばらくして自動で閉じる。
    // バー(NavBar)の音量も、同じ stepVolume を使う。
    readonly property int volumeStep: 5
    readonly property int brightnessStep: 10
    function stepVolume(dir) { audioSettings.adjustMasterVolume(dir * window.volumeStep); brightnessOsd.hide(); volumeOsd.show() }
    function stepBrightness(dir) { brightnessController.adjustBrightness(dir * window.brightnessStep); volumeOsd.hide(); brightnessOsd.show() }

    Shortcut {
        sequence: "Ctrl+Shift+V"
        onActivated: window.stepVolume(-1)
    }
    Shortcut {
        sequence: "Ctrl+Shift+B"
        onActivated: window.stepVolume(1)
    }
    Shortcut {
        sequence: "Ctrl+Shift+L"
        onActivated: window.stepBrightness(1)
    }
    Shortcut {
        sequence: "Ctrl+Shift+K"
        onActivated: window.stepBrightness(-1)
    }

    // ---- バックカメラ: ダミーのバック信号の入/切(外部マイコンからの入力ができるまでの確認用) ----
    //   Ctrl+Shift+R   バック信号を入れる / 切る(R = Reverse)。入れると、どの画面でもカメラの映像に切り替わる
    Shortcut {
        sequence: "Ctrl+Shift+R"
        autoRepeat: false
        onActivated: reverseCamera.toggleMockReverse()
    }

    // ---- 終了(ACC OFF): 外部マイコンが ACC OFF を確定して終了を要求したときの代わり(外部マイコンができるまでの確認用) ----
    //   Ctrl+Shift+P   終了を要求する(P = Power)。終了の準備の画面に切り替え、裏で終了処理を行い、済んだら電源を切る
    //                  (設定「電源管理」で、電源を切らずにアプリだけ終了するようにもできる)
    Shortcut {
        sequence: "Ctrl+Shift+P"
        autoRepeat: false
        onActivated: shutdownManager.requestShutdown("ACC OFF(テスト: Ctrl+Shift+P)")
    }
    Connections {
        target: shutdownManager
        function onStateChanged() {
            // 終了の画面(ShutdownScreen)が、ロゴを出して終了処理を待ち、済んだらフェードアウトして finish()(電源を切る)を呼ぶ
            if (shutdownManager.state === "preparing") {
                exitConfirmation.close()
                quickPanel.hide()
            }
        }
    }

    // ---- コンソールへ(eglfs のときだけ) ----
    // eglfs ではアプリが画面とキーボードを使っているので、Ctrl+Alt+F2 などで画面(VT)を切り替えられない。
    // 代わりに、これらのキーでアプリを終了する。自動起動のサービス(scripts/bootsplash)は、終了すると tty1 に
    // ログイン画面を出す(アプリに戻るときは sudo systemctl start opencruise)
    Shortcut {
        enabled: displaySettings.isEglfs
        context: Qt.ApplicationShortcut
        sequences: ["Ctrl+Alt+Backspace", "Ctrl+Alt+F1", "Ctrl+Alt+F2", "Ctrl+Alt+F3", "Ctrl+Alt+F4", "Ctrl+Alt+F5", "Ctrl+Alt+F6"]
        onActivated: {
            console.info("[app] quitting to switch to the console (Ctrl+Alt+F1-F6 / Ctrl+Alt+Backspace)")
            Qt.quit()
        }
    }

    // ---- テーマ(昼夜・アクセント色)の切り替え ----
    // 色をアニメーションさせると、色を使うすべての部品(メーターの描画など)が毎フレーム計算し直しになり重い。
    // そこで、切り替え前の画面(rotor)を 1 枚の画像に写して上に重ね、その下でテーマを一度で切り替え、
    // 画像だけを薄くしていく(動かすのは画像 1 枚の不透明度だけ)。
    ShaderEffectSource {
        id: themeSnap
        z: 1000
        anchors.centerIn: parent
        width: rotor.width
        height: rotor.height
        rotation: rotor.rotation
        sourceItem: rotor
        live: false
        hideSource: false
        visible: false
        enabled: false   // タッチは下へ通す
        property bool pending: false
        // 写したフレームを確実に過ぎてから切り替えるため、2 フレーム待つ(描画が別スレッドのときの行き違い対策)
        property int waitFrames: 0

        function apply() {
            Theme.night = window.displayNight
            Theme.accentIndex = window.wantAccent
            Theme.accentCustom = window.wantAccentCustom
            Theme.style = window.wantStyle
        }
        function request() {
            const same = Theme.night === window.displayNight && Theme.accentIndex === window.wantAccent
                         && Theme.style === window.wantStyle
            if (same && Theme.accentCustom === window.wantAccentCustom) return
            // 自由な色をなぞっている間は、そのつど画面を撮り直さず、その場で色だけ変える(滑らかに追従させるため)
            if (same && Theme.accentCustom !== "" && window.wantAccentCustom !== "") {
                Theme.accentCustom = window.wantAccentCustom
                return
            }
            if (pending) return   // 写している最中。写し終えたときに今の値で切り替える
            if (!window.visible || rotor.width <= 0) { apply(); return }
            themeFade.stop()
            opacity = 1
            visible = true
            pending = true
            waitFrames = 2
            scheduleUpdate()   // 次のフレームで今の画面を写す
        }
        // 写し終えたフレームの後で切り替え、画像を薄くする
        Connections {
            target: window
            enabled: themeSnap.pending
            function onFrameSwapped() {
                if (--themeSnap.waitFrames > 0) { window.requestUpdate(); return }
                themeSnap.pending = false
                themeSnap.apply()
                themeFade.restart()
            }
        }
        NumberAnimation {
            id: themeFade
            target: themeSnap
            property: "opacity"
            from: 1
            to: 0
            duration: 500
            easing.type: Easing.InOutQuad
            onFinished: themeSnap.visible = false
        }
    }

    // ---- 画面の回転(設定「表示 > 画面」)。表示する部品はすべてこの中に置き、回転と縦横の入れ替えを受ける ----
    // 入力(タッチ・マウス)の座標も回転に合わせて変換される。
    Item {
        id: rotor
        readonly property bool quarter: displaySettings.rotation === 90 || displaySettings.rotation === 270
        // バー(NavBar)の場所: 置く側(0 = 出さない / 1 = 左 / 2 = 右 / 3 = 下)と幅・高さ。
        // 各画面(StackView)・バックカメラ・通知履歴などは、その分だけ狭くして重ならないようにする
        // (起動画面・終了の画面・終了確認は全面のまま、バーの上に出す)。初期セットアップの間はバーを出さない
        readonly property int barEdge: splashExport || window.setupShown ? 0 : displaySettings.barEdge
        readonly property real barSize: barEdge === 0 ? 0 : Math.round((barEdge === 3 ? 100 : 128) * Theme.uiScale)
        readonly property real leftSpace: barEdge === 1 ? barSize : 0
        readonly property real rightSpace: barEdge === 2 ? barSize : 0
        readonly property real bottomSpace: barEdge === 3 ? barSize : 0
        // バーを除いた中身の範囲の中央へずらす量(画面の中央に出す表示用)
        readonly property real centerShift: (leftSpace - rightSpace) / 2
        anchors.centerIn: parent
        width: quarter ? parent.height : parent.width
        height: quarter ? parent.width : parent.height
        rotation: displaySettings.rotation

        // Windows キー(Meta / Super)でクイックパネルを開閉する。
        // フォーカス専用の兄弟 Item に置くと、TextField などへフォーカスが移った後に
        // キーイベントを受け取れない。rotor は各画面の親なので、未処理のイベントをここで拾う。
        Keys.onPressed: (event) => {
            if (!event.isAutoRepeat
                    && (event.key === Qt.Key_Meta || event.key === Qt.Key_Super_L || event.key === Qt.Key_Super_R)) {
                window.toggleMenu()
                event.accepted = true
            }
        }

        // 背景(テーマの背景色と、模様・画像)。各画面は背景を塗らず、これが見える
        ThemeBackground {
            id: themeBackdrop
            anchors.fill: parent
            z: -1
        }

        // 通知履歴パネル(ベルボタンで開く。ポップアップより下、各画面より上)
        NotificationHistoryPanel {
            edge: rotor.barEdge
            anchors.fill: parent
            anchors.leftMargin: rotor.leftSpace
            anchors.rightMargin: rotor.rightSpace
            anchors.bottomMargin: rotor.bottomSpace
            z: 90
        }

        // スマートフォン通知は、設定で許可したときだけ画面上部にポップアップする。
        Connections {
            target: phoneStatus
            function onNoticeReceived(notice) {
                if (!appSettings.phoneNoticePopupEnabled)
                    return
                const message = String(notice.text || "").trim()
                if (message === "")
                    return
                notifications.show("スマホ通知", message, 0, notice.icon || "notifications", 5000)
            }
        }

        // 警告・注意のルール(設定 > 車両 > 警告・注意)。メーターが無くても動くよう、起動時に作っておく(シングルトンは使われるまで作られない)
        readonly property bool alertRulesLoaded: AlertRules.loaded
        // カメラ画面の車の値(録画に重ねる文字)。画面を閉じても録画中は作り続けるので、起動時に作っておく
        readonly property bool cameraStudioFeederRunning: CameraStudioFeeder.running

        // 警告音(警告・注意のルール)。鳴らす場所はここだけ。どの警告が鳴っているかは WarningAlarm が管理する
        Connections {
            target: WarningAlarm
            // 1 クールだけ鳴らす(出たとき・アプリ開始時のルール)。profile はルールごとの音の指定(音・電子音・回数・間)
            function onAlertShot(profile) { systemSound.playCue("alert", profile) }
            function onCautionBeep(profile) { systemSound.playCue("caution", profile) }
        }
        // 続けて鳴らす警告(出ている間鳴らすルール): いちばん新しい警告のプロファイルで、間をあけて繰り返す・ずっと鳴らす。
        // 先にプロファイルを流してから、鳴らすかどうかを流す(古いプロファイルで鳴り始めないように)
        Binding { target: systemSound; property: "alertProfile"; value: WarningAlarm.topProfile }
        Binding { target: systemSound; property: "alertActive"; value: WarningAlarm.audibleCount > 0 }

        // グラフ用に、車両データ(メーターと同じ計測値。基本単位)を一定間隔で履歴へ入れる
        // (車両信号は VehicleSignals でまとめた値。ECU と両方にある項目は、設定の選び方で選んだ方。
        //  エンジン ECU だけの計測値も、来ている項目だけ一緒に入れる。ecu.numericValues())
        Timer {
            interval: VehicleHistory.sampleMs
            running: VehicleSignals.anyAvailable   // データ源が無い間は記録しない
            repeat: true
            onTriggered: VehicleHistory.push(Object.assign(ecu.numericValues(), VehicleSignals.values()))
        }

        Connections {
            target: can
            function onDataAvailableChanged() { if (!can.dataAvailable && !ecu.available) VehicleHistory.clear() }
        }

        // 画面上部のポップアップ通知（映像表示中も最前面）
        NotificationPopup {
            z: 100
            anchors.top: parent.top
            anchors.topMargin: Theme.margin
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.horizontalCenterOffset: rotor.centerShift
        }

        StackView {
            id: stack
            anchors.fill: parent
            anchors.leftMargin: rotor.leftSpace
            anchors.rightMargin: rotor.rightSpace
            anchors.bottomMargin: rotor.bottomSpace

            // 新しい画面が入る：少し拡大した状態から通常サイズへ
            pushEnter: Transition {
                ParallelAnimation {
                    NumberAnimation {
                        property: "opacity"
                        from: 0.0
                        to: 1.0
                        duration: 220
                        easing.type: Easing.OutCubic
                    }

                    NumberAnimation {
                        property: "scale"
                        from: 1.035
                        to: 1.0
                        duration: 220
                        easing.type: Easing.OutCubic
                    }
                }
            }

            // 現在の画面が後ろへ移動：控えめに縮小・フェード
            pushExit: Transition {
                ParallelAnimation {
                    NumberAnimation {
                        property: "opacity"
                        from: 1.0
                        to: 0.75
                        duration: 180
                        easing.type: Easing.OutCubic
                    }

                    NumberAnimation {
                        property: "scale"
                        from: 1.0
                        to: 0.985
                        duration: 180
                        easing.type: Easing.OutCubic
                    }
                }
            }

            // 前の画面に戻る：通常サイズへ拡大・フェードイン
            popEnter: Transition {
                ParallelAnimation {
                    NumberAnimation {
                        property: "opacity"
                        from: 0.75
                        to: 1.0
                        duration: 220
                        easing.type: Easing.OutCubic
                    }

                    NumberAnimation {
                        property: "scale"
                        from: 0.985
                        to: 1.0
                        duration: 220
                        easing.type: Easing.OutCubic
                    }
                }
            }

            // 現在の画面が消える：少し縮小しながらフェードアウト
            popExit: Transition {
                ParallelAnimation {
                    NumberAnimation {
                        property: "opacity"
                        from: 1.0
                        to: 0.0
                        duration: 180
                        easing.type: Easing.InCubic
                    }

                    NumberAnimation {
                        property: "scale"
                        from: 1.0
                        to: 0.965
                        duration: 180
                        easing.type: Easing.InCubic
                    }
                }
            }

            // メイン画面は、起動画面が 1 度描かれてから作る(作るのに時間がかかるので、先に起動画面を出す)。
            // 作るのも分けて少しずつ進め(非同期)、その間も起動画面のアニメーションが止まらないようにする
            Component.onCompleted: {
                if (splashExport) {
                    // 起動画面の書き出し(--export-splash): メイン画面は作らない(起動画面だけを描く)
                } else if (startOnSettings) {
                    stack.push(settingsComponent)
                    boot.report("home", 5, "設定画面から起動", "started on the settings screen")       // 5 = Skipped
                    boot.report("widgets", 5, "設定画面から起動", "started on the settings screen")
                } else {
                    homeLoader.waiting = true
                }
            }
        }
        QtObject {
            id: homeLoader
            property bool waiting: false   // 起動画面の最初の 1 枚を待っている
            property var incubator: null
            property bool ready: false     // メイン画面ができた(できるまで起動画面を消さない)
            property Item item: null       // できたメイン画面
            property real startedAt: 0
            function create() {
                if (item || incubator) return
                startedAt = Date.now()
                boot.report("home", 1, "作成中", "creating")                         // 1 = Running
                boot.report("widgets", 1, "メイン画面の作成を待っています", "waiting for the main screen")
                stallWatch.mark = "main screen creation started"
                const inc = homeComponent.incubateObject(stack, {}, Qt.Asynchronous)
                const done = () => {
                    if (inc.status === Component.Ready) {
                        stallWatch.mark = "main screen added"
                        stallWatch.pushedAt = Date.now()
                        stack.push(inc.object, {}, StackView.Immediate)
                        homeLoader.item = inc.object
                        homeLoader.ready = true
                        const ms = Date.now() - startedAt
                        boot.report("home", 2, ms + " ms")                // 2 = Ready
                        console.info("[boot] main screen created (" + ms + " ms, built incrementally behind the splash)")
                        widgetWatch.update()
                    } else if (inc.status === Component.Error) {
                        console.error("[boot] could not create the main screen")
                        boot.report("home", 4, "作成に失敗しました", "creation failed")      // 4 = Failed
                        widgetWatch.finished = true
                        boot.report("widgets", 5, "メイン画面を作れなかったため中止", "cancelled (main screen failed)")
                        homeLoader.ready = true   // 起動画面のまま固まらないようにする
                    }
                }
                if (inc.status !== Component.Loading) done()
                else inc.onStatusChanged = (status) => done()
                incubator = inc
            }
        }
        // 画面が止まったときの記録(原因調べ用)。50 ms ごとの Timer が大きく遅れたら、止まった長さと直前の出来事をログに残す。
        // pushedAt: メイン画面を入れた直後の最初のフレームにかかった時間も記録する
        QtObject {
            id: stallWatch
            property double last: Date.now()
            property string mark: "start"
            property double pushedAt: 0
        }
        Timer {
            interval: 50; repeat: true; running: true
            onTriggered: {
                const now = Date.now()
                const gap = now - stallWatch.last - interval
                stallWatch.last = now
                if (gap > 150) console.warn("[perf] UI thread stalled " + gap + " ms (after: " + stallWatch.mark + ")")
            }
        }
        Connections {
            target: window
            enabled: stallWatch.pushedAt > 0
            function onFrameSwapped() {
                console.info("[perf] first frame after the main screen was added: " + (Date.now() - stallWatch.pushedAt) + " ms")
                stallWatch.pushedAt = 0
                stallWatch.mark = "first frame done"
            }
        }
        // 起動画面の「ウィジェット」の段階: 作っている途中の数を見て、すべて作り終えたら完了にする(起動時の 1 回だけ)
        QtObject {
            id: widgetWatch
            property bool finished: false
            property string lastText: ""
            function update() {
                if (finished || homeLoader.startedAt === 0) return
                const loading = WidgetRegistry.widgetsLoading, loaded = WidgetRegistry.widgetsLoaded
                // メイン画面を作っている間は、全部で何個になるかまだ分からないので、できた数だけ出す
                if (!homeLoader.ready || loading > 0) {
                    const text = homeLoader.ready ? "作成中 " + loaded + " / " + (loaded + loading) + " 個"
                                                  : "作成中 " + loaded + " 個できました"
                    if (text !== lastText) {
                        lastText = text
                        boot.report("widgets", 1, text, "creating " + loaded + (homeLoader.ready ? " / " + (loaded + loading) : " done so far"))
                    }
                    return
                }
                finished = true
                const took = Date.now() - homeLoader.startedAt
                boot.report("widgets", 2, loaded + " 個 (" + took + " ms)", loaded + " widgets (" + took + " ms)")
            }
        }
        Connections {
            target: WidgetRegistry
            enabled: homeLoader.startedAt > 0 && !widgetWatch.finished
            function onWidgetsLoadingChanged() { Qt.callLater(widgetWatch.update) }
            function onWidgetsLoadedChanged() { Qt.callLater(widgetWatch.update) }
        }
        Connections {
            target: window
            enabled: homeLoader.waiting
            function onFrameSwapped() {
                homeLoader.waiting = false
                Qt.callLater(homeLoader.create)
            }
        }

        // 起動(オープニング)画面。外部機器などの待ちが終わるまで最前面に出し、終わったらフェードアウトする
        SplashScreen {
            id: splash
            objectName: "splash"   // --export-splash で C++ から探す
            anchors.fill: parent
            z: 50
            // 待ちが終わっても、メイン画面ができるまでは起動画面を出したままにする(空の画面を見せない)
            // メイン画面は起動画面の裏で作っておく。できて起動の待ちが終わったら注意事項を出し(SplashScreen)、済んだらメイン画面へ移る。
            // ゲージの動き・点滅・警告などは、移る合図(boot.release)まで始めない
            ready: boot.done && (homeLoader.ready || startOnSettings)
            skipNotice: bootSkipped || startOnSettings
            opacity: splash.canClose ? 0 : 1
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 400; easing.type: Easing.InOutQuad } }
        }

        // 初期セットアップ(初回だけ)。起動画面(z 50)の下に作っておき、起動画面が消えると見える。バックカメラ・終了の画面はこれより手前に出る
        Loader {
            id: setupLoader
            z: 40
            anchors.fill: parent
            anchors.leftMargin: rotor.leftSpace
            anchors.rightMargin: rotor.rightSpace
            anchors.bottomMargin: rotor.bottomSpace
            active: window.setupShown || opacity > 0
            opacity: window.setupShown ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 250; easing.type: Easing.InOutQuad } }
            sourceComponent: SetupScreen { step: Math.max(0, openSetupStep) }
        }

        // バックカメラの映像(バック信号が入ったら、各画面・通知・起動画面より手前に全面で出す。明るさの幕よりは奥)
        ReverseCameraView {
            anchors.fill: parent
            anchors.leftMargin: rotor.leftSpace
            anchors.rightMargin: rotor.rightSpace
            anchors.bottomMargin: rotor.bottomSpace
            z: 200
        }

        // 見た目を変える画面。ホーム画面(動いたまま)を見本に映すので、StackView には積まず、上に重ねる
        Loader {
            id: lookLoader
            z: 30
            anchors.fill: parent
            anchors.leftMargin: rotor.leftSpace
            anchors.rightMargin: rotor.rightSpace
            anchors.bottomMargin: rotor.bottomSpace
            active: false
            sourceComponent: LookScreen {
                launcher: window.home ? window.home.launcherItem : null
                pages: window.home ? window.home.widgetPages : null
                bar: navBar
                backdrop: themeBackdrop
                frame: rotor
                onBack: { const again = window.lookFromSettings; window.closeLook(); if (again) window.openSettings("") }
                onDecorRequested: { window.closeLook(); if (!window.home.editing) window.home.toggleEditing(); window.home.launcherItem.setEditPanel("decor") }
            }
        }

        // ボタンを選ぶ画面
        ActionPicker {
            id: actionPicker
            z: 85
            anchors.fill: parent
            anchors.leftMargin: rotor.leftSpace
            anchors.rightMargin: rotor.rightSpace
            anchors.bottomMargin: rotor.bottomSpace
        }

        // クイックパネル(上から引き出す。各画面・ボタンを選ぶ画面より手前、通知より奥)
        QuickPanel {
            id: quickPanel
            z: 88
            anchors.fill: parent
            anchors.leftMargin: rotor.leftSpace
            anchors.rightMargin: rotor.rightSpace
            anchors.bottomMargin: rotor.bottomSpace
            allowed: window.uiReady && !reverseCamera.shown && !actionPicker.open
            onEditRequested: actionPicker.show("quick")
            onSettingsRequested: window.handleAction("settings")
        }

        // バー(時刻・お知らせ・画面を移るボタン・音量)。起動画面・注意事項・初期セットアップの間は出さない。
        // 各画面・バックカメラの横に置き(重ならない)、明るさの幕(z 1000)の下・終了の画面(z 950)の下にする
        NavBar {
            id: navBar
            z: 210
            edge: rotor.barEdge
            x: rotor.barEdge === 2 ? parent.width - width : 0
            y: rotor.barEdge === 3 ? parent.height - height : 0
            width: rotor.barEdge === 3 ? parent.width : rotor.barSize
            height: rotor.barEdge === 3 ? rotor.barSize : parent.height
            opacity: rotor.barEdge !== 0 && splash.canClose ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 400; easing.type: Easing.InOutQuad } }
            screenId: window.screenId
            navEnabled: !reverseCamera.shown
            onClockClicked: window.toggleMenu()
            onEditRequested: actionPicker.show("bar")
            onVolumeStep: (dir) => window.stepVolume(dir)
            onVolumeClicked: { brightnessOsd.hide(); volumeOsd.show() }
        }

        // 終了の画面(終了の要求を受けたら、ほかの画面・バックカメラ・通知より手前に全面で出す。明るさの幕よりは奥)
        ShutdownScreen {
            anchors.fill: parent
            z: 950
        }

        // 画面の明るさ(ソフトウェア方式のときだけ不透明度が 0 より大きくなる黒い幕)。
        // 入力は受けない(MouseArea を持たない)。映像・起動画面を含む全体を暗くするため、最前面に近い位置に置く。
        Rectangle {
            anchors.fill: parent
            z: 1000
            color: "black"
            opacity: splashExport ? 0 : brightnessController.overlayOpacity   // 起動画面の書き出し(--export-splash)に暗幕を写さない
            visible: opacity > 0
        }

        // 画面キーボード(文字の入力欄にフォーカスが入ると下から出る。Wi-Fi のパスワードなど)。音量・明るさの表示よりは奥
        OnScreenKeyboard {
            z: 1050
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: rotor.leftSpace
            anchors.rightMargin: rotor.rightSpace
            anchors.bottomMargin: rotor.bottomSpace
            target: window.activeFocusItem
        }

        // 音量・明るさの操作表示(幕より手前に置き、明るさを下げても読めるようにする)
        // 音量・明るさの表示は、どちらも画面の下の中央に小さく出す(同じ幅・同じ位置。片方を出すともう片方は閉じる)
        VolumeOsd {
            id: volumeOsd
            z: 1100
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.horizontalCenterOffset: rotor.centerShift
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 40 * Theme.uiScale + rotor.bottomSpace
        }
        BrightnessOsd {
            id: brightnessOsd
            z: 1100
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.horizontalCenterOffset: rotor.centerShift
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 40 * Theme.uiScale + rotor.bottomSpace
        }

        // ---- 終了確認(画面の回転に合わせて回るよう、Popup ではなく通常の部品で作る) ----
        Item {
            id: exitConfirmation
            property bool opened: false
            function open() { opened = true }
            function close() { opened = false }

            anchors.fill: parent
            z: 1200
            visible: scrim.opacity > 0

            Rectangle {
                id: scrim
                anchors.fill: parent
                color: Qt.rgba(0, 0, 0, 0.55)
                opacity: exitConfirmation.opened ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 160 } }
                MouseArea { anchors.fill: parent }   // 背後を操作させない
            }

            // Basic スタイルの既定(白背景・黒文字)だと夜間配色で文字が読めないため、テーマの色で描く
            Rectangle {
                anchors.centerIn: parent
                width: Math.min(480, rotor.width - Theme.margin * 2)
                height: exitColumn.implicitHeight + Theme.margin * 3
                radius: Theme.radius + 8
                color: Theme.panel
                border.color: Theme.panelBorder
                scale: exitConfirmation.opened ? 1 : 0.94
                opacity: exitConfirmation.opened ? 1 : 0
                Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                Behavior on opacity { NumberAnimation { duration: 160 } }

                Column {
                    id: exitColumn
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.margin * 1.5 }
                    spacing: Theme.margin
                    Text {
                        text: "終了確認"
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.bold: true
                        font.pixelSize: 24
                    }
                    Text {
                        width: parent.width
                        text: "アプリを終了しますか？"
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: 22
                        wrapMode: Text.WordWrap
                    }
                    Row {
                        width: parent.width
                        spacing: 12
                        layoutDirection: Qt.RightToLeft
                        ActionButton {
                            text: "終了"
                            onClicked: Qt.quit()
                        }
                        ActionButton {
                            text: "キャンセル"
                            onClicked: exitConfirmation.close()
                        }
                    }
                }
            }
        }
    }

    // ---- 終了の画面(シャットダウン・再起動・サービスの停止のとき) ----
    // systemd から終了の合図(SIGTERM)を受けた C++(main.cpp)が showShutdownScreen を呼ぶ。今の画面を、Linux の
    // 起動・終了画面(Plymouth)と同じ画像へ少しずつ切り替え、それを描き終えてから終わる。終わった後は Plymouth が
    // 同じ画像を出すので、画面が途中で止まったまま(色がおかしくなっていく)にならずに終了画面へ移る。
    // 画像はインストール済みの Plymouth のテーマのもの(無ければ起動画面の背景色だけ)。回転とは関係なく画面全体を覆う。
    property bool shutdownShown: false
    property bool shutdownQuitArmed: false
    function showShutdownScreen(imageUrl) {
        // 終了処理(ACC OFF)の後に電源を切っている途中で、systemd から終了の合図が来た:
        // もう終了の画面(真っ黒)なので、Plymouth の画像には切り替えずにすぐ終わる
        if (shutdownManager.state === "stopping" || shutdownManager.state === "failed") {
            Qt.quit()
            return
        }
        if (shutdownShown) return
        shutdownImage.source = imageUrl || ""
        shutdownShown = true
        shutdownFade.start()
    }
    Item {
        id: shutdownCover
        anchors.fill: parent
        z: 10000
        visible: opacity > 0
        opacity: 0
        Rectangle { anchors.fill: parent; color: Theme.bootBackground }
        Image {
            id: shutdownImage
            anchors.fill: parent
            fillMode: Image.Stretch
            asynchronous: false
            cache: false
        }
        // 終了画面のあいだは、タッチなどを受けない
        MouseArea { anchors.fill: parent; enabled: window.shutdownShown }
        NumberAnimation {
            id: shutdownFade
            target: shutdownCover
            property: "opacity"
            to: 1
            duration: 300
            easing.type: Easing.InOutQuad
            onFinished: window.shutdownQuitArmed = true   // 覆い終えた画面を描いてから終わる(次の frameSwapped)
        }
    }
    Connections {
        target: window
        enabled: window.shutdownQuitArmed
        function onFrameSwapped() { Qt.quit() }
    }
    // 覆い終えた後、画面が変わらず描き直しが起きないときのため、1 枚描かせる
    onShutdownQuitArmedChanged: if (shutdownQuitArmed) window.update()

    Component {
        id: homeComponent
        HomeScreen {
            immersive: window.immersive
            showAa: window.showAa
            onGoHome: window.showAa = false
            onOpenLook: window.openLook()
        }
    }

    Component {
        id: settingsComponent
        SettingsScreen {
            onBack: window.goMain()
        }
    }

    // カメラ画面(バーの「カメラ」。カメラ・日時・車の値・文字を置いて録画する)
    Component {
        id: cameraComponent
        CameraStudioScreen {
            onBack: stack.pop()
        }
    }

    // レースモード(試験的な機能。設定でオンにしたときだけ、ボタンに選べる)
    Component {
        id: raceComponent
        RaceScreen {
            onBack: stack.pop()
        }
    }

    // 車両画面(バーの「車両」。ECU の診断・故障コード・車両信号)
    Component {
        id: vehicleComponent
        VehicleScreen {
            onBack: stack.pop()
        }
    }
}
