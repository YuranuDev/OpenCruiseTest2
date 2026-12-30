/**
 * @file SystemSound.cpp
 * @brief SystemSound の実装(効果音フォルダの一覧・選択・再生)。
 */
#include "SystemSound.h"

#include <QCoreApplication>
#include <QDir>
#include <QEvent>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QMouseEvent>
#include <QSet>
#include <QSettings>
#include <QStandardPaths>
#include <QTouchEvent>
#include <QUrl>
#include <QVariantMap>

#include "AudioSettings.h"
#include "core/Log.h"

#include <algorithm>
#include <cmath>

namespace opencruise {

namespace {
constexpr qint64 kClickMinIntervalMs = 70; ///< 操作音を連打したときの最短間隔
constexpr qint64 kCautionMinIntervalMs = 1500; ///< 注意音を続けて鳴らさない間隔(同時に注意になったメーターの分をまとめる)

const QString kNone = QStringLiteral("none");
const QString kBuiltinPrefix = QStringLiteral("builtin:");
const QString kUserPrefix = QStringLiteral("user:");
const QStringList kCategories = {QStringLiteral("click"), QStringLiteral("start"), QStringLiteral("alert"),
                                 QStringLiteral("caution")};
const QString kSynthId = QStringLiteral("synth"); ///< 警告音・注意音の「電子音(合成音)」
const QString kOpeningId = QStringLiteral("opening"); ///< 起動音の「オープニング」(起動時のオープニングの動きに合わせた音)
const QString kAlert = QStringLiteral("alert");
const QString kCaution = QStringLiteral("caution");

/// 合成音の設定項目(範囲と既定値。def = 警告音、defCaution = 注意音。注意音は 1 回だけ鳴るので、控えめな 1 音が既定)
struct SynthParam {
    const char *key;
    int min;
    int max;
    int def;
    int defCaution;
};
constexpr SynthParam kSynthParams[] = {
    {"waveform", 0, 3, 0, 0},       {"frequency", 200, 6000, 2000, 1500}, {"frequency2", 0, 6000, 0, 0},
    {"pulses", 1, 16, 2, 1},        {"pulseMs", 20, 1000, 90, 140},       {"gapMs", 0, 1000, 70, 60},
    {"fadeMs", 0, 50, 4, 6},        {"volume", 10, 100, 80, 70},
};
constexpr int kIntervalMin = 300;       ///< 既定の「繰り返す間」(設定 > 音)の範囲[ms]
constexpr int kIntervalMax = 10000;
constexpr int kIntervalDefault = 1400;
constexpr int kRuleIntervalMin = 100;   ///< ルールごとの「繰り返す間」の範囲[ms](「1 分ごと」などもできるよう、上限は 1 時間)
constexpr int kRuleIntervalMax = 3600000;
constexpr int kCountMax = 16;           ///< 1 クールの回数の上限
constexpr int kGapMax = 3000;           ///< 回数の間の上限[ms]
constexpr int kCueCacheMax = 24;        ///< 作った 1 クール分の音を覚えておく数(多くなったら古い WAV から消す)
constexpr int kSampleRate = 44100;

const SynthParam *findParam(const QString &key) {
    for (const SynthParam &p : kSynthParams) {
        if (key == QLatin1String(p.key)) {
            return &p;
        }
    }
    return nullptr;
}

/** @brief 16 bit・モノラルの PCM を WAV ファイルに書く。 */
bool writeWav(const QString &path, const QByteArray &pcm) {
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        return false;
    }
    const auto u32 = [](quint32 v) {
        const char b[4] = {char(v & 0xff), char((v >> 8) & 0xff), char((v >> 16) & 0xff), char((v >> 24) & 0xff)};
        return QByteArray(b, 4);
    };
    const auto u16 = [](quint16 v) {
        const char b[2] = {char(v & 0xff), char((v >> 8) & 0xff)};
        return QByteArray(b, 2);
    };
    QByteArray head;
    head += "RIFF" + u32(36 + pcm.size()) + "WAVE";
    head += "fmt " + u32(16) + u16(1) + u16(1) + u32(kSampleRate) + u32(kSampleRate * 2) + u16(2) + u16(16);
    head += "data" + u32(pcm.size());
    return file.write(head) == head.size() && file.write(pcm) == pcm.size();
}

/** @brief fmt チャンクの中身(16 バイト)と PCM のデータから WAV ファイルを書く(読み込んだ WAV と同じ形式で並べ直すとき)。 */
bool writeWavRaw(const QString &path, const QByteArray &fmt16, const QByteArray &pcm) {
    QFile file(path);
    if (fmt16.size() != 16 || !file.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        return false;
    }
    const auto u32 = [](quint32 v) {
        const char b[4] = {char(v & 0xff), char((v >> 8) & 0xff), char((v >> 16) & 0xff), char((v >> 24) & 0xff)};
        return QByteArray(b, 4);
    };
    QByteArray head;
    head += "RIFF" + u32(36 + pcm.size()) + "WAVE";
    head += "fmt " + u32(16) + fmt16;
    head += "data" + u32(pcm.size());
    return file.write(head) == head.size() && file.write(pcm) == pcm.size();
}

/// 読み込んだ WAV(長さを知る・回数ぶん並べるため)
struct WavInfo {
    bool valid = false;     ///< fmt と data が読めた(長さがわかる)
    bool tileable = false;  ///< 整数 PCM(16 / 24 / 32 bit)で、回数ぶん並べられる
    quint32 sampleRate = 0;
    quint32 byteRate = 0;
    quint16 blockAlign = 0;
    QByteArray fmt;         ///< fmt チャンクの先頭 16 バイト
    QByteArray data;        ///< PCM のデータ
    int durationMs = 0;
};

/// URL のファイルの場所(qrc: はリソースの場所)
QString pathOfUrl(const QUrl &url) {
    return url.scheme() == QLatin1String("qrc") ? QLatin1Char(':') + url.path() : url.toLocalFile();
}

WavInfo readWav(const QUrl &url) {
    WavInfo w;
    QFile file(pathOfUrl(url));
    if (!file.open(QIODevice::ReadOnly)) {
        return w;
    }
    const QByteArray b = file.readAll();
    if (b.size() < 12 || b.mid(0, 4) != "RIFF" || b.mid(8, 4) != "WAVE") {
        return w;
    }
    const auto u16 = [&b](qint64 o) { return quint16(quint8(b[o]) | (quint8(b[o + 1]) << 8)); };
    const auto u32 = [&b](qint64 o) {
        return quint32(quint8(b[o])) | (quint32(quint8(b[o + 1])) << 8) | (quint32(quint8(b[o + 2])) << 16) | (quint32(quint8(b[o + 3])) << 24);
    };
    quint16 tag = 0;
    quint16 bits = 0;
    for (qint64 pos = 12; pos + 8 <= b.size();) {
        const QByteArray id = b.mid(pos, 4);
        const qint64 size = u32(pos + 4);
        const qint64 body = pos + 8;
        const qint64 n = std::min<qint64>(size, b.size() - body);
        if (id == "fmt " && n >= 16) {
            tag = u16(body);
            w.sampleRate = u32(body + 4);
            w.byteRate = u32(body + 8);
            w.blockAlign = u16(body + 12);
            bits = u16(body + 14);
            w.fmt = b.mid(body, 16);
        } else if (id == "data") {
            w.data = b.mid(body, n);
        }
        pos = body + size + (size & 1);
    }
    w.valid = w.fmt.size() == 16 && w.byteRate > 0 && !w.data.isEmpty();
    if (w.valid) {
        w.durationMs = int(qint64(w.data.size()) * 1000 / w.byteRate);
        w.tileable = tag == 1 && (bits == 16 || bits == 24 || bits == 32) && w.blockAlign > 0 && w.sampleRate > 0;
    }
    return w;
}

QSettings openStore() {
    return QSettings(QSettings::IniFormat, QSettings::UserScope, QStringLiteral("OpenCruise"),
                     QStringLiteral("OpenCruise"));
}

/// カテゴリの既定の音(同梱フォルダのファイル名。起動音は defaultId の「オープニング」)と、同梱フォルダが無いときに使うリソースの音
QString defaultFile(const QString &category) {
    if (category == QStringLiteral("alert")) {
        return QStringLiteral("Beep.wav");
    }
    if (category == QStringLiteral("caution")) {
        return QStringLiteral("Caution.wav");
    }
    return QStringLiteral("Click.wav");
}
QString fallbackResource(const QString &category) {
    return QStringLiteral("qrc:/OpenCruise/sounds/%1/%2").arg(category, defaultFile(category));
}
bool isCategory(const QString &category) {
    return kCategories.contains(category);
}
/// カテゴリの既定の音の id
QString defaultId(const QString &category) {
    return category == QStringLiteral("start") ? kOpeningId : kBuiltinPrefix + defaultFile(category);
}
/// 電子音(合成音)を作れるカテゴリ
bool hasSynth(const QString &category) {
    return category == kAlert || category == kCaution;
}
/// 合成音の設定の保存先(警告音は従来のまま sound/synth/、注意音は sound/cautionSynth/)
QString synthKey(const QString &category, const QString &key) {
    return (category == kCaution ? QStringLiteral("sound/cautionSynth/") : QStringLiteral("sound/synth/")) + key;
}
/// 合成音 1 回分の長さ[ms]
int synthLengthOf(const QVariantMap &m) {
    const int pulses = m.value(QStringLiteral("pulses")).toInt();
    return pulses * m.value(QStringLiteral("pulseMs")).toInt() + std::max(0, pulses - 1) * m.value(QStringLiteral("gapMs")).toInt();
}

/**
 * @brief 合成音の設定から 16 bit・モノラルの PCM を作る。
 * @param continuous 「ずっと鳴らす」(ループ)用か。true なら、1 音を波の周期の整数倍にして末尾の無音を付けない(つなぎ目で途切れないように)
 */
QByteArray synthPcm(const QVariantMap &params, bool continuous) {
    const int waveform = params.value(QStringLiteral("waveform")).toInt();
    const double f1 = params.value(QStringLiteral("frequency")).toInt();
    const int f2raw = params.value(QStringLiteral("frequency2")).toInt();
    const double f2 = f2raw > 0 ? f2raw : f1;
    const int pulses = params.value(QStringLiteral("pulses")).toInt();
    const int pulseMsLen = kSampleRate * params.value(QStringLiteral("pulseMs")).toInt() / 1000;
    const int gapLen = kSampleRate * params.value(QStringLiteral("gapMs")).toInt() / 1000;
    const int fadeMs = params.value(QStringLiteral("fadeMs")).toInt();
    const double amp = 0.9 * params.value(QStringLiteral("volume")).toInt() / 100.0;

    QByteArray pcm;
    pcm.reserve((pulses * (pulseMsLen + gapLen) + kSampleRate / 50) * 2);
    const auto put = [&pcm](double s) {
        const auto v = static_cast<qint16>(std::lround(std::clamp(s, -1.0, 1.0) * 32767.0));
        pcm.append(char(v & 0xff));
        pcm.append(char((v >> 8) & 0xff));
    };
    for (int p = 0; p < pulses; ++p) {
        const double f = (p % 2 == 1) ? f2 : f1; // 2 音目を違う高さにすると交互に鳴る
        // ずっと鳴らすときは、1 音を波の周期の整数倍にして、つなぎ目(次の音・ループの頭)で「プツッ」と言わないようにする
        int pulseLen = pulseMsLen;
        if (continuous) {
            const double period = kSampleRate / f;
            pulseLen = std::max(1, static_cast<int>(std::lround(std::max(1.0, std::round(pulseMsLen / period)) * period)));
        }
        const int fadeLen = std::min(kSampleRate * fadeMs / 1000, pulseLen / 2);
        for (int i = 0; i < pulseLen; ++i) {
            const double phase = std::fmod(f * i / kSampleRate, 1.0);
            double s = 0;
            switch (waveform) {
            case 1: s = (phase < 0.5 ? 1.0 : -1.0) * 0.55; break;      // 矩形(サインと聞こえの大きさをそろえる)
            case 2: s = 1.0 - 4.0 * std::abs(phase - 0.5); break;      // 三角
            case 3: s = (2.0 * phase - 1.0) * 0.65; break;             // のこぎり
            default: s = std::sin(6.283185307179586 * phase); break;          // サイン
            }
            double env = 1.0;
            if (fadeLen > 0) {
                env = std::min({1.0, double(i) / fadeLen, double(pulseLen - i) / fadeLen});
            }
            put(s * env * amp);
        }
        if (p < pulses - 1) {
            for (int i = 0; i < gapLen; ++i) {
                put(0);
            }
        }
    }
    if (!continuous) {
        for (int i = 0; i < kSampleRate / 50; ++i) { // 末尾に 20 ms の無音(切れ際のノイズ防止。ループするときは付けない)
            put(0);
        }
    } else if (gapLen > 0 && pulses > 0) {
        for (int i = 0; i < gapLen; ++i) { // ループの頭へ戻るまでにも、音と音の間をあける
            put(0);
        }
    }
    return pcm;
}
} // namespace

