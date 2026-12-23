// 設定「システム > 初期セットアップ」: この PC の機種と、音・Wi-Fi などの認識の状態。セットアップのやり直し。
import QtQuick
import OpenCruise

SettingsPage {
    SettingsSection {
        title: "この PC"
        icon: "laptop_chromebook"

        SettingsNote {
            visible: !hardwareSetup.available
            text: "機器を調べた結果がありません。機種ごとの設定(opencruise-hwsetup)は、OpenCruise 専用 OS には入っています。"
                  + "Ubuntu / Debian では scripts/install.sh の「音」で入れられます。"
        }
        SettingsInfoRow { visible: hardwareSetup.available; label: "機種"; value: hardwareSetup.machine }
        SettingsInfoRow { visible: hardwareSetup.available; label: "音のドライバー"; value: hardwareSetup.audioDriver }
        HardwareList { visible: hardwareSetup.available }
        SettingsNote { visible: hardwareSetup.audioNote !== ""; text: hardwareSetup.audioNote; color: Theme.warn }
        SettingsNote {
            visible: hardwareSetup.missingFirmware.length > 0
            text: "読めなかったファームウェア: " + hardwareSetup.missingFirmware.join("、")
        }
        SettingsRow {
            visible: hardwareSetup.available
            label: "機器を調べ直す"
            ActionButton { text: hardwareSetup.busy ? "調べています…" : "調べる"; onClicked: hardwareSetup.rescan() }
        }
    }

    SettingsSection {
        title: "初期セットアップ"
        icon: "checklist"

        SettingsRow {
            label: "初期セットアップを開く"
            description: "音のテスト・Wi-Fi・画面の明るさを、順に確かめます(今の設定は消えません)"
            ActionButton { text: "開く"; onClicked: hardwareSetup.reset() }
        }
    }
}
