// 走行中の安全装置: 走行中(本物の車速が 5 km/h 以上)は、画面をよく見ないとできない操作を止める。
//   止めるもの: 設定を探す文字の入力 / ボタンを選ぶ画面 / 見本を見ながら変える画面 / 録画の再生
//   設定 > 車両 > 安全装置 で切れる(切るときに警告を出す。uiSettings.drivingLock)
// ダミーの車速では止めない(机の上で試せるように)。車速が分からないときも止めない。
// 更新の開始(UpdateManager)と、車両側の機能(速度で動くドアロックなど)は別の仕組みで、ここには入れない。
pragma Singleton
import QtQuick

QtObject {
    readonly property bool driving: motion.speedAvailable && !motion.speedMock && motion.speedKmh >= 5
    readonly property bool enabled: uiSettings.drivingLock
    readonly property bool locked: driving && enabled

    // 今使えるか。止めているときは、その訳を知らせて false を返す
    function allow(what) {
        if (!locked) return true
        notifications.show(what, "走行中は使えません。停車してから操作してください", 2, "directions_car")
        return false
    }
}
