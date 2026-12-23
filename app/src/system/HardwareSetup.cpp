/**
 * @file HardwareSetup.cpp
 * @brief 初期セットアップと、機器の認識の状態の実装。
 */
#include "HardwareSetup.h"

#include "audio/AudioSettings.h"
#include "core/Log.h"
#ifdef OPENCRUISE_WITH_ALSA
#include "audio/AlsaAudio.h"
#endif

#include <QFile>
#include <QProcess>
#include <QSettings>
#include <QVariantMap>

#include <algorithm>
#include <cmath>
#include <vector>

namespace opencruise {

namespace {

QSettings openStore() {
    return QSettings(QSettings::IniFormat, QSettings::UserScope, QStringLiteral("OpenCruise"), QStringLiteral("OpenCruise"));
}

const QString kDoneKey = QStringLiteral("setup/done");

} // namespace

HardwareSetup::HardwareSetup(AudioSettings *audio, QObject *parent) : QObject(parent), audio_(audio) {
    done_ = openStore().value(kDoneKey, false).toBool();
    status_ = readStatus();
    rebuild();
    log::info("SETUP", QStringLiteral("initial setup: %1; hardware report: %2")
                           .arg(done_ ? QStringLiteral("done") : QStringLiteral("not done yet"),
                                status_.isEmpty() ? QStringLiteral("none") : QStringLiteral("chromebook=%1 platform=%2 audio=%3")
                                                                                 .arg(value("chromebook"), value("platform"), value("audio"))));
    poll_.setInterval(2000);
    connect(&poll_, &QTimer::timeout, this, &HardwareSetup::reload);
    poll_.start();
    micTimer_.setInterval(60);
    connect(&micTimer_, &QTimer::timeout, this, [this]() {
        // 振幅を、-50 dB = 0、0 dB = 1 の目盛りに直す(小さな声でも動きが見えるように)。下がるときはゆっくり
        const int raw = micRaw_.exchange(0);
        const qreal db = raw > 0 ? 20.0 * std::log10(raw / 32768.0) : -120.0;
        const qreal now = std::clamp((db + 50.0) / 50.0, 0.0, 1.0);
        micLevel_ = std::max(now, micLevel_ * 0.82);
        micPeak_ = std::max(micPeak_, now);
        emit micChanged();
    });
}

HardwareSetup::~HardwareSetup() { stopMicTest(); }

HardwareSetup::Status HardwareSetup::readStatus() {
    Status out;
    const QString path = qEnvironmentVariable("OPENCRUISE_HW_STATUS", QStringLiteral("/run/opencruise-hw/status"));
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) return out;
    const QString text = QString::fromUtf8(file.read(64 * 1024));
    for (const QString &line : text.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
        const qsizetype eq = line.indexOf(QLatin1Char('='));
        if (eq > 0) out[line.left(eq)] << line.mid(eq + 1).trimmed();
    }
    return out;
}

void HardwareSetup::reload() {
    const Status next = readStatus();
    if (next == status_) return;
    status_ = next;
    rebuild();
    emit changed();
}

QString HardwareSetup::machine() const {
    const QString vendor = value("vendor"), product = value("product"), platform = value("platform_name");
    QString s = product.startsWith(vendor, Qt::CaseInsensitive) ? product : (vendor + QLatin1Char(' ') + product).trimmed();
    if (s.isEmpty()) s = QStringLiteral("不明な PC");
    if (chromebook()) s += QStringLiteral("(Chromebook%1)").arg(platform.isEmpty() ? QString() : QStringLiteral("、") + platform);
    return s;
}

QString HardwareSetup::audioDriver() const {
    const QString d = value("driver");
    if (d == QLatin1String("sof")) return QStringLiteral("SOF");
    if (d == QLatin1String("avs")) return QStringLiteral("AVS");
    if (d == QLatin1String("sst")) return QStringLiteral("SST");
    if (d == QLatin1String("legacy")) return QStringLiteral("HDA");
    return d.isEmpty() ? QString() : QStringLiteral("自動");
}

