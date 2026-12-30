/**
 * @file SystemSound.h
 * @brief アプリのシステム音声(操作音・起動音)を鳴らす。鳴らす音は、フォルダ分けされた WAV(起動音は MP3 も)から選べる。
 *
 * 効果音の種類(カテゴリ)ごとにフォルダを分け、その中の WAV を設定「サウンド」の一覧から選ぶ。
 *   同梱フォルダ   : <実行ファイルの場所>/sounds/<カテゴリ>/        (ビルド時に app/resources/sounds からコピー)
 *                    <実行ファイルの場所>/../share/opencruise/sounds/<カテゴリ>/  (インストール時)
 *   ユーザーフォルダ: ~/.local/share/OpenCruise/sounds/<カテゴリ>/  (起動時に作る。ここへ WAV を置くと一覧に出る)
 *   カテゴリ: click(操作音) / start(起動音) / alert(警告音: メーターのしきい値超えのビープ。鳴らすのは WarningAlarm だけ) /
 *             caution(注意音: メーターが注意値を超えたときに 1 回だけ鳴らす。鳴らすのは WarningAlarm だけ)
 * 選んだ音は QSettings(sound/<カテゴリ>)に保存する。既定は同梱の Click.wav / Beep.wav / Caution.wav と、起動音は「オープニング」で、
 * 同梱フォルダが見つからないときはリソースに埋め込んだ同じ音で鳴らす。「なし」を選ぶと鳴らさない。
 * 起動音の「オープニング」(id: opening)は、起動時のオープニング(OpeningMovie.qml)の動きに合わせた音。同梱フォルダの
 * opening/ の Opening.wav / OpeningShort.wav を、オープニングの長さの設定(setOpeningShort)に合わせて使う。
 * 再生は QSoundEffect なので、操作音・警告音に使えるのは WAV だけ(すぐ鳴らす・繰り返すため)。
 * 起動音だけは MP3 も選べる(MP3 を選んだときは QMediaPlayer で鳴らす。鳴り始めまで少し時間がかかってもよいため)。
 * 試聴も、MP3 なら QMediaPlayer で鳴らす。
 * 警告音(alert)・注意音(caution)は WAV のほかに「電子音(合成音)」を選べる。波形・高さ(2 音目で交互にも)・回数・長さ・
 * フェード・音量を設定でき、その設定から WAV をキャッシュフォルダに作って鳴らす(設定を変えるたびに作り直す)。
 * 設定は警告音(synth)と注意音(cautionSynth)で別々に持つ(保存先: sound/synth/ と sound/cautionSynth/)。
 *
 * 1 クール(音をひとまとまり鳴らす単位)の作り方:
 *   回数(count)    1 クールに同じ音を何回鳴らすか。電子音は「音の数」(pulses)、WAV は同じファイルを回数ぶん並べる。
 *   間(gapMs)      回数の間にあける無音[ms]。
 *   どの種類(操作音・起動音・警告音・注意音)にも、既定の回数・間を決められる(設定 > 音 > 効果音)。
 *   警告・注意のルールは、これを「ルールのプロファイル」(playCue / alertProfile の profile)で上書きできる:
 *     { category: "alert" | "caution"(どちらの音の一覧から選ぶか), sound: 音の id(空 = 設定どおり),
 *       synth: 電子音の上書き({ waveform, frequency, frequency2, pulseMs, fadeMs, volume, pulses, gapMs }。無い項目は設定どおり),
 *       count / gapMs: 1 クールの回数・間(無い項目は設定どおり),
 *       loop: "interval"(間をあけて繰り返す)/ "continuous"(途切れずにずっと)(空 = 設定どおり), intervalMs: 繰り返す間(空/0 = 設定どおり) }
 *   WAV を回数ぶん並べた音と電子音は、鳴らす前に WAV を作ってキャッシュフォルダに置く(同じ内容は作り直さない)。
 *   WAV でも MP3 でも、並べられない形式(PCM 以外)は、回数ぶん繰り返すだけ(間は入らない)。
 *
 * 警告・注意が重なったときの音(音は常に 1 つ。重ならない):
 *   - 続けて鳴らす音が鳴っている間は、1 クールだけの注意音(playCue caution)は見送る。警告の 1 クールが鳴っている間も見送る
 *   - 警告が鳴り始めたら、鳴っている注意音は止める
 *   - 続けて鳴らす「警告」の音が鳴っている間の警告の 1 クール(playCue alert)は、すでに鳴っているので見送る
 *   - 続けて鳴らす「注意」の音が鳴っているときの警告の 1 クールは、割り込ませて鳴らし、鳴り終わったら注意の音へ戻す
 *   どの音を続けて鳴らすか(alertProfile)は、WarningAlarm が「警告 > 注意、同じ段階なら新しいもの」で決める
 *
 * 続けて鳴らす警告(alertActive)は SystemSound が受け持つ。alertProfile の loop が
 *   "interval": 1 クール鳴らし、鳴り終わってから intervalMs あけて、また 1 クール(警告がある間くり返す)
 *   "continuous": 警告がある間、1 クールを途切れずにループ再生し続ける。電子音はつなぎ目で途切れないよう、
 *                 末尾の無音を付けず、1 音の長さを波の周期に合わせる。
 *
 * 再生器(QSoundEffect)は専用のスレッドで動かす。鳴らし始め・止めるときに音の出力先(PulseAudio / PipeWire)との
 * やり取りを待つため、画面のスレッドで鳴らすと、その間だけ画面が止まる(警告・注意になった瞬間など)。
 * 再生器への操作はすべて onAudio() でそのスレッドへ渡す(順番はそのまま)。読み込み待ちの印(*Pending_)も
 * そのスレッドでだけ読み書きする。
 * 音量と出力先は AudioSettings の「システム」の設定に従い、設定が変わると再生器へ反映する。
 * 操作音(click)は、パネルに指が 1 本触れた時点で 1 回だけ鳴らす。すべての指が離れるまでは「鳴らし済み」の
 * 状態(ラッチ)を保ち、指を足しても・動かしても・ボタンをまたいでも再度は鳴らさない。
 * 触れた/離れたはアプリ全体のイベントフィルタで検知する(QML 側で呼ぶ必要はない)。
 * QML へは context property `systemSound` として公開する。
 *   systemSound.play("click")  操作音
 *   systemSound.play("start")  起動音
 *   systemSound.play("alert")  警告音(設定どおりの 1 クール)
 *   systemSound.play("caution") 注意音(設定どおりの 1 クール。続けて呼ばれても kCautionMinIntervalMs の間は鳴らし直さない)
 *   systemSound.playCue("alert" / "caution", profile)  ルールのプロファイルで 1 クール鳴らす(WarningAlarm の合図を Main.qml が受ける)
 *   systemSound.soundOptions("click") / selectedSound / setSelectedSound / preview / rescan  設定画面用
 */