SystemSound::SystemSound(AudioSettings *settings, QObject *parent)
    : QObject(parent), settings_(settings),
      startOutput_(this), startPlayer_(this), previewOutput_(this), previewPlayer_(this) {
    // 再生器は再生用のスレッドで動かす(鳴らし始め・止めるときの出力先とのやり取りで、画面が止まらないように)
    audioContext_ = new QObject;
    click_ = new SoundEffect(audioContext_);
    start_ = new SoundEffect(audioContext_);
    alert_ = new SoundEffect(audioContext_);
    caution_ = new SoundEffect(audioContext_);
    preview_ = new SoundEffect(audioContext_);
    audioThread_.setObjectName(QStringLiteral("OpenCruiseSound"));
    audioContext_->moveToThread(&audioThread_);
    audioThread_.start();
    setupPlayer(startPlayer_, startOutput_);
    setupPlayer(previewPlayer_, previewOutput_);
    setupEffect(click_, clickPending_);
    setupEffect(start_, startPending_);
    setupEffect(alert_, alertPending_);
    setupEffect(caution_, cautionPending_);
    setupEffect(preview_, previewPending_);

    // ユーザーフォルダ(カテゴリごと)を作っておく。ここへ WAV を置くと一覧に出る
    for (const QString &category : kCategories) {
        QDir().mkpath(userSoundDirectory() + QLatin1Char('/') + category);
    }
    loadSynth();
    alertTimer_.setSingleShot(true);
    connect(&alertTimer_, &QTimer::timeout, this, [this]() {
        if (alertCycling_) {
            playAlertCool();
        }
    });
    log::info("AUDIO", QStringLiteral("sound folders: bundled=%1 / user=%2")
                           .arg(builtinSoundDirectory().isEmpty() ? QStringLiteral("(not found)") : builtinSoundDirectory(),
                                userSoundDirectory()));
    for (const QString &category : kCategories) {
        loadCategory(category);
    }

    sinceClick_.start();
    sinceCaution_.invalidate();
    if (auto *app = QGuiApplication::instance()) {
        app->installEventFilter(this); // パネルへの触れ/離れを監視する
    }

    if (settings_) {
        const auto onChanged = [this](int group) {
            if (group == AudioSettings::System) {
                applySettings();
            }
        };
        connect(settings_, &AudioSettings::volumeChangedFor, this, onChanged);
        connect(settings_, &AudioSettings::deviceChangedFor, this, onChanged);
    }
    applySettings();
}

