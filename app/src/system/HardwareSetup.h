/**
 * @file HardwareSetup.h
 * @brief 初期セットアップ(初回の起動で出す画面)と、機器の認識の状態。QML へは context property `hardwareSetup`。
 *
 * 機種を調べて音のドライバー・音の経路を合わせるのは、OS 側の opencruise-hwsetup(scripts/hwsetup。root で動く)。
 * 結果は /run/opencruise-hw/status(「キー=値」の行)に書かれるので、ここではそれを読んで画面に出す。
 * 「調べ直す」は opencruise-hwsetup-report.service を動かす(polkit で許可してある)。
 * ファイルが無い環境(開発用の PC など)でも、セットアップの画面(音のテスト・Wi-Fi・画面)は使える。
 * 音のテストは、設定「システム」の音量・出力先で鳴らす。マイクのテストは、入力の大きさだけを出す(録音は残さない)。
 */
#pragma once

#include <QMap>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QTimer>
#include <QVariantList>

#include <atomic>
#include <memory>

namespace opencruise {

class AudioSettings;
namespace alsa { class Capture; class ClipSource; class Output; }

class HardwareSetup : public QObject {
    Q_OBJECT
    /// 初期セットアップが済んでいるか(済むまで、起動すると最初に画面を出す)
    Q_PROPERTY(bool done READ done NOTIFY doneChanged)
    /// opencruise-hwsetup の結果があるか
    Q_PROPERTY(bool available READ available NOTIFY changed)
    Q_PROPERTY(bool chromebook READ chromebook NOTIFY changed)
    /// 機種の名前と、使っている音のドライバーの説明
    Q_PROPERTY(QString machine READ machine NOTIFY changed)
    Q_PROPERTY(QString audioDriver READ audioDriver NOTIFY changed)
    /// 音の状態("ok" / "warn" / "none" / "" = 分からない)と、問題があるときの説明
    Q_PROPERTY(QString audioState READ audioState NOTIFY changed)
    Q_PROPERTY(QString audioNote READ audioNote NOTIFY changed)
    /// 機器の一覧: [{ icon, title, state("ok" / "warn" / "none"), detail }]
    Q_PROPERTY(QVariantList items READ items NOTIFY changed)
    /// 読めなかったファームウェアの名前(無ければ空)
    Q_PROPERTY(QStringList missingFirmware READ missingFirmware NOTIFY changed)
    Q_PROPERTY(bool busy READ busy NOTIFY changed)
    /// 音・マイクのテストができるか(ALSA で直接鳴らすビルド)
    Q_PROPERTY(bool canTest READ canTest CONSTANT)
    Q_PROPERTY(bool micTesting READ micTesting NOTIFY micChanged)
    /// マイクの入力の大きさ(0.0〜1.0)と、テスト中にいちばん大きかった値
    Q_PROPERTY(qreal micLevel READ micLevel NOTIFY micChanged)
    Q_PROPERTY(qreal micPeak READ micPeak NOTIFY micChanged)
    Q_PROPERTY(QString micError READ micError NOTIFY micChanged)

public:
    explicit HardwareSetup(AudioSettings *audio, QObject *parent = nullptr);
    ~HardwareSetup() override;

    using Status = QMap<QString, QStringList>;
    /// 結果のファイル(環境変数 OPENCRUISE_HW_STATUS で変えられる)を読む。無ければ空
    static Status readStatus();

    bool done() const { return done_; }
    bool available() const { return !status_.isEmpty(); }
    bool chromebook() const { return value("chromebook") == QLatin1String("yes"); }
    QString machine() const;
    QString audioDriver() const;
    QString audioState() const { return audioState_; }
    QString audioNote() const { return audioNote_; }
    QVariantList items() const { return items_; }
    QStringList missingFirmware() const { return status_.value(QStringLiteral("missing_firmware")); }
    bool busy() const { return busy_; }
    bool canTest() const;
    bool micTesting() const { return micTesting_; }
    qreal micLevel() const { return micLevel_; }
    qreal micPeak() const { return micPeak_; }
    QString micError() const { return micError_; }

    /// セットアップを済みにする / 次の起動でもう一度出すようにする
    Q_INVOKABLE void finish();
    Q_INVOKABLE void reset();
    /// 機器を調べ直す
    Q_INVOKABLE void rescan();
    /// 確認の音(短い和音)を鳴らす。channel: "left" / "right" / "both"
    Q_INVOKABLE void playTest(const QString &channel);
    Q_INVOKABLE void startMicTest();
    Q_INVOKABLE void stopMicTest();

signals:
    void doneChanged();
    void changed();
    void micChanged();

private:
    QString value(const char *key) const { return status_.value(QLatin1String(key)).value(0); }
    void setDone(bool done);
    void reload();
    void rebuild();

    AudioSettings *audio_;
    bool done_ = false;
    bool busy_ = false;
    Status status_;
    QString audioState_;
    QString audioNote_;
    QVariantList items_;
    QTimer poll_;   ///< 結果のファイルの変化を見る(サウンドカードは起動の少し後に現れることがある)
    bool micTesting_ = false;
    qreal micLevel_ = 0;
    qreal micPeak_ = 0;
    QString micError_;
    std::atomic<int> micRaw_{0};   ///< 録音のスレッドが書く、直近の最大の振幅
    QTimer micTimer_;
#ifdef OPENCRUISE_WITH_ALSA
    std::unique_ptr<alsa::Capture> capture_;
    std::shared_ptr<alsa::ClipSource> clip_;
    alsa::Output *clipOutput_ = nullptr;
#endif
};

} // namespace opencruise