#pragma once

#include <QAudioOutput>
#include <QElapsedTimer>
#include <QEvent>
#include <QHash>
#include <QMediaPlayer>
#include <QObject>
#include <QPointer>
#include <QSoundEffect>
#ifdef OPENCRUISE_WITH_ALSA
#include "AlsaSoundEffect.h"
#endif
#include <QString>
#include <QThread>
#include <QTimer>
#include <QStringList>
#include <QUrl>
#include <QVariant>
#include <QVariantList>
#include <QVariantMap>

namespace opencruise {

// 効果音の再生器。ALSA で直接鳴らすビルドでは AlsaSoundEffect(アプリ内で混ぜて、選んだ ALSA の機器へ出す)、
// それ以外は QSoundEffect(Qt の音声出力)
#ifdef OPENCRUISE_WITH_ALSA
using SoundEffect = AlsaSoundEffect;
#else
using SoundEffect = QSoundEffect;
#endif

class AudioSettings;

/**
 * @brief 操作音・起動音の再生窓口。UI スレッド専用。
 */
class SystemSound : public QObject {
    Q_OBJECT
    /// 一覧や選択が変わるたびに増える(QML の束縛が soundOptions などを読み直すため)
    Q_PROPERTY(int revision READ revision NOTIFY soundsChanged)
    /// ユーザーフォルダ(WAV を置く場所)
    Q_PROPERTY(QString userSoundDirectory READ userSoundDirectory CONSTANT)
    /// 見つかった同梱フォルダ(無ければ空)
    Q_PROPERTY(QString builtinSoundDirectory READ builtinSoundDirectory NOTIFY soundsChanged)
    /**
     * 警告音の合成音の設定:
     *   waveform 0=サイン 1=矩形 2=三角 3=のこぎり / frequency 1 音目の高さ[Hz] / frequency2 2 音目の高さ[Hz](0 = 1 音目と同じ。
     *   違う高さにすると 1 音ごとに交互に鳴らす) / pulses 1 回に鳴らす音の数 / pulseMs 1 音の長さ[ms] / gapMs 音と音の間[ms] /
     *   fadeMs 1 音の立ち上がり・消え際[ms] / volume 合成音の音量[%](システムの音量にさらに掛ける)
     */
    Q_PROPERTY(QVariantMap synth READ synth NOTIFY synthChanged)
    /// 合成音 1 回分の長さ[ms]
    Q_PROPERTY(int synthLengthMs READ synthLengthMs NOTIFY synthChanged)
    /// 注意音の電子音の設定(項目は synth と同じ。既定は控えめな 1 音)と、1 回分の長さ[ms]
    Q_PROPERTY(QVariantMap cautionSynth READ cautionSynth NOTIFY synthChanged)
    Q_PROPERTY(int cautionSynthLengthMs READ cautionSynthLengthMs NOTIFY synthChanged)
    /// 続けて鳴らす警告の、既定の「繰り返す間」[ms](鳴り終わってから次に鳴らし始めるまで)。プロファイルの intervalMs が無いときに使う
    Q_PROPERTY(int alertInterval READ alertInterval WRITE setAlertInterval NOTIFY synthChanged)
    /// 続けて鳴らす警告の、既定の鳴らし方。false: 間をあけて繰り返す / true: ずっと鳴らし続ける。プロファイルの loop が無いときに使う(保存する)
    Q_PROPERTY(bool alertContinuous READ alertContinuous WRITE setAlertContinuous NOTIFY synthChanged)
    /// 続けて鳴らす警告がある(鳴らす)か。true の間、alertProfile の鳴らし方で鳴らし続ける(Main.qml が WarningAlarm から流し込む)
    Q_PROPERTY(bool alertActive READ alertActive WRITE setAlertActive NOTIFY alertActiveChanged)
    /**
     * 今続けて鳴らす警告の音のプロファイル(項目はファイル先頭の説明のとおり。空 = すべて設定どおりの警告音)。
     * 警告・注意のルールごとに、音・電子音・回数・間・鳴らし方を変えられる。
     * 鳴らす元(WarningAlarm)が、いちばん新しい警告のプロファイルを流し込む(Main.qml)。保存はしない(ルール側が持つ)。
     */
    Q_PROPERTY(QVariantMap alertProfile READ alertProfile WRITE setAlertProfile NOTIFY alertProfileChanged)

public:
    /**
     * @param settings 音量・出力先の設定(所有しない。アプリ終了まで有効なこと)
     * @param parent 親オブジェクト
     */
    explicit SystemSound(AudioSettings *settings, QObject *parent = nullptr);
    /** @brief 再生器を再生用のスレッドで片付けてから、スレッドを止める。 */
    ~SystemSound() override;