SystemSound::~SystemSound() {
    if (audioThread_.isRunning()) {
        // 再生器は、それが動いているスレッドで消す
        QObject *context = audioContext_;
        QMetaObject::invokeMethod(context, [context]() { delete context; }, Qt::BlockingQueuedConnection);
        audioThread_.quit();
        audioThread_.wait();
    } else {
        delete audioContext_;
    }
    audioContext_ = nullptr;
}

QString SystemSound::userSoundDirectory() const {
    return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + QStringLiteral("/OpenCruise/sounds");
}

QString SystemSound::builtinSoundDirectory() const {
    const QString appDir = QCoreApplication::applicationDirPath();
    for (const QString &dir : {appDir + QStringLiteral("/sounds"),
                               QDir::cleanPath(appDir + QStringLiteral("/../share/opencruise/sounds"))}) {
        if (QFileInfo(dir).isDir()) {
            return dir;
        }
    }
    return {};
}

bool SystemSound::allowsMp3(const QString &category) {
    return category == QStringLiteral("start");
}

bool SystemSound::isMp3(const QUrl &url) {
#ifdef OPENCRUISE_WITH_ALSA
    Q_UNUSED(url)
    return false;   // ALSA で鳴らすときは、効果音の再生器(AlsaSoundEffect)が MP3 も読める(QMediaPlayer は使わない)
#else
    return url.path().endsWith(QStringLiteral(".mp3"), Qt::CaseInsensitive);
#endif
}

QStringList SystemSound::soundFiles(const QString &directory, const QString &category) {
    if (directory.isEmpty()) {
        return {};
    }
    QStringList filters = {QStringLiteral("*.wav"), QStringLiteral("*.WAV")};
    if (allowsMp3(category)) {
        filters << QStringLiteral("*.mp3") << QStringLiteral("*.MP3");
    }
    return QDir(directory).entryList(filters, QDir::Files | QDir::Readable, QDir::Name | QDir::IgnoreCase);
}

void SystemSound::setupPlayer(QMediaPlayer &player, QAudioOutput &output) {
    player.setAudioOutput(&output);
    connect(&player, &QMediaPlayer::errorOccurred, this, [&player](QMediaPlayer::Error, const QString &text) {
        log::warn("AUDIO", QStringLiteral("cannot load system sound: %1 (%2)").arg(player.source().toString(), text));
    });
}

QVariantList SystemSound::soundOptions(const QString &category) const {
    QVariantList list;
    list.append(QVariantMap{{QStringLiteral("id"), kNone}, {QStringLiteral("name"), QStringLiteral("なし(鳴らさない)")},
                            {QStringLiteral("folder"), QString()}});
    if (!isCategory(category)) {
        return list;
    }
    if (hasSynth(category)) {
        list.append(QVariantMap{{QStringLiteral("id"), kSynthId}, {QStringLiteral("name"), QStringLiteral("電子音(自分で設定)")},
                                {QStringLiteral("folder"), QStringLiteral("内蔵")}});
    }
    if (category == QStringLiteral("start")) {
        list.append(QVariantMap{{QStringLiteral("id"), kOpeningId}, {QStringLiteral("name"), QStringLiteral("オープニング(映像に合わせた曲)")},
                                {QStringLiteral("folder"), QStringLiteral("同梱")}});
    }
    const QString builtin = builtinSoundDirectory();
    QStringList builtinFiles = soundFiles(builtin.isEmpty() ? QString() : builtin + QLatin1Char('/') + category, category);
    if (builtinFiles.isEmpty() && category != QStringLiteral("start")) {
        builtinFiles << defaultFile(category); // 同梱フォルダが無くても、既定の音(リソース)は選べるようにする
    }
    for (const QString &file : builtinFiles) {
        list.append(QVariantMap{{QStringLiteral("id"), kBuiltinPrefix + file},
                                {QStringLiteral("name"), QFileInfo(file).completeBaseName()},
                                {QStringLiteral("folder"), QStringLiteral("同梱")}});
    }
    for (const QString &file : soundFiles(userSoundDirectory() + QLatin1Char('/') + category, category)) {
        list.append(QVariantMap{{QStringLiteral("id"), kUserPrefix + file},
                                {QStringLiteral("name"), QFileInfo(file).completeBaseName()},
                                {QStringLiteral("folder"), QStringLiteral("ユーザー")}});
    }
    return list;
}

QString SystemSound::selectedSound(const QString &category) const {
    return openStore().value(QStringLiteral("sound/") + category, defaultId(category)).toString();
}

void SystemSound::setSelectedSound(const QString &category, const QString &id) {
    if (!isCategory(category)) {
        return;
    }
    openStore().setValue(QStringLiteral("sound/") + category, id);
    refreshChannels(category);
    applySettings();
    ++revision_;
    emit soundsChanged();
}

