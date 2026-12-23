/**
 * @file AudioSettings.h
 * @brief 音量(マップ音声・音楽音声・システム)と、グループごとの出力先デバイスの設定。
 *
 * QML へは context property `audioSettings` として公開する。設定は他の設定と同じ
 * QSettings(IniFormat, UserScope, "OpenCruise"/"OpenCruise")に保存する。
 *
 * 音声は 3 つのグループに分ける:
 *  - マップ音声  : Android Auto のガイダンス音声(AudioPlayer の kind 2)
 *  - 音楽音声    : Android Auto のメディア音声(kind 1)
 *  - システム    : アプリの操作音・起動音(SystemSound)と、Android Auto のシステム音(kind 0)
 *
 * これとは別に、Android Auto の音声入力に使うマイクの設定(使用する/しない、入力元デバイス)も持つ。
 *
 * ALSA で直接鳴らすビルド(OPENCRUISE_WITH_ALSA。Linux で libasound があるとき)では、出力先・入力元の一覧は ALSA の機器
 * (サウンドカードの PCM ごと。「システム既定」は ALSA の default)になる。PulseAudio / PipeWire を通さず機器を開く(占有する)が、
 * アプリ内の音(マップ・音楽・システム・効果音)は AlsaAudio で混ぜるので、同じ機器を選んでも同時に鳴り、別の機器にも分けられる。
 * 選んだ機器は ALSA の機器名で保存する(audio/<グループ>Alsa、audio/micAlsa)。抜き差しは /proc/asound を見て一覧を読み直す。
 *
 * 「システム既定」は、OS 側の opencruise-hwsetup(scripts/hwsetup)が調べたスピーカー・ヘッドホン・マイクがあれば、それを使う(「自動」と出す)。
 * ALSA の default はカード 0 の 0 番なので、Chromebook(スピーカーが 5 番など)や、HDMI が先に来る PC では、鳴らないことがあるため。
 * スピーカーとヘッドホンが別々の PCM の機種では、ヘッドホンの差し込みに合わせて出力先を切り替える。
 */
#pragma once

#include <QAudioDevice>
#include <QByteArray>
#include <QList>
#include <QMediaDevices>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QTimer>

namespace opencruise {

/**
 * @brief 音量と出力先の設定モデル。UI スレッド専用。
 */
class AudioSettings : public QObject {
    Q_OBJECT
    /** マスター音量(0..100)。3 グループすべての出力に掛かる共通の倍率。各グループの個別音量は変わらない */
    Q_PROPERTY(int masterVolume READ masterVolume WRITE setMasterVolume NOTIFY masterVolumeChanged)
    /** マップ音声の音量(0..100) */
    Q_PROPERTY(int mapVolume READ mapVolume WRITE setMapVolume NOTIFY volumesChanged)
    /** 音楽音声の音量(0..100) */
    Q_PROPERTY(int musicVolume READ musicVolume WRITE setMusicVolume NOTIFY volumesChanged)
    /** システム音量(0..100) */
    Q_PROPERTY(int systemVolume READ systemVolume WRITE setSystemVolume NOTIFY volumesChanged)
    /** マップ音声の出力先(outputNames の番号。0 = システム既定) */
    Q_PROPERTY(int mapDeviceIndex READ mapDeviceIndex WRITE setMapDeviceIndex NOTIFY devicesChanged)
    /** 音楽音声の出力先(outputNames の番号。0 = システム既定) */
    Q_PROPERTY(int musicDeviceIndex READ musicDeviceIndex WRITE setMusicDeviceIndex NOTIFY devicesChanged)
    /** システム音の出力先(outputNames の番号。0 = システム既定) */
    Q_PROPERTY(int systemDeviceIndex READ systemDeviceIndex WRITE setSystemDeviceIndex NOTIFY devicesChanged)
    /** 選択できる出力先の表示名。先頭は常に「システム既定」。接続の増減に追従する */
    Q_PROPERTY(QStringList outputNames READ outputNames NOTIFY outputsChanged)
    /** マイクを使うか。オフの間は、Android Auto から要求されても録音も送信もしない */
    Q_PROPERTY(bool micEnabled READ micEnabled WRITE setMicEnabled NOTIFY micChanged)
    /** マイクの入力元(inputNames の番号。0 = システム既定) */
    Q_PROPERTY(int micDeviceIndex READ micDeviceIndex WRITE setMicDeviceIndex NOTIFY micChanged)
    /** 選択できる入力元の表示名。先頭は常に「システム既定」。接続の増減に追従する */
    Q_PROPERTY(QStringList inputNames READ inputNames NOTIFY inputsChanged)
    /** 内蔵の音の出口: 0 = 変えない(システムのまま。既定) / 1 = 挿したら切り替え / 2 = スピーカーだけ / 3 = ヘッドホンだけ / 4 = 両方。
     *  スピーカーとヘッドホンが同じ出力の機器で、ミキサーのスイッチを切り替える(alsa::applyOutputRoute)。保存する */
    Q_PROPERTY(int outputRoute READ outputRoute WRITE setOutputRoute NOTIFY outputRouteChanged)
    /** 出口を切り替えられる機器があるか / その名前 / ヘッドホンの差し込み(-1 = 分からない / 0 / 1) / 今のスピーカー・ヘッドホン */
    Q_PROPERTY(bool outputRouteAvailable READ outputRouteAvailable NOTIFY outputRouteStateChanged)
    Q_PROPERTY(QString outputRouteCards READ outputRouteCards NOTIFY outputRouteStateChanged)
    Q_PROPERTY(int headphonePlugged READ headphonePlugged NOTIFY outputRouteStateChanged)
    Q_PROPERTY(bool speakerOn READ speakerOn NOTIFY outputRouteStateChanged)
    Q_PROPERTY(bool headphoneOn READ headphoneOn NOTIFY outputRouteStateChanged)
    /** ALSA の機器へ直接出しているか(設定画面の説明の切り替え用) */
    Q_PROPERTY(bool alsaDirect READ usesAlsa CONSTANT)

public:
    enum Group { Map = 0, Music = 1, System = 2, GroupCount = 3 };
    Q_ENUM(Group)