    /**
     * @brief 名前の音を鳴らす。未知の名前は無視する。操作音は連打時に間引く。
     * @param name "click"(操作音)/ "start"(起動音)/ "alert"(警告音)/ "caution"(注意音)
     */
    Q_INVOKABLE void play(const QString &name);

    /** @brief オープニングを飛ばしたとき、起動音が「オープニング」なら止める(ほかの起動音は、最後まで鳴らす)。 */
    Q_INVOKABLE void stopOpening();
    /** @brief オープニングの長さ(設定)に合わせて、起動音「オープニング」の音を切り替える。 */
    void setOpeningShort(bool on);

    /**
     * @brief カテゴリで選べる音の一覧。先頭は「なし」。
     * @param category "click" / "start" / "alert"
     * @return { id, name, folder } の配列。folder は "同梱" / "ユーザー" / ""(なし)
     */
    Q_INVOKABLE QVariantList soundOptions(const QString &category) const;

    /** @brief カテゴリで選んでいる音の id("none" / "builtin:<ファイル名>" / "user:<ファイル名>")。 */
    Q_INVOKABLE QString selectedSound(const QString &category) const;

    /** @brief カテゴリの音を選んで保存し、次から鳴らす音を切り替える。 */
    Q_INVOKABLE void setSelectedSound(const QString &category, const QString &id);