QUrl SystemSound::urlFor(const QString &category, const QString &id) const {
    if (id == kOpeningId) {
        const QString path = builtinSoundDirectory() + (openingShort_ ? QStringLiteral("/opening/OpeningShort.wav") : QStringLiteral("/opening/Opening.wav"));
        if (category == QStringLiteral("start") && QFileInfo::exists(path)) {
            return QUrl::fromLocalFile(path);
        }
    } else if (id.startsWith(kBuiltinPrefix)) {   // 電子音(synth)はファイルが無い。cueFor が WAV を作る
        const QString file = id.mid(kBuiltinPrefix.size());
        const QString builtin = builtinSoundDirectory();
        const QString path = builtin + QLatin1Char('/') + category + QLatin1Char('/') + file;
        if (!builtin.isEmpty() && QFileInfo::exists(path)) {
            return QUrl::fromLocalFile(path);
        }
        if (file == defaultFile(category)) {
            return QUrl(fallbackResource(category)); // 同梱フォルダが無い環境でも既定の音は鳴らす
        }
    } else if (id.startsWith(kUserPrefix)) {
        const QString path = userSoundDirectory() + QLatin1Char('/') + category + QLatin1Char('/') + id.mid(kUserPrefix.size());
        if (QFileInfo::exists(path)) {
            return QUrl::fromLocalFile(path);
        }
    }
    return {};
}

QVariantMap SystemSound::profileOf(const QString &category) const {
    if (category == kAlert) {
        return alertShotActive_ ? shotProfile_ : alertProfile_;
    }
    if (category == kCaution) {
        return cautionProfile_;
    }
    return {};
}

QString SystemSound::soundCategoryOf(const QString &channel) const {
    if (channel == kAlert) {
        // 警告の再生器は、続けて鳴らす警告なら注意音の一覧から選んだ音も鳴らす(注意のルールの「出ている間鳴らす」)
        return !alertShotActive_ && alertProfile_.value(QStringLiteral("category")).toString() == kCaution ? kCaution : kAlert;
    }
    return channel;
}

QVariantMap SystemSound::synthParamsFor(const QString &category, const QVariantMap &profile) const {
    QVariantMap params = category == kCaution ? cautionSynth_ : synth_;
    const QVariantMap over = profile.value(QStringLiteral("synth")).toMap();
    for (const SynthParam &p : kSynthParams) {
        const QString key = QLatin1String(p.key);
        if (over.contains(key)) {
            params.insert(key, std::clamp(over.value(key).toInt(), p.min, p.max));
        }
    }
    // 1 クールの回数・間は、電子音では「音の数」「音と音の間」
    if (profile.contains(QStringLiteral("count"))) {
        params.insert(QStringLiteral("pulses"), std::clamp(profile.value(QStringLiteral("count")).toInt(), findParam(QStringLiteral("pulses"))->min, findParam(QStringLiteral("pulses"))->max));
    }
    if (profile.contains(QStringLiteral("gapMs"))) {
        params.insert(QStringLiteral("gapMs"), std::clamp(profile.value(QStringLiteral("gapMs")).toInt(), findParam(QStringLiteral("gapMs"))->min, findParam(QStringLiteral("gapMs"))->max));
    }
    return params;
}

SystemSound::Cue SystemSound::cueFor(const QString &category, const QVariantMap &profile, bool seamless) {
    QString id = profile.value(QStringLiteral("sound")).toString();
    if (id.isEmpty()) {
        id = selectedSound(category);
    }
    if (id == kNone || !isCategory(category)) {
        return {};
    }
    const auto remember = [this](const QString &key, const Cue &cue) {
        cueCache_.insert(key, cue);
        cueOrder_.removeAll(key);
        cueOrder_.append(key);
        trimCueCache();
        return cue;
    };
    const QString dir = QStandardPaths::writableLocation(QStandardPaths::CacheLocation);
    static int serial = 0;

    if (id == kSynthId) {
        if (!hasSynth(category)) {
            return {};
        }
        const QVariantMap params = synthParamsFor(category, profile);
        QString key = QStringLiteral("synth|") + category + (seamless ? QStringLiteral("|s|") : QStringLiteral("|n|"));
        for (const SynthParam &p : kSynthParams) {
            key += QString::number(params.value(QLatin1String(p.key)).toInt()) + QLatin1Char(',');
        }
        const auto hit = cueCache_.constFind(key);
        if (hit != cueCache_.constEnd() && QFileInfo::exists(hit->url.toLocalFile())) {
            return *hit;
        }
        const QByteArray pcm = synthPcm(params, seamless);
        QDir().mkpath(dir);
        const QString path = dir + QStringLiteral("/cue-%1.wav").arg(++serial);
        if (!writeWav(path, pcm)) {
            log::warn("AUDIO", QStringLiteral("cannot write the synthesized sound: ") + path);
            return {};
        }
        Cue cue;
        cue.url = QUrl::fromLocalFile(path);
        cue.durationMs = int(qint64(pcm.size() / 2) * 1000 / kSampleRate);
        return remember(key, cue);
    }

    // WAV(MP3)のファイル。選んでいたファイルが消えているときは、既定の音に戻す(設定はそのまま。ファイルが戻れば次回から使う)
    QUrl src = urlFor(category, id);
    if (src.isEmpty()) {
        log::warn("AUDIO", QStringLiteral("sound effect not found (%1: %2); using the default").arg(category, id));
        src = urlFor(category, defaultId(category));
    }
    if (src.isEmpty()) {
        return {};
    }
    const CueSetting setting = cueSettings_.value(category);
    const int count = std::clamp(profile.contains(QStringLiteral("count")) ? profile.value(QStringLiteral("count")).toInt() : setting.count, 1, kCountMax);
    const int gap = std::clamp(profile.contains(QStringLiteral("gapMs")) ? profile.value(QStringLiteral("gapMs")).toInt() : setting.gapMs, 0, kGapMax);
    const QString key = QStringLiteral("file|%1|%2|%3").arg(src.toString()).arg(count).arg(count > 1 ? gap : 0);
    const auto hit = cueCache_.constFind(key);
    if (hit != cueCache_.constEnd() && (hit->url == src || QFileInfo::exists(hit->url.toLocalFile()))) {
        return *hit;
    }
    const WavInfo wav = readWav(src);
    Cue cue;
    cue.url = src;
    cue.durationMs = wav.valid ? wav.durationMs : 0;
    if (count > 1) {
        bool made = false;
        if (wav.tileable) {
            // 回数ぶん並べた WAV を作る(音と音の間は無音)
            const qint64 gapBytes = qint64(wav.sampleRate) * gap / 1000 * wav.blockAlign;
            QByteArray pcm;
            pcm.reserve(int(wav.data.size() * count + gapBytes * (count - 1)));
            for (int i = 0; i < count; ++i) {
                pcm += wav.data;
                if (i < count - 1) {
                    pcm.append(QByteArray(int(gapBytes), '\0'));
                }
            }
            QDir().mkpath(dir);
            const QString path = dir + QStringLiteral("/cue-%1.wav").arg(++serial);
            if (writeWavRaw(path, wav.fmt, pcm)) {
                cue.url = QUrl::fromLocalFile(path);
                cue.durationMs = int(qint64(pcm.size()) * 1000 / wav.byteRate);
                made = true;
            }
        }
        if (!made) {
            // 並べられない形式(MP3 など)は、回数ぶん繰り返すだけ(間は入らない)
            cue.loops = count;
            cue.durationMs *= count;
        }
    }
    return remember(key, cue);
}

