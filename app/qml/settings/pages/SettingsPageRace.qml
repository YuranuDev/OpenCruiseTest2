// 設定「カメラ・レース > レースモード」: サーキット用のラップ計測・加速計測の画面を出すか、自動の録画、シフトライト。
import QtQuick
import OpenCruise

SettingsPage {
    SettingsSection {
        title: "レースモード(試験)"
        icon: "timer"
        SettingsRow {
            label: "レースモードを使う"
            description: "「レース」の画面を使えるようにします(クイックパネルから開けます。バーにも並べられます)。ラップと区間のタイム、ベストとの差、コースの図、加速の計測ができます"
            SettingsSwitch { checked: race.enabled; onToggled: (value) => race.enabled = value }
        }
        SettingsNote { color: Theme.warn; text: "サーキットなど、閉鎖された場所だけで使ってください。公道では使わないでください。操作は、停車してから行ってください" }
        SettingsNote { text: "ラップの計測には位置(GPS)が必要ですが、GPS との通信はまだ作っていません。今は、レース画面の「試験走行」で、ダミーの車に実在しないコースを走らせて確かめられます。加速の計測は、車速だけでできます" }
    }
    SettingsSection {
        visible: race.enabled
        title: "録画"
        icon: "movie"
        SettingsRow {
            label: "計測に合わせて録画する"
            description: "「計測開始」で録画を始め、「計測終了」で止めます。ラップ・コースの図・速度・回転数・G を重ねます(カメラ画面のシーン「レース」。配置はカメラ画面で変えられます)"
            SettingsSwitch { checked: race.autoRecord; onToggled: (value) => race.autoRecord = value }
        }
    }
    SettingsSection {
        visible: race.enabled
        title: "シフトライト"
        icon: "wb_incandescent"
        SettingsRow {
            label: "点き始める回転数"
            WSStepper { value: race.shiftFrom; from: 1000; to: 12000; step: 100; suffix: " rpm"; onMoved: (v) => race.shiftFrom = v }
        }
        SettingsRow {
            label: "点滅する回転数"
            description: "変速の目安です。車のレッドゾーンより少し低くしてください"
            WSStepper { value: race.shiftTo; from: race.shiftFrom + 100; to: 13000; step: 100; suffix: " rpm"; onMoved: (v) => race.shiftTo = v }
        }
    }
}