    /** @brief id の音を 1 回鳴らす(一覧で選んだときの試聴)。 */
    Q_INVOKABLE void preview(const QString &category, const QString &id);

    /** @brief 合成音の設定を 1 つ変える(範囲に丸めて保存し、音を作り直す)。key は synth の項目名。 */
    Q_INVOKABLE void setSynthValue(const QString &key, const QVariant &value);
    /**
     * @brief 合成音の設定をまとめて切り替える(繰り返す間隔も変える)。
     * @param name "pipi"(ピピッ)/ "pii"(ピー)/ "pipo"(ピポピポ)/ "fast"(速い連打)/ "chime"(チャイム)/
     *             "continuous"(警告中ずっと「ピーー」と鳴り続ける。鳴らし方も「ずっと鳴らす」にする)/
     *             "continuousPipo"(警告中ずっと「ピポピポ」と鳴り続ける)
     */
    Q_INVOKABLE void applySynthPreset(const QString &name);
    /** @brief 今の合成音を 1 回鳴らす(設定画面の試聴)。 */
    Q_INVOKABLE void previewSynth();

    /**
     * @brief カテゴリ("alert" / "caution")を指定して、合成音を操作する(設定画面で警告音・注意音を同じ部品で扱うため)。
     *        setSynthValue / applySynthPreset / previewSynth は "alert" 用の同じ操作。
     * @param name 警告音は applySynthPreset と同じ。注意音は "pi"(ピッ)/ "pipi"(ピピッ)/ "pon"(ポーン)/
     *             "up"(上がる 2 音)/ "chime"(下がる 2 音)
     */
    Q_INVOKABLE void setSynthValueFor(const QString &category, const QString &key, const QVariant &value);
    Q_INVOKABLE void applySynthPresetFor(const QString &category, const QString &name);
    Q_INVOKABLE void previewSynthFor(const QString &category);

    QVariantMap synth() const { return synth_; }
    int synthLengthMs() const;
    QVariantMap cautionSynth() const { return cautionSynth_; }
    int cautionSynthLengthMs() const;
    int alertInterval() const { return alertInterval_; }
    void setAlertInterval(int ms);
    bool alertContinuous() const { return alertContinuous_; }
    void setAlertContinuous(bool on);
    bool alertActive() const { return alertActive_; }
    void setAlertActive(bool on);
    QVariantMap alertProfile() const { return alertProfile_; }
    void setAlertProfile(const QVariantMap &profile);

    /**
     * @brief プロファイルの音を 1 クールだけ鳴らす(「出たとき」「アプリ開始時」のルール用)。
     * 警告(alert)は、続けて鳴らす警告(alertActive)が鳴っている間は何もしない(そちらに任せる)。
     * 注意(caution)は、play("caution") と同じ間引き(続けて呼ばれたときに前の音を切らない)。
     * @param category "alert"(警告音)/ "caution"(注意音)。どちらの音の一覧・既定の設定を使うか
     * @param profile ファイル先頭の説明のプロファイル(空 = 設定どおり)
     */
    Q_INVOKABLE void playCue(const QString &category, const QVariantMap &profile);