void SystemSound::trimCueCache() {
    // 読み込み中・試聴中の WAV は消さない
    QSet<QUrl> inUse;
    for (const QUrl &url : std::as_const(loadedUrl_)) {
        inUse.insert(url);
    }
    inUse.insert(previewUrl_);
    const QString dir = QStandardPaths::writableLocation(QStandardPaths::CacheLocation);
    for (int i = 0; i < cueOrder_.size() && cueOrder_.size() > kCueCacheMax;) {
        const QString key = cueOrder_.at(i);
        const Cue cue = cueCache_.value(key);
        if (inUse.contains(cue.url)) {
            ++i;
            continue;
        }
        cueOrder_.removeAt(i);
        cueCache_.remove(key);
        const QString path = cue.url.toLocalFile();
        if (!path.isEmpty() && path.startsWith(dir)) {
            // 再生器の読み込みのあとで消す(再生用のスレッドの順番に合わせる)
            onAudio([path]() { QFile::remove(path); });
        }
    }
}

bool SystemSound::alertLoopContinuous() const {
    const QString loop = alertProfile_.value(QStringLiteral("loop")).toString();
    return loop == QLatin1String("continuous") || (loop != QLatin1String("interval") && alertContinuous_);
}

int SystemSound::alertLoopIntervalMs() const {
    const int ms = alertProfile_.value(QStringLiteral("intervalMs")).toInt();
    return ms > 0 ? std::clamp(ms, kRuleIntervalMin, kRuleIntervalMax) : alertInterval_;
}

void SystemSound::loadCategory(const QString &category) {
    // category は再生器(チャンネル)の名前。警告の再生器は、続けて鳴らす警告のときは注意音の一覧の音も読み込む
    const QString soundCategory = soundCategoryOf(category);
    const bool seamless = category == kAlert && !alertShotActive_ && alertActive_ && alertLoopContinuous();
    const Cue cue = cueFor(soundCategory, profileOf(category), seamless);
    const bool muted = cue.url.isEmpty();
    QUrl url = cue.url;
    if (category == kAlert) {
        alertDirty_ = false;
        alertCueMs_ = cue.durationMs;
        alertCueLoops_ = cue.loops;
    }
    loadedUrl_.insert(category, url);
    // 起動音に MP3 を選んだときは QMediaPlayer で鳴らす(QSoundEffect は WAV しか読めない)
    if (category == QStringLiteral("start")) {
        startUsesPlayer_ = !muted && isMp3(url);
        const QUrl playerUrl = startUsesPlayer_ ? url : QUrl();
        if (startPlayer_.source() != playerUrl) {
            startPlayer_.stop();
            startPlayer_.setSource(playerUrl);
        }
        startPlayer_.setLoops(cue.loops);
        if (startUsesPlayer_) {
            url = QUrl();   // WAV 用の再生器は空にしておく
        }
    }
    SoundEffect *effect = effectOf(category);
    bool *pending = &pendingOf(category);
    mutedOf(category) = muted;
    const int loops = cue.loops;
    onAudio([effect, pending, url, loops]() {
        *pending = false;
        effect->setLoopCount(loops);
        if (effect->source() != url) {
            effect->setSource(url);
        }
    });
}

void SystemSound::refreshChannels(const QString &category) {
    // 続けて鳴らしている警告の再生器は、この音の一覧から鳴らしているなら、読み込み直して鳴らし直す
    if (category == kAlert || (category == kCaution && soundCategoryOf(kAlert) == kCaution)) {
        reloadAlert();
    }
    if (category != kAlert) {
        loadCategory(category);
    }
}

SoundEffect *SystemSound::effectOf(const QString &category) {
    if (category == QStringLiteral("start")) {
        return start_;
    }
    if (category == QStringLiteral("caution")) {
        return caution_;
    }
    return category == QStringLiteral("alert") ? alert_ : click_;
}

bool &SystemSound::pendingOf(const QString &category) {
    if (category == QStringLiteral("start")) {
        return startPending_;
    }
    if (category == QStringLiteral("caution")) {
        return cautionPending_;
    }
    return category == QStringLiteral("alert") ? alertPending_ : clickPending_;
}

bool &SystemSound::mutedOf(const QString &category) {
    if (category == QStringLiteral("start")) {
        return startMuted_;
    }
    if (category == QStringLiteral("caution")) {
        return cautionMuted_;
    }
    return category == QStringLiteral("alert") ? alertMuted_ : clickMuted_;
}

void SystemSound::preview(const QString &category, const QString &id) {
    previewCue(category, QVariantMap{{QStringLiteral("sound"), id}});
}

void SystemSound::previewCue(const QString &category, const QVariantMap &profile) {
    onAudio([this]() { preview_->stop(); });
    previewPlayer_.stop();
    if (!isCategory(category)) {
        return;
    }
    const Cue cue = cueFor(category, profile, false);   // 試聴は、ずっと鳴らす指定でも 1 クールだけ
    if (cue.url.isEmpty()) {
        return;   // 「なし」
    }
    previewUrl_ = cue.url;
    if (isMp3(cue.url)) {
        // MP3 は QMediaPlayer で試聴する
        if (previewPlayer_.source() != cue.url) {
            previewPlayer_.setSource(cue.url);
        }
        previewPlayer_.setLoops(cue.loops);
        previewPlayer_.setPosition(0);
        previewPlayer_.play();
        return;
    }
    const QUrl url = cue.url;
    const int loops = cue.loops;
    onAudio([this, url, loops]() {
        preview_->setLoopCount(loops);
        if (preview_->source() != url) {
            preview_->setSource(url);
        }
        playEffect(preview_, previewPending_);
    });
}

QVariantMap SystemSound::resolvedCue(const QString &category, const QVariantMap &profile) {
    QString id = profile.value(QStringLiteral("sound")).toString();
    if (id.isEmpty()) {
        id = selectedSound(category);
    }
    const bool isSynth = id == kSynthId && hasSynth(category);
    const QVariantMap params = hasSynth(category) ? synthParamsFor(category, profile) : QVariantMap();
    const CueSetting setting = cueSettings_.value(category);
    const QString loop = profile.value(QStringLiteral("loop")).toString();
    const int interval = profile.value(QStringLiteral("intervalMs")).toInt();
    QVariantMap out;
    out.insert(QStringLiteral("sound"), id);
    out.insert(QStringLiteral("isSynth"), isSynth);
    out.insert(QStringLiteral("synth"), params);
    out.insert(QStringLiteral("count"), isSynth ? params.value(QStringLiteral("pulses")).toInt()
                                                 : std::clamp(profile.contains(QStringLiteral("count")) ? profile.value(QStringLiteral("count")).toInt() : setting.count, 1, kCountMax));
    out.insert(QStringLiteral("gapMs"), isSynth ? params.value(QStringLiteral("gapMs")).toInt()
                                                 : std::clamp(profile.contains(QStringLiteral("gapMs")) ? profile.value(QStringLiteral("gapMs")).toInt() : setting.gapMs, 0, kGapMax));
    out.insert(QStringLiteral("loop"), loop == QLatin1String("continuous") || (loop != QLatin1String("interval") && alertContinuous_)
                                           ? QStringLiteral("continuous") : QStringLiteral("interval"));
    out.insert(QStringLiteral("intervalMs"), interval > 0 ? std::clamp(interval, kRuleIntervalMin, kRuleIntervalMax) : alertInterval_);
    out.insert(QStringLiteral("durationMs"), cueFor(category, profile, false).durationMs);
    return out;
}