    explicit AudioSettings(QObject *parent = nullptr);

    /** @brief AudioPlayer のチャネル番号(0=System / 1=Media / 2=Guidance)が属するグループ。 */
    static Group groupForKind(int kind);

    int volume(Group group) const { return volumes_[group]; }
    /**
     * @brief 再生器へ渡す最終の音量(0.0..1.0)= 個別音量の係数 × マスター音量の係数。
     *        スライダーの値(0..100)を 2 乗して、聞こえ方に近い変化にする(個別・マスターそれぞれに同じ曲線)。
     *        再生器はこの値だけを設定すること(マスターを別に掛けると二重になる)。
     */
    double gain(Group group) const;
    /** @brief マスターを含まない、そのグループ単体の係数(0.0..1.0)。表示や確認用。再生器には gain() を使う。 */
    double individualGain(Group group) const;
    /** @brief マスター音量の係数(0.0..1.0)。 */
    double masterGain() const;

    int masterVolume() const { return masterVolume_; }
    /** @brief マスター音量を 0..100 に丸めて変更して保存する。個別音量は変えない。 */
    void setMasterVolume(int volume);
    /** @brief マスター音量を delta だけ増減する(0..100 に丸める)。ショートカット用。 */
    Q_INVOKABLE void adjustMasterVolume(int delta);
    /** @brief 音量を 0..100 に丸めて変更して保存する。 */
    void setVolume(Group group, int volume);

    int mapVolume() const { return volume(Map); }
    int musicVolume() const { return volume(Music); }
    int systemVolume() const { return volume(System); }
    void setMapVolume(int v) { setVolume(Map, v); }
    void setMusicVolume(int v) { setVolume(Music, v); }
    void setSystemVolume(int v) { setVolume(System, v); }

    /** @brief 出力先の番号(0 = システム既定)。保存された機器が接続されていない間は 0 を返す。 */
    int deviceIndex(Group group) const;
    /** @brief 出力先を番号で選んで保存する。範囲外は無視する。 */
    void setDeviceIndex(Group group, int index);
    /** @brief 実際に使う出力デバイス。未選択・未接続ならシステム既定のデバイス。 */
    QAudioDevice device(Group group) const;

    int mapDeviceIndex() const { return deviceIndex(Map); }
    int musicDeviceIndex() const { return deviceIndex(Music); }
    int systemDeviceIndex() const { return deviceIndex(System); }
    void setMapDeviceIndex(int i) { setDeviceIndex(Map, i); }
    void setMusicDeviceIndex(int i) { setDeviceIndex(Music, i); }
    void setSystemDeviceIndex(int i) { setDeviceIndex(System, i); }

    QStringList outputNames() const { return outputNames_; }