    /** @brief プロファイルの音を、試聴として 1 クール鳴らす(ずっと鳴らす指定でも 1 クールだけ)。 */
    Q_INVOKABLE void previewCue(const QString &category, const QVariantMap &profile);

    /**
     * @brief プロファイルを、設定画面に出す値へ解決する(設定どおりの項目は今の設定で埋める)。
     * @return { sound(id), synth(電子音の設定), isSynth, count, gapMs, loop("interval" / "continuous"), intervalMs, durationMs(1 クールの長さ) }
     *         count / gapMs は電子音なら「音の数」「音と音の間」、WAV なら「回数」「回数の間」
     */
    Q_INVOKABLE QVariantMap resolvedCue(const QString &category, const QVariantMap &profile);

    /** @brief カテゴリの既定の 1 クールの回数・間(WAV の分。電子音は synth の pulses / gapMs)。 */
    Q_INVOKABLE int soundCount(const QString &category) const;
    Q_INVOKABLE void setSoundCount(const QString &category, int count);
    Q_INVOKABLE int soundGapMs(const QString &category) const;
    Q_INVOKABLE void setSoundGapMs(const QString &category, int ms);

    /** @brief フォルダを読み直す(ユーザーフォルダへ WAV を足したとき)。 */
    Q_INVOKABLE void rescan();

    int revision() const { return revision_; }
    QString userSoundDirectory() const;
    QString builtinSoundDirectory() const;

signals:
    /** @brief 一覧または選択が変わったとき。 */
    void soundsChanged();
    /** @brief 合成音の設定・繰り返す間隔が変わったとき。 */
    void synthChanged();
    void alertActiveChanged();
    void alertProfileChanged();

protected:
    /** @brief パネルへの触れ/離れを監視し、触れた瞬間に 1 回だけ操作音を鳴らす。常に false(イベントは消費しない)。 */
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    /** @brief 設定の音量・出力先を、すべての再生器へ反映する。 */
    void applySettings();
    /** @brief 再生器の読み込み完了・失敗の通知をつなぐ。読み込み中に play() されたときは、読み込み完了後に鳴らす。 */
    void setupEffect(SoundEffect *effect, bool &pending);
    /** @brief 再生する。読み込み中なら完了後に回し、読み込みに失敗していれば何もしない(再生用のスレッドで呼ぶ)。 */
    void playEffect(SoundEffect *effect, bool &pending);
    /** @brief 再生用のスレッドで f を実行する(呼んだ順に実行される。待たない)。 */
    template <typename F> void onAudio(F &&f) { QMetaObject::invokeMethod(audioContext_, std::forward<F>(f), Qt::QueuedConnection); }
    /** @brief カテゴリの再生器・読み込み待ち・「なし」の状態(未知のカテゴリは操作音の分を返す) */
    SoundEffect *effectOf(const QString &category);
    bool &pendingOf(const QString &category);
    bool &mutedOf(const QString &category);
    /** @brief カテゴリの選択に従って再生器へ音を読み込む(「なし」なら空にする)。ルール別の音があれば、そちらを読み込む。 */
    void loadCategory(const QString &category);
    /** @brief 再生器(チャンネル)に今読み込む音のプロファイル。警告は 1 クールだけ鳴らす分(shotProfile_)か続けて鳴らす分(alertProfile_)、注意は cautionProfile_、ほかは空。 */
    QVariantMap profileOf(const QString &category) const;
    /** @brief 警告の再生器に読み込む音を引くカテゴリ("alert" / "caution")。1 クールだけ鳴らす分は常に "alert"、続けて鳴らす分は alertProfile の category。 */
    QString soundCategoryOf(const QString &channel) const;
    /** @brief id を再生する URL にする。見つからなければ空(既定の音だけはリソースの音を返す)。 */
    QUrl urlFor(const QString &category, const QString &id) const;
    /** @brief 保存した合成音の設定と、カテゴリごとの回数・間を読む(無い項目は既定値)。 */
    void loadSynth();