int SystemSound::soundCount(const QString &category) const {
    return cueSettings_.value(category).count;
}

void SystemSound::setSoundCount(const QString &category, int count) {
    if (!isCategory(category)) {
        return;
    }
    count = std::clamp(count, 1, kCountMax);
    if (cueSettings_.value(category).count == count) {
        return;
    }
    cueSettings_[category].count = count;
    openStore().setValue(QStringLiteral("sound/count/") + category, count);
    refreshChannels(category);
    ++revision_;
    emit soundsChanged();
}

int SystemSound::soundGapMs(const QString &category) const {
    return cueSettings_.value(category).gapMs;
}

void SystemSound::setSoundGapMs(const QString &category, int ms) {
    if (!isCategory(category)) {
        return;
    }
    ms = std::clamp(ms, 0, kGapMax);
    if (cueSettings_.value(category).gapMs == ms) {
        return;
    }
    cueSettings_[category].gapMs = ms;
    openStore().setValue(QStringLiteral("sound/gapMs/") + category, ms);
    refreshChannels(category);
    ++revision_;
    emit soundsChanged();
}

void SystemSound::rescan() {
    // ファイルが入れ替わったかもしれないので、並べ直した音も作り直す(いま読み込んでいるものは、読み込み直したあとに消える)
    const QStringList keys = cueOrder_;
    cueOrder_.clear();
    const QString dir = QStandardPaths::writableLocation(QStandardPaths::CacheLocation);
    for (const QString &key : keys) {
        const QString path = cueCache_.take(key).url.toLocalFile();
        if (!path.isEmpty() && path.startsWith(dir)) {
            onAudio([path]() { QFile::remove(path); });
        }
    }
    for (const QString &category : kCategories) {
        if (category == kAlert) {
            reloadAlert();
        } else {
            loadCategory(category);
        }
    }
    ++revision_;
    emit soundsChanged();
}

void SystemSound::loadSynth() {
    QSettings store = openStore();
    for (const SynthParam &p : kSynthParams) {
        const QString key = QLatin1String(p.key);
        synth_.insert(key, std::clamp(store.value(synthKey(kAlert, key), p.def).toInt(), p.min, p.max));
        cautionSynth_.insert(key, std::clamp(store.value(synthKey(kCaution, key), p.defCaution).toInt(), p.min, p.max));
    }
    alertInterval_ = std::clamp(store.value(QStringLiteral("sound/alertInterval"), kIntervalDefault).toInt(),
                                kIntervalMin, kIntervalMax);
    alertContinuous_ = store.value(QStringLiteral("sound/alertContinuous"), false).toBool();
    // カテゴリごとの 1 クールの回数・間(WAV の分。電子音は音の数・音と音の間を使う)
    const std::pair<const char *, int> defaultGaps[] = {{"click", 60}, {"start", 300}, {"alert", 150}, {"caution", 150}};
    for (const auto &[name, gap] : defaultGaps) {
        const QString category = QLatin1String(name);
        CueSetting setting;
        setting.count = std::clamp(store.value(QStringLiteral("sound/count/") + category, 1).toInt(), 1, kCountMax);
        setting.gapMs = std::clamp(store.value(QStringLiteral("sound/gapMs/") + category, gap).toInt(), 0, kGapMax);
        cueSettings_.insert(category, setting);
    }
    // 前回の起動で作った合成音・並べた音の WAV を消しておく
    const QString dir = QStandardPaths::writableLocation(QStandardPaths::CacheLocation);
    for (const QString &file : QDir(dir).entryList({QStringLiteral("alert-synth-*.wav"), QStringLiteral("caution-synth-*.wav"),
                                                    QStringLiteral("cue-*.wav")}, QDir::Files)) {
        QFile::remove(dir + QLatin1Char('/') + file);
    }
}

int SystemSound::synthLengthMs() const {
    return synthLengthOf(synth_);
}

int SystemSound::cautionSynthLengthMs() const {
    return synthLengthOf(cautionSynth_);
}

void SystemSound::setSynthValue(const QString &key, const QVariant &value) {
    setSynthValueFor(kAlert, key, value);
}

void SystemSound::setSynthValueFor(const QString &category, const QString &key, const QVariant &value) {
    const SynthParam *p = findParam(key);
    if (!p || !hasSynth(category)) {
        return;
    }
    QVariantMap &params = category == kCaution ? cautionSynth_ : synth_;
    const int v = std::clamp(value.toInt(), p->min, p->max);
    if (params.value(key).toInt() == v) {
        return;
    }
    params.insert(key, v);
    openStore().setValue(synthKey(category, key), v);
    refreshChannels(category);
    applySettings();
    emit synthChanged();
}

void SystemSound::applySynthPreset(const QString &name) {
    applySynthPresetFor(kAlert, name);
}