    bool micEnabled() const { return micEnabled_; }
    /** @brief マイクの使用可否を変更して保存する。 */
    void setMicEnabled(bool enabled);
    /** @brief マイクの入力元の番号(0 = システム既定)。保存された機器が接続されていない間は 0 を返す。 */
    int micDeviceIndex() const;
    /** @brief マイクの入力元を番号で選んで保存する。範囲外は無視する。 */
    void setMicDeviceIndex(int index);
    /** @brief 実際に使う入力デバイス。未選択・未接続ならシステム既定のデバイス。 */
    QAudioDevice micDevice() const;
    /** @brief ALSA で鳴らすときの出力先の機器名(未選択・未接続なら "default")。 */
    QString alsaDevice(Group group) const;
    /** @brief ALSA で録るときの入力元の機器名(未選択・未接続なら "default")。 */
    QString alsaMicDevice() const;
    /** @brief ALSA で直接鳴らすビルドか。 */
    static bool usesAlsa();
    QStringList inputNames() const { return inputNames_; }

    int outputRoute() const { return outputRoute_; }
    void setOutputRoute(int mode);
    bool outputRouteAvailable() const { return routeAvailable_; }
    QString outputRouteCards() const { return routeCards_; }
    int headphonePlugged() const { return headphonePlugged_; }
    bool speakerOn() const { return speakerOn_; }
    bool headphoneOn() const { return headphoneOn_; }

signals:
    void volumesChanged();
    /** @brief マスター音量が変わった。 */
    void masterVolumeChanged();
    void devicesChanged();
    void outputsChanged();
    /** @brief あるグループの音量が変わった(再生中の出力へ反映するため)。 */
    void volumeChangedFor(int group);
    /** @brief あるグループの実際の出力デバイスが変わった(再生中の出力を作り直すため)。 */
    void deviceChangedFor(int group);
    /** @brief マイクの使用可否・入力元の選択、または選択が指す実際のデバイスが変わった。 */
    void micChanged();
    /** @brief 入力デバイスの一覧が変わった。 */
    void inputsChanged();
    void outputRouteChanged();
    void outputRouteStateChanged();

private:
    /** @brief 出力デバイスの一覧を取り直す。変化があれば通知する。 */
    void refreshOutputs();
    /** @brief 入力デバイスの一覧を取り直し、変化を通知する。 */
    void refreshInputs();
    /** @brief グループの設定が指している機器の id(未選択・未接続ならシステム既定の id)。 */
    QByteArray resolvedId(Group group) const;

    int volumes_[GroupCount] = {100, 100, 100};
    int masterVolume_ = 100; ///< マスター音量(0..100)。個別音量とは別に保持する
    QByteArray selectedIds_[GroupCount]; ///< 選択した機器の id。空ならシステム既定
    QList<QAudioDevice> outputs_;
    QStringList outputNames_;
    bool micEnabled_ = true;
    QByteArray selectedMicId_; ///< 選択したマイクの id。空ならシステム既定
    QList<QAudioDevice> inputs_;
    QStringList inputNames_;
    QMediaDevices mediaDevices_;
    // ALSA(OPENCRUISE_WITH_ALSA のとき)
    void refreshAlsa();
    QStringList alsaOutputIds_;          ///< outputNames_ の 2 番目以降に当たる ALSA の機器名
    QStringList alsaInputIds_;
    QString alsaSelected_[GroupCount];   ///< 選んだ ALSA の機器名。空ならシステム既定(default)
    QString alsaMicSelected_;
    QTimer cardWatch_;                   ///< サウンドカードの抜き差しを見る
    /** @brief 調べた機器(opencruise-hwsetup の結果): スピーカー・ヘッドホン・マイク。 */
    static QStringList readHardware();
    /** @brief 出力先を選んでいないときの機器(調べたスピーカーかヘッドホン。無ければ "default")。 */
    QString autoOutput() const;
    /** @brief スピーカーとヘッドホンが別々の PCM か。 */
    bool splitOutputs() const { return !hwSpeaker_.isEmpty() && !hwHeadphones_.isEmpty() && hwSpeaker_ != hwHeadphones_; }
    QString hwSpeaker_, hwHeadphones_, hwMic_;   ///< 調べた機器の ALSA の機器名(無ければ空)
    int autoPlugged_ = -1;                       ///< splitOutputs のときの、ヘッドホンの差し込み
    QString autoAnnounced_;                      ///< 最後に知らせた autoOutput()
    /** @brief autoOutput() が変わっていたら、出力先を選んでいないグループに知らせる。 */
    void announceAutoOutput();
    /** @brief 内蔵の音の出口を今の設定に合わせ、状態を読み直す(ALSA のときだけ)。 */
    void applyRoute();
    int outputRoute_ = 0;
    bool routeAvailable_ = false;
    QString routeCards_;
    int headphonePlugged_ = -1;
    bool speakerOn_ = false;
    bool headphoneOn_ = false;
    QTimer jackWatch_;                   ///< 「挿したら切り替え」のとき、ヘッドホンの差し込みを見る
    QString cardSignature_;
};

} // namespace opencruise