    /// 1 クール分の音(再生する URL と長さ)。url が空なら「なし」(鳴らさない)
    struct Cue {
        QUrl url;
        int durationMs = 0; ///< 1 クールの長さ[ms](わからなければ 0)
        int loops = 1;      ///< 再生器の繰り返し回数。回数ぶんの WAV を作れない形式のときだけ 1 より大きい(間は入らない)
    };
    /// 電子音の設定(カテゴリの設定に、プロファイルの synth・count・gapMs を重ねたもの。範囲に丸める)
    QVariantMap synthParamsFor(const QString &category, const QVariantMap &profile) const;
    /**
     * @brief プロファイルの 1 クール分の音を用意する。電子音と、回数ぶん並べる WAV は、WAV を作ってキャッシュする。
     * @param seamless ループ再生するか(電子音はつなぎ目で途切れないよう末尾の無音を付けない)
     */
    Cue cueFor(const QString &category, const QVariantMap &profile, bool seamless);
    /** @brief cueCache_ を作った順に数え、多くなったら古い WAV を消す(いま読み込んでいる・試聴中のものは消さない)。 */
    void trimCueCache();
    /** @brief 続けて鳴らす警告の、鳴らし方("continuous" / "interval")と繰り返す間[ms](プロファイルに無ければ既定の設定)。 */
    bool alertLoopContinuous() const;
    int alertLoopIntervalMs() const;
    /** @brief 続けて鳴らす警告を、alertActive・alertProfile に合わせて始める・止める・鳴らし直す。 */
    void updateAlertLoop();
    /** @brief 続けて鳴らす警告を止める(ループ・繰り返しの待ちを止める)。 */
    void stopAlertLoop();
    /** @brief 設定が変わった種類の再生器を読み込み直す(続けて鳴らしている警告が同じ一覧の音なら、鳴らし直す)。 */
    void refreshChannels(const QString &category);
    /** @brief 続けて鳴らす警告の音を読み込み直し(プロファイルが変わった)、鳴っていれば新しい音で鳴らし直す。 */
    void reloadAlert();
    /** @brief 続けて鳴らす警告を 1 クール鳴らし、「間をあけて繰り返す」なら次の 1 クールを待つ。 */
    void playAlertCool();
    /** @brief フォルダ内の、カテゴリで使える音のファイル名(名前順)。起動音は WAV と MP3、ほかは WAV だけ。 */
    static QStringList soundFiles(const QString &directory, const QString &category);
    /** @brief カテゴリで MP3 を使えるか(起動音だけ)。 */
    static bool allowsMp3(const QString &category);
    /** @brief QSoundEffect では鳴らせない形式(MP3)か。 */
    static bool isMp3(const QUrl &url);
    /** @brief QMediaPlayer の再生器を用意する(読み込み失敗をログに出す)。 */
    void setupPlayer(QMediaPlayer &player, QAudioOutput &output);