void SystemSound::applySynthPresetFor(const QString &category, const QString &name) {
    struct Preset {
        const char *name;
        int waveform, frequency, frequency2, pulses, pulseMs, gapMs, fadeMs, interval;
        bool continuous;
    };
    static const Preset kAlertPresets[] = {
        {"pipi", 0, 2000, 0, 2, 90, 70, 4, 1400, false},   // ピピッ
        {"pii", 0, 2400, 0, 1, 500, 0, 8, 1500, false},    // ピー(長め 1 音)
        {"pipo", 0, 960, 770, 4, 160, 20, 6, 1600, false}, // ピポピポ(2 音を交互)
        {"fast", 1, 3000, 0, 3, 50, 50, 2, 700, false},    // 速い連打(矩形波)
        {"chime", 2, 1300, 1000, 2, 260, 40, 12, 2200, false}, // チャイム(三角波で下がる 2 音)
        {"continuous", 0, 2400, 0, 1, 500, 0, 0, 1400, true},  // 警告中ずっと「ピーー」
        {"continuousPipo", 0, 960, 770, 2, 300, 0, 0, 1400, true}, // 警告中ずっと「ピーポーピーポー」
    };
    // 注意音は 1 回だけ鳴る(間隔・ずっと鳴らすは使わない)ので、警告音より控えめな音にする
    static const Preset kCautionPresets[] = {
        {"pi", 0, 1500, 0, 1, 140, 0, 6, 0, false},        // ピッ
        {"pipi", 0, 1800, 0, 2, 80, 60, 5, 0, false},      // ピピッ
        {"pon", 0, 880, 0, 1, 380, 0, 20, 0, false},       // ポーン(低めのやわらかい 1 音)
        {"up", 0, 1000, 1250, 2, 120, 40, 12, 0, false},   // ピッポ(上がる 2 音)
        {"chime", 2, 1320, 990, 2, 200, 30, 10, 0, false}, // チャイム(下がる 2 音)
    };
    if (!hasSynth(category)) {
        return;
    }
    const bool caution = category == kCaution;
    const auto find = [&](const Preset *list, size_t n) -> const Preset * {
        for (size_t i = 0; i < n; ++i) {
            if (name == QLatin1String(list[i].name)) {
                return &list[i];
            }
        }
        return nullptr;
    };
    const Preset *p = caution ? find(kCautionPresets, std::size(kCautionPresets)) : find(kAlertPresets, std::size(kAlertPresets));
    if (!p) {
        return;
    }
    QSettings store = openStore();
    QVariantMap &params = caution ? cautionSynth_ : synth_;
    const std::pair<const char *, int> values[] = {{"waveform", p->waveform}, {"frequency", p->frequency},
                                                   {"frequency2", p->frequency2}, {"pulses", p->pulses},
                                                   {"pulseMs", p->pulseMs}, {"gapMs", p->gapMs}, {"fadeMs", p->fadeMs}};
    for (const auto &[key, v] : values) {
        params.insert(QLatin1String(key), v);
        store.setValue(synthKey(category, QLatin1String(key)), v);
    }
    if (!caution) {
        alertInterval_ = p->interval;
        store.setValue(QStringLiteral("sound/alertInterval"), alertInterval_);
        alertContinuous_ = p->continuous;
        store.setValue(QStringLiteral("sound/alertContinuous"), alertContinuous_);
    }
    refreshChannels(category);
    applySettings();
    emit synthChanged();
}

void SystemSound::previewSynth() {
    previewSynthFor(kAlert);
}

void SystemSound::previewSynthFor(const QString &category) {
    previewCue(category, QVariantMap{{QStringLiteral("sound"), kSynthId}});
}

void SystemSound::setAlertInterval(int ms) {
    ms = std::clamp(ms, kIntervalMin, kIntervalMax);
    if (ms == alertInterval_) {
        return;
    }
    alertInterval_ = ms;
    openStore().setValue(QStringLiteral("sound/alertInterval"), ms);
    emit synthChanged();   // 鳴らしている間隔は、次の 1 クールから変わる(alertLoopIntervalMs が読み直す)
}

void SystemSound::setAlertContinuous(bool on) {
    if (on == alertContinuous_) {
        return;
    }
    alertContinuous_ = on;
    openStore().setValue(QStringLiteral("sound/alertContinuous"), on);
    reloadAlert();   // ずっと鳴らすときは、つなぎ目の作り方が変わる
    emit synthChanged();
}

void SystemSound::setAlertActive(bool on) {
    if (on == alertActive_) {
        return;
    }
    alertActive_ = on;
    updateAlertLoop();
    emit alertActiveChanged();
}

void SystemSound::setAlertProfile(const QVariantMap &profile) {
    if (profile == alertProfile_) {
        return;
    }
    alertProfile_ = profile;
    alertDirty_ = true;   // 次に鳴らし始めるとき、または今すぐ、新しい音を読み込む
    if (alertActive_) {
        reloadAlert();   // 鳴らしている途中なら、新しい音で鳴らし直す
    }
    emit alertProfileChanged();
}

void SystemSound::playCue(const QString &category, const QVariantMap &profile) {
    if (category == kAlert) {
        bool resumeLoop = false;
        if (alertActive_) {
            // 続けて鳴らす「警告」が鳴っている間は、そちらに任せる(すでに警告が鳴っている)
            if (alertProfile_.value(QStringLiteral("category")).toString() != kCaution) {
                return;
            }
            // 続けて鳴らす「注意」が鳴っているときは、警告を優先して 1 クール割り込ませ、鳴り終わったら注意の音へ戻す
            stopAlertLoop();
            resumeLoop = true;
        }
        if (!alertShotActive_ || profile != shotProfile_) {
            alertShotActive_ = true;
            shotProfile_ = profile;
            loadCategory(kAlert);
        }
        if (alertMuted_) {
            if (resumeLoop) {
                updateAlertLoop();   // 鳴らす音が無いので、注意の音へすぐ戻す
            }
            return;
        }
        // 警告が鳴っている間は、注意の 1 クールを重ねない(鳴っていたら止める)
        sinceAlertShot_.restart();
        lastShotCueMs_ = alertCueMs_;
        onAudio([this]() {
            caution_->stop();
            alert_->stop(); // 前の 1 回が残っていても頭から鳴らし直す
            playEffect(alert_, alertPending_);
        });
        if (resumeLoop) {
            QTimer::singleShot(std::max(100, alertCueMs_) + 150, this, [this]() {
                if (alertActive_ && alertShotActive_) {
                    updateAlertLoop();   // 注意の続けて鳴らす音へ戻す
                }
            });
        }
    } else if (category == kCaution) {
        // 続けて鳴らす音(警告・注意)が鳴っている間と、警告の 1 クールが鳴っている間は、注意音を重ねない
        if (alertActive_ && !alertMuted_) {
            return;
        }
        if (sinceAlertShot_.isValid() && sinceAlertShot_.elapsed() < lastShotCueMs_) {
            return;
        }
        // いくつかのメーターが同時に注意になっても、まとめて 1 回だけ鳴らす。間引くときは音を差し替えない(鳴っている前の注意音を切らないため)
        if (sinceCaution_.isValid() && sinceCaution_.elapsed() < kCautionMinIntervalMs) {
            return;
        }
        if (profile != cautionProfile_) {
            cautionProfile_ = profile;
            loadCategory(kCaution);
        }
        if (cautionMuted_) {
            return;
        }
        sinceCaution_.restart();
        onAudio([this]() {
            caution_->stop();
            playEffect(caution_, cautionPending_);
        });
    }
}

void SystemSound::stopAlertLoop() {
    alertTimer_.stop();
    alertCycling_ = false;
    if (alertLooping_) {
        alertLooping_ = false; // ずっと鳴らしていたときだけ止める(間をあけて繰り返しているときの 1 クールは、鳴り終わるまで待つ)
        const int loops = alertCueLoops_;
        onAudio([this, loops]() {
            alert_->stop();
            alert_->setLoopCount(loops);
            alertPending_ = false;
        });
    }
}

void SystemSound::reloadAlert() {
    stopAlertLoop();
    loadCategory(kAlert);
    updateAlertLoop();
}

void SystemSound::playAlertCool() {
    if (!alertActive_ || alertMuted_) {
        alertCycling_ = false;
        return;
    }
    onAudio([this]() {
        alert_->stop(); // 前の 1 クールが残っていても頭から鳴らし直す
        playEffect(alert_, alertPending_);
    });
    // 次の 1 クールは、この 1 クールが鳴り終わってから、決めた間をあけて鳴らす
    alertTimer_.start(std::max(100, alertCueMs_ + alertLoopIntervalMs()));
}