void HardwareSetup::rebuild() {
    items_.clear();
    audioState_.clear();
    audioNote_.clear();
    if (status_.isEmpty()) return;

    // ---- 音 ----
    const QString audio = value("audio"), cards = value("audio_cards"), codecs = value("codecs");
    QString detail = cards.isEmpty() ? QStringLiteral("見つかりません") : QString(cards).replace(QLatin1Char(';'), QStringLiteral("、"));
    if (!codecs.isEmpty()) detail += QStringLiteral(" / チップ: ") + codecs;
    if (audio == QLatin1String("ok")) {
        audioState_ = QStringLiteral("ok");
    } else if (audio == QLatin1String("noanalog")) {
        audioState_ = QStringLiteral("warn");
        audioNote_ = QStringLiteral("スピーカー・ヘッドホンの機器が見つかりません(HDMI だけ、または未対応の音声チップです)。USB の音声機器をつなぐと使えます。");
    } else {
        audioState_ = QStringLiteral("none");
        audioNote_ = QStringLiteral("音の機器が見つかりません。USB の音声機器をつなぐと使えます。");
    }
    if (!value("speaker_blocked").isEmpty()) {
        audioState_ = QStringLiteral("warn");
        audioNote_ = QStringLiteral("この Chromebook の内蔵スピーカーは、音量を抑える仕組みが無く、大きな音で壊れるおそれがあるため、使わない設定にしています。"
                                    "ヘッドホン端子・HDMI・USB の音は使えます。");
    }
    if (value("me_disabled") == QLatin1String("yes")) {
        audioState_ = QStringLiteral("none");
        audioNote_ = QStringLiteral("Intel ME が無効になっているため、内蔵の音は使えません。ファームウェア(UEFI)の設定で ME を有効にしてください。");
    }
    if (value("platform") == QLatin1String("amd") && audioState_ != QLatin1String("ok"))
        audioNote_ = QStringLiteral("AMD の Chromebook の内蔵の音には対応していません。USB の音声機器をつなぐと使えます。");
    const QString ucm = value("ucm_problem");
    if (!ucm.isEmpty()) {
        if (audioState_ == QLatin1String("ok")) audioState_ = QStringLiteral("warn");
        audioNote_ += (audioNote_.isEmpty() ? QString() : QStringLiteral("\n"))
                      + QStringLiteral("音の経路の設定(UCM)が一部できていません: %1。音が出るか、下のテストで確かめてください。").arg(ucm);
    }
    items_ << QVariantMap{{QStringLiteral("icon"), QStringLiteral("volume_up")}, {QStringLiteral("title"), QStringLiteral("音")},
                          {QStringLiteral("state"), audioState_}, {QStringLiteral("detail"), detail}};

    // ---- そのほか: 「ok 名前」「nodriver 番号」「none」 ----
    const auto add = [this](const char *key, const QString &icon, const QString &title, const QString &noneText, bool optional) {
        const QString v = value(key);
        if (v.isEmpty()) return;
        const QString state = v.section(QLatin1Char(' '), 0, 0), name = v.section(QLatin1Char(' '), 1).trimmed();
        QString text = noneText, st = optional ? QStringLiteral("none") : QStringLiteral("warn");
        if (state == QLatin1String("ok")) {
            st = QStringLiteral("ok");
            text = name.isEmpty() ? QStringLiteral("使えます") : QString(name).replace(QStringLiteral("; "), QStringLiteral("、")).remove(QLatin1Char(';'));
        } else if (state == QLatin1String("nodriver")) {
            st = QStringLiteral("warn");
            text = QStringLiteral("機器はありますが、ドライバーかファームウェアが足りません(%1)").arg(name);
        }
        items_ << QVariantMap{{QStringLiteral("icon"), icon}, {QStringLiteral("title"), title},
                              {QStringLiteral("state"), st}, {QStringLiteral("detail"), text}};
    };
    add("display", QStringLiteral("monitor"), QStringLiteral("画面"), QStringLiteral("つながっている画面が分かりません"), true);
    add("backlight", QStringLiteral("brightness_medium"), QStringLiteral("画面の明るさ"), QStringLiteral("バックライトを直接は変えられません(暗い幕で調整します)"), true);
    add("touch", QStringLiteral("touch_app"), QStringLiteral("タッチパネル"), QStringLiteral("見つかりません"), true);
    add("wifi", QStringLiteral("wifi"), QStringLiteral("Wi-Fi"), QStringLiteral("見つかりません"), true);
    add("bluetooth", QStringLiteral("bluetooth"), QStringLiteral("Bluetooth"), QStringLiteral("見つかりません"), true);
    add("camera", QStringLiteral("videocam"), QStringLiteral("カメラ"), QStringLiteral("つながっていません"), true);
}

void HardwareSetup::setDone(bool done) {
    if (done == done_) {
        emit doneChanged();   // --open-setup で開いたとき(済みのまま)も、画面を閉じる
        return;
    }
    done_ = done;
    openStore().setValue(kDoneKey, done);
    log::info("SETUP", done ? QStringLiteral("initial setup finished") : QStringLiteral("initial setup will be shown again"));
    emit doneChanged();
}

void HardwareSetup::finish() {
    stopMicTest();
    setDone(true);
}

void HardwareSetup::reset() { setDone(false); }