    QPointer<AudioSettings> settings_;
    // 再生器は再生用のスレッド(audioThread_)で動かす。audioContext_ が親で、どれも audioContext_ と一緒にそのスレッドにいる
    QThread audioThread_;
    QObject *audioContext_ = nullptr;
    SoundEffect *click_ = nullptr;
    SoundEffect *start_ = nullptr;
    SoundEffect *alert_ = nullptr;
    SoundEffect *caution_ = nullptr;
    SoundEffect *preview_ = nullptr;
    // MP3 の起動音・試聴用(QSoundEffect は WAV しか鳴らせないため)
    QAudioOutput startOutput_;
    QMediaPlayer startPlayer_;
    QAudioOutput previewOutput_;
    QMediaPlayer previewPlayer_;
    bool startUsesPlayer_ = false; ///< 起動音に MP3 を選んでいる(startPlayer_ で鳴らす)
    bool clickPending_ = false;
    bool startPending_ = false;
    bool alertPending_ = false;
    bool cautionPending_ = false;
    bool previewPending_ = false;
    bool clickMuted_ = false;  ///< 操作音に「なし」を選んでいる
    bool startMuted_ = false;  ///< 起動音に「なし」を選んでいる
    bool openingShort_ = false;    ///< 起動音「オープニング」に、短めの音を使う
    bool alertMuted_ = false;  ///< 警告音に「なし」を選んでいる
    bool cautionMuted_ = false; ///< 注意音に「なし」を選んでいる
    QElapsedTimer sinceAlertShot_; ///< 前に警告の 1 クールを鳴らしてから(鳴っている間は注意の 1 クールを重ねない)
    int lastShotCueMs_ = 0;      ///< その 1 クールの長さ[ms]
    QElapsedTimer sinceCaution_; ///< 前に注意音を鳴らしてから(いくつものメーターが同時に注意になっても 1 回だけ鳴らす)
    QElapsedTimer sinceClick_;
    int revision_ = 0;

    QVariantMap synth_;
    int alertInterval_ = 1400;
    bool alertContinuous_ = false;
    bool alertActive_ = false;
    bool alertLooping_ = false; ///< 「ずっと鳴らす」でループ再生している
    QVariantMap alertProfile_;  ///< 続けて鳴らす警告の音のプロファイル(空 = 設定どおり)
    bool alertDirty_ = true;    ///< 警告の再生器の音が、今の alertProfile_ と合っていない(次に鳴らし始めるとき読み込み直す)
    bool alertCycling_ = false; ///< 「間をあけて繰り返す」で鳴らしている(次の 1 クールを alertTimer_ で待つ)
    QTimer alertTimer_;         ///< 続けて鳴らす警告の、次の 1 クールまでの待ち(UI スレッド)
    int alertCueMs_ = 0;        ///< 警告の再生器に読み込んでいる音の 1 クールの長さ[ms]
    int alertCueLoops_ = 1;     ///< 警告の再生器に読み込んでいる音の繰り返し回数(ループ再生を止めたあと、この値へ戻す)
    bool alertShotActive_ = false; ///< playCue で 1 クールだけ鳴らす警告の音を読み込んでいる(続けて鳴らす警告が来たら alertProfile_ の音へ戻す)
    QVariantMap shotProfile_;   ///< playCue("alert") で鳴らした音のプロファイル
    QVariantMap cautionProfile_;///< 前に鳴らした注意音のプロファイル
    QVariantMap cautionSynth_;  ///< 注意音の合成音の設定
    struct CueSetting {
        int count = 1;     ///< 1 クールの回数
        int gapMs = 200;   ///< 回数の間[ms]
    };
    QHash<QString, CueSetting> cueSettings_; ///< カテゴリごとの既定の回数・間(WAV の分。電子音は synth の pulses / gapMs を使う)
    QHash<QString, Cue> cueCache_;           ///< 作った 1 クール分の音(キー = 音の種類・設定)
    QStringList cueOrder_;                   ///< cueCache_ のキーを作った順に並べたもの(古いものから消す)
    QHash<QString, QUrl> loadedUrl_;         ///< 再生器ごと(click / start / alert / caution)に読み込んでいる URL(消さないための控え)
    QUrl previewUrl_;                        ///< 試聴に読み込んでいる URL

    /** @brief 指/マウスの押下状態からラッチを更新する。押下が始まった瞬間だけ操作音を鳴らし、全部離れたら解除する。 */
    void updateTouchLatch();
    bool touchDown_ = false; ///< タッチで触れている指が 1 本以上ある
    bool mouseDown_ = false; ///< マウスの左ボタンが押されている(タッチ由来の合成イベントは除く)
    bool latched_ = false;   ///< 操作音を鳴らし済みで、まだ全部離れていない
};

} // namespace opencruise