void SystemSound::updateAlertLoop() {
    if (!alertActive_) {
        stopAlertLoop();
        return;
    }
    if (alertShotActive_ || alertDirty_) {
        alertShotActive_ = false;   // 1 クールだけ鳴らした音・前の警告の音から、今の警告の音へ戻す
        loadCategory(kAlert);
    }
    if (alertMuted_) {
        stopAlertLoop();
        return;
    }
    if (alertProfile_.value(QStringLiteral("category")).toString() != kCaution) {
        onAudio([this]() { caution_->stop(); });   // 警告が鳴り始めたら、鳴っている注意音は止める
    }
    if (alertLoopContinuous()) {
        alertTimer_.stop();
        alertCycling_ = false;
        if (!alertLooping_) {
            alertLooping_ = true;
            onAudio([this]() {
                alert_->stop();
                alert_->setLoopCount(SoundEffect::Infinite);
                playEffect(alert_, alertPending_); // 読み込み中なら、読み込みが終わってから鳴らし始める
            });
        }
    } else {
        if (alertLooping_) {
            stopAlertLoop();   // ずっと鳴らす → 間をあけて繰り返す に変わった
        }
        if (!alertCycling_) {
            alertCycling_ = true;
            playAlertCool();
        }
    }
}

void SystemSound::setupEffect(SoundEffect *effect, bool &pending) {
    // 受け手を再生器自身にして、再生用のスレッドで受ける
    connect(effect, &SoundEffect::statusChanged, effect, [effect, &pending]() {
        if (effect->status() == SoundEffect::Error) {
            log::warn("AUDIO", QStringLiteral("cannot load system sound: ") + effect->source().toString());
            pending = false;
        } else if (effect->status() == SoundEffect::Ready && pending) {
            pending = false;
            effect->play();
        }
    });
}

void SystemSound::applySettings() {
    if (!settings_) {
        return;
    }
    const float gain = static_cast<float>(settings_->gain(AudioSettings::System));
#ifdef OPENCRUISE_WITH_ALSA
    // ALSA: システム音の出力先(ALSA の機器名)へ。同じ機器のほかの音とは、アプリ内で混ぜて鳴らす
    const QString alsaDevice = settings_->alsaDevice(AudioSettings::System);
    onAudio([this, gain, alsaDevice]() {
        for (SoundEffect *effect : {click_, start_, alert_, caution_, preview_}) {
            effect->setVolume(gain);
            effect->setOutputDevice(alsaDevice);
        }
    });
#else
    const QAudioDevice device = settings_->device(AudioSettings::System);
    onAudio([this, gain, device]() {
        for (SoundEffect *effect : {click_, start_, alert_, caution_, preview_}) {
            effect->setVolume(gain);
            if (!device.isNull() && effect->audioDevice().id() != device.id()) {
                effect->setAudioDevice(device);
            }
        }
    });
    // MP3 の起動音・試聴(QMediaPlayer)。ALSA のビルドでは使わない(MP3 も効果音の再生器で鳴らす)
    for (QAudioOutput *output : {&startOutput_, &previewOutput_}) {
        output->setVolume(gain);
        if (!device.isNull() && output->device().id() != device.id()) {
            output->setDevice(device);
        }
    }
#endif
}

void SystemSound::playEffect(SoundEffect *effect, bool &pending) {
    // 再生用のスレッドで呼ぶ。鳴らし始めに時間がかかったら、ログに残す(画面は止まらないが、音が遅れる)
    QElapsedTimer timer;
    timer.start();
    switch (effect->status()) {
    case SoundEffect::Ready:
        effect->play();
        if (timer.elapsed() >= 30) {
            log::info("AUDIO", QStringLiteral("starting to play a sound took %1 ms: %2")
                                   .arg(timer.elapsed()).arg(effect->source().fileName()));
        }
        break;
    case SoundEffect::Loading:
        pending = true; // 読み込みが終わったら鳴らす
        break;
    default:
        break; // 読み込みに失敗している(警告は読み込み時に出ている)
    }
}

void SystemSound::play(const QString &name) {
    if (name == QStringLiteral("click")) {
        if (clickMuted_ || sinceClick_.elapsed() < kClickMinIntervalMs) {
            return;
        }
        sinceClick_.restart();
        onAudio([this]() { playEffect(click_, clickPending_); });
    } else if (name == QStringLiteral("start")) {
        if (startMuted_) {
            return;
        }
        if (startUsesPlayer_) {
            startPlayer_.stop();
            startPlayer_.setPosition(0);
            startPlayer_.play();   // 読み込み中なら、読み込みが終わってから鳴る
        } else {
            onAudio([this]() { playEffect(start_, startPending_); });
        }
    } else if (name == QStringLiteral("alert") || name == QStringLiteral("caution")) {
        playCue(name, QVariantMap()); // 設定どおりの 1 クール
    }
}

void SystemSound::stopOpening() {
    if (selectedSound(QStringLiteral("start")) == kOpeningId) {
        onAudio([this]() {
            startPending_ = false;
            start_->stop();
        });
    }
}

void SystemSound::setOpeningShort(bool on) {
    if (on == openingShort_) {
        return;
    }
    openingShort_ = on;
    loadCategory(QStringLiteral("start"));
}

void SystemSound::updateTouchLatch() {
    const bool down = touchDown_ || mouseDown_;
    if (down && !latched_) {
        latched_ = true; // 離れるまで解除しない
        play(QStringLiteral("click"));
    } else if (!down) {
        latched_ = false;
    }
}

bool SystemSound::eventFilter(QObject *watched, QEvent *event) {
    if (!watched->isWindowType()) {
        return false; // ウィンドウに届いたものだけを見る(同じ入力を二重に数えない)
    }
    switch (event->type()) {
    case QEvent::TouchBegin:
    case QEvent::TouchUpdate:
    case QEvent::TouchEnd: {
        bool anyDown = false;
        for (const QEventPoint &point : static_cast<QTouchEvent *>(event)->points()) {
            if (point.state() != QEventPoint::Released) {
                anyDown = true;
            }
        }
        touchDown_ = anyDown;
        updateTouchLatch();
        break;
    }
    case QEvent::TouchCancel:
    case QEvent::ApplicationDeactivate: // 離れたイベントが届かないまま非アクティブになった場合の取りこぼし対策
        touchDown_ = false;
        mouseDown_ = false;
        updateTouchLatch();
        break;
    case QEvent::MouseButtonPress:
    case QEvent::MouseButtonRelease: {
        const auto *mouse = static_cast<QMouseEvent *>(event);
        if (mouse->source() == Qt::MouseEventNotSynthesized && mouse->button() == Qt::LeftButton) {
            mouseDown_ = event->type() == QEvent::MouseButtonPress;
            updateTouchLatch();
        }
        break;
    }
    default:
        break;
    }
    return false;
}

} // namespace opencruise