void HardwareSetup::rescan() {
    if (busy_) return;
    busy_ = true;
    emit changed();
    auto *p = new QProcess(this);
    const auto end = [this, p](bool ok, const QString &err) {
        p->deleteLater();
        if (!ok) log::warn("SETUP", QStringLiteral("hardware report could not be refreshed: %1").arg(err));
        busy_ = false;
        status_ = readStatus();
        rebuild();
        emit changed();
    };
    connect(p, &QProcess::finished, this, [p, end](int code, QProcess::ExitStatus st) {
        end(st == QProcess::NormalExit && code == 0, QString::fromUtf8(p->readAllStandardError()).trimmed());
    });
    connect(p, &QProcess::errorOccurred, this, [p, end](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) end(false, p->errorString());
    });
    QTimer::singleShot(20000, p, [p]() { p->kill(); });
    p->start(QStringLiteral("systemctl"), {QStringLiteral("--no-ask-password"), QStringLiteral("start"),
                                           QStringLiteral("opencruise-hwsetup-report.service")});
}

bool HardwareSetup::canTest() const { return AudioSettings::usesAlsa(); }

void HardwareSetup::playTest(const QString &channel) {
#ifdef OPENCRUISE_WITH_ALSA
    // 0.9 秒の短い和音(-14 dB)。始めと終わりをなめらかにして、プツッという音を出さない
    const int frames = alsa::kRate * 9 / 10, fade = alsa::kRate / 25;
    const bool left = channel != QLatin1String("right"), right = channel != QLatin1String("left");
    auto pcm = std::make_shared<std::vector<int16_t>>(static_cast<size_t>(frames) * alsa::kChannels);
    for (int i = 0; i < frames; ++i) {
        const double t = static_cast<double>(i) / alsa::kRate;
        const double env = std::min({1.0, static_cast<double>(i) / fade, static_cast<double>(frames - i) / fade}) * std::exp(-1.6 * t);
        const double s = (std::sin(2 * M_PI * 523.25 * t) + std::sin(2 * M_PI * 659.25 * t)) * 0.5 * 0.2 * env;
        const auto v = static_cast<int16_t>(std::lround(s * 32767.0));
        (*pcm)[static_cast<size_t>(i) * 2] = left ? v : int16_t{0};
        (*pcm)[static_cast<size_t>(i) * 2 + 1] = right ? v : int16_t{0};
    }
    if (clip_ && clipOutput_) clipOutput_->remove(clip_);
    clip_ = std::make_shared<alsa::ClipSource>(pcm, 1);
    clip_->gain = static_cast<float>(audio_->gain(AudioSettings::System));
    const QString device = audio_->alsaDevice(AudioSettings::System);
    clipOutput_ = alsa::outputFor(device);
    clipOutput_->add(clip_);
    log::info("SETUP", QStringLiteral("test sound (%1) on %2").arg(channel, device));
#else
    Q_UNUSED(channel);
#endif
}

void HardwareSetup::startMicTest() {
#ifdef OPENCRUISE_WITH_ALSA
    stopMicTest();
    micError_.clear();
    micLevel_ = micPeak_ = 0;
    micRaw_ = 0;
    capture_ = std::make_unique<alsa::Capture>(
        audio_->alsaMicDevice(),
        [this](const QByteArray &pcm) {
            const auto *s = reinterpret_cast<const int16_t *>(pcm.constData());
            int peak = 0;
            for (qsizetype i = 0; i < pcm.size() / 2; ++i) peak = std::max(peak, std::abs(static_cast<int>(s[i])));
            int cur = micRaw_.load();
            while (peak > cur && !micRaw_.compare_exchange_weak(cur, peak)) {}
        },
        [this](const QString &error) {   // 録音のスレッドから呼ばれる
            QMetaObject::invokeMethod(this, [this, error]() {
                log::warn("SETUP", QStringLiteral("microphone test stopped: %1").arg(error));
                stopMicTest();
                micError_ = QStringLiteral("録音が止まりました");
                emit micChanged();
            }, Qt::QueuedConnection);
        });
    if (!capture_->start()) {
        log::warn("SETUP", QStringLiteral("microphone test failed: %1").arg(capture_->error()));
        capture_.reset();
        micError_ = QStringLiteral("マイクを開けませんでした(Android Auto が使っている、または機器がありません)");
        emit micChanged();
        return;
    }
    micTesting_ = true;
    micTimer_.start();
    emit micChanged();
#endif
}

void HardwareSetup::stopMicTest() {
#ifdef OPENCRUISE_WITH_ALSA
    if (!micTesting_) return;
    micTimer_.stop();
    capture_.reset();
    micTesting_ = false;
    micLevel_ = 0;
    emit micChanged();
#endif
}

} // namespace opencruise
