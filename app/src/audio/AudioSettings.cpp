/**
 * @file AudioSettings.cpp
 * @brief AudioSettings の実装。
 */
#include "AudioSettings.h"

#include <algorithm>
#include <cmath>
#include <utility>

#include <QSettings>
#include <QSysInfo>

#include "core/Log.h"
#include "system/HardwareSetup.h"

#ifdef OPENCRUISE_WITH_ALSA
#include "AlsaAudio.h"
#endif

namespace opencruise {

namespace {

QSettings openStore() {
    return QSettings(QSettings::IniFormat, QSettings::UserScope, QStringLiteral("OpenCruise"),
                     QStringLiteral("OpenCruise"));
}

/// 保存キーに使うグループ名
QString keyName(AudioSettings::Group group) {
    switch (group) {
    case AudioSettings::Map: return QStringLiteral("map");
    case AudioSettings::Music: return QStringLiteral("music");
    default: return QStringLiteral("system");
    }
}

QString displayName(AudioSettings::Group group) {
    switch (group) {
    case AudioSettings::Map: return QStringLiteral("マップ音声");
    case AudioSettings::Music: return QStringLiteral("音楽音声");
    default: return QStringLiteral("システム");
    }
}

/// OpenCruise 専用 OS(yocto/ のディストロ opencruise-os)で動いているか。/etc/os-release の ID(opencruise-os)か名前(OpenCruise Linux)で見る。
/// アプリだけを更新(.ocapp)した場合も同じように見分けられるよう、OS 側の設定(環境変数など)には頼らない
bool isOpenCruiseOs() {
    return QSysInfo::productType() == QLatin1String("opencruise-os") ||
           QSysInfo::prettyProductName().startsWith(QLatin1String("OpenCruise"), Qt::CaseInsensitive);
}

} // namespace

AudioSettings::AudioSettings(QObject *parent) : QObject(parent) {
    const QSettings store = openStore();
    masterVolume_ = std::clamp(store.value(QStringLiteral("audio/masterVolume"), 100).toInt(), 0, 100);
    for (int i = 0; i < GroupCount; ++i) {
        const Group group = static_cast<Group>(i);
        volumes_[i] = std::clamp(store.value(QStringLiteral("audio/%1Volume").arg(keyName(group)), 100).toInt(), 0, 100);
        // 機器の id は任意のバイト列のため、Base64 で保存する
        selectedIds_[i] = QByteArray::fromBase64(
            store.value(QStringLiteral("audio/%1Device").arg(keyName(group)), QString()).toString().toLatin1());
    }

    outputs_ = QMediaDevices::audioOutputs();
    outputNames_ << QStringLiteral("システム既定");
    for (const QAudioDevice &dev : std::as_const(outputs_)) {
        outputNames_ << dev.description();
    }
#ifdef OPENCRUISE_WITH_ALSA
    log::info("AUDIO", QStringLiteral("audio backend: ALSA direct (mixed in the app)"));
#else
    log::info("AUDIO", QStringLiteral("audio backend: Qt Multimedia (built without ALSA)"));
#endif
    log::info("AUDIO", QStringLiteral("found %1 output devices").arg(outputs_.size()));

    connect(&mediaDevices_, &QMediaDevices::audioOutputsChanged, this, [this]() { refreshOutputs(); });

    micEnabled_ = store.value(QStringLiteral("audio/micEnabled"), true).toBool();
    selectedMicId_ = QByteArray::fromBase64(store.value(QStringLiteral("audio/micDevice"), QString()).toString().toLatin1());
    inputs_ = QMediaDevices::audioInputs();
    inputNames_ << QStringLiteral("システム既定");
    for (const QAudioDevice &dev : std::as_const(inputs_)) {
        inputNames_ << dev.description();
    }
    log::info("AUDIO", QStringLiteral("found %1 input devices").arg(inputs_.size()));
    connect(&mediaDevices_, &QMediaDevices::audioInputsChanged, this, [this]() { refreshInputs(); });

#ifdef OPENCRUISE_WITH_ALSA
    // ALSA で直接鳴らす: 一覧は ALSA の機器(Qt の一覧は使わない)
    for (int i = 0; i < GroupCount; ++i) {
        alsaSelected_[i] = store.value(QStringLiteral("audio/%1Alsa").arg(keyName(static_cast<Group>(i)))).toString();
    }
    alsaMicSelected_ = store.value(QStringLiteral("audio/micAlsa")).toString();
    refreshAlsa();
    cardWatch_.setInterval(2000);
    connect(&cardWatch_, &QTimer::timeout, this, [this]() {
        // 調べた機器の結果は、カードが現れた少し後に書かれるので、それも見る
        if (alsa::cardsSignature() != cardSignature_ || readHardware() != QStringList{hwSpeaker_, hwHeadphones_, hwMic_}) refreshAlsa();
    });
    cardWatch_.start();
    // 出口の既定: OpenCruise 専用 OS は「挿したら切り替え」。Chromebook などは、起動直後の音の設定が不定で、スピーカーと
    // ヘッドホンの両方から出たり、どちらも出なかったりするため、使う出口(ヘッドホンを挿していればヘッドホン、なければスピーカー)
    // だけを入れて、ほかを切る。それ以外の環境(開発用の PC など)は「変えない」。設定画面で選んだ値があれば、それを使う
    outputRoute_ = std::clamp(store.value(QStringLiteral("audio/outputRoute"), isOpenCruiseOs() ? 1 : 0).toInt(), 0, 4);
    applyRoute();
    // 「挿したら切り替え」と、設定画面の表示(差し込み・今の出口)のため、1 秒ごとに見る(開いて読むだけなので軽い)
    jackWatch_.setInterval(1000);
    connect(&jackWatch_, &QTimer::timeout, this, [this]() { applyRoute(); });
    jackWatch_.start();
#endif
}

void AudioSettings::setOutputRoute(int mode) {
    mode = std::clamp(mode, 0, 4);
    if (mode == outputRoute_) return;
    outputRoute_ = mode;
    openStore().setValue(QStringLiteral("audio/outputRoute"), mode);
    log::info("AUDIO", QStringLiteral("output route: %1").arg(mode));
    emit outputRouteChanged();
    applyRoute();
}

QStringList AudioSettings::readHardware() {
    const HardwareSetup::Status st = HardwareSetup::readStatus();
    return {st.value(QStringLiteral("speaker")).value(0), st.value(QStringLiteral("headphones")).value(0),
            st.value(QStringLiteral("mic")).value(0)};
}

void AudioSettings::announceAutoOutput() {
    const QString now = autoOutput();
    if (now == autoAnnounced_) return;
    autoAnnounced_ = now;
    log::info("AUDIO", QStringLiteral("automatic output: %1").arg(now));
    for (int i = 0; i < GroupCount; ++i) {
        if (alsaDevice(static_cast<Group>(i)) == now) emit deviceChangedFor(i);
    }
}

QString AudioSettings::autoOutput() const {
    if (hwSpeaker_.isEmpty() && hwHeadphones_.isEmpty()) return QStringLiteral("default");
    if (hwSpeaker_.isEmpty()) return hwHeadphones_;
    if (!splitOutputs()) return hwSpeaker_;
    if (outputRoute_ == 2) return hwSpeaker_;                       // スピーカーだけ
    if (outputRoute_ == 3) return hwHeadphones_;                    // ヘッドホンだけ
    return autoPlugged_ == 1 ? hwHeadphones_ : hwSpeaker_;          // 挿したら切り替え(差し込みが分からなければスピーカー)
}

void AudioSettings::applyRoute() {
#ifdef OPENCRUISE_WITH_ALSA
    if (splitOutputs()) {
        // スピーカーとヘッドホンが別々の PCM: 差し込みが変わったら、出力先を選んでいないグループの出力先を切り替える
        const int plugged = alsa::headphonePlugged(hwHeadphones_);
        if (plugged != autoPlugged_) {
            autoPlugged_ = plugged;
            if (!routeAvailable_)
                log::info("AUDIO", QStringLiteral("headphone jack: %1").arg(plugged == 1 ? QStringLiteral("plugged in") : plugged == 0 ? QStringLiteral("unplugged") : QStringLiteral("state unknown")));
        }
    }
    announceAutoOutput();
    const alsa::OutputRouteState st = alsa::applyOutputRoute(outputRoute_, splitOutputs() ? alsa::cardOf(hwSpeaker_) : QString());
    if (st.plugged != headphonePlugged_ && st.available)
        log::info("AUDIO", QStringLiteral("headphone %1").arg(st.plugged == 1 ? QStringLiteral("plugged in") : st.plugged == 0 ? QStringLiteral("unplugged") : QStringLiteral("state unknown")));
    if (st.available != routeAvailable_ || st.cards != routeCards_ || st.plugged != headphonePlugged_
        || st.speakerOn != speakerOn_ || st.headphoneOn != headphoneOn_) {
        routeAvailable_ = st.available;
        routeCards_ = st.cards;
        headphonePlugged_ = st.plugged;
        speakerOn_ = st.speakerOn;
        headphoneOn_ = st.headphoneOn;
        emit outputRouteStateChanged();
    }
#endif
}

bool AudioSettings::usesAlsa() {
#ifdef OPENCRUISE_WITH_ALSA
    return true;
#else
    return false;
#endif
}

QString AudioSettings::alsaDevice(Group group) const {
    const QString &id = alsaSelected_[group];
    return !id.isEmpty() && alsaOutputIds_.contains(id) ? id : autoOutput();
}

QString AudioSettings::alsaMicDevice() const {
    return !alsaMicSelected_.isEmpty() && alsaInputIds_.contains(alsaMicSelected_) ? alsaMicSelected_
           : hwMic_.isEmpty() ? QStringLiteral("default") : hwMic_;
}

void AudioSettings::refreshAlsa() {
#ifdef OPENCRUISE_WITH_ALSA
    QString before[GroupCount];
    for (int i = 0; i < GroupCount; ++i) before[i] = alsaDevice(static_cast<Group>(i));
    const QString micBefore = alsaMicDevice();
    cardSignature_ = alsa::cardsSignature();
    const QStringList hw = readHardware();
    hwSpeaker_ = hw[0];
    hwHeadphones_ = hw[1];
    hwMic_ = hw[2];
    if (splitOutputs()) autoPlugged_ = alsa::headphonePlugged(hwHeadphones_);
    alsaOutputIds_.clear();
    alsaInputIds_.clear();
    // 調べた機器があるときは「自動」(ALSA の default ではなく、その機器を使う)
    QStringList outNames{hwSpeaker_.isEmpty() && hwHeadphones_.isEmpty() ? QStringLiteral("システム既定")
                         : splitOutputs() ? QStringLiteral("自動(スピーカー。挿したらヘッドホン)") : QStringLiteral("自動(この PC に合わせる)")};
    QStringList inNames{hwMic_.isEmpty() ? QStringLiteral("システム既定") : QStringLiteral("自動(この PC に合わせる)")};
    for (const alsa::DeviceInfo &d : alsa::outputDevices()) {
        alsaOutputIds_ << d.id;
        outNames << d.name;
    }
    for (const alsa::DeviceInfo &d : alsa::inputDevices()) {
        alsaInputIds_ << d.id;
        inNames << d.name;
    }
    // ログは英語にそろえるため、表示名(日本語)ではなく ALSA の機器名を出す
    log::info("AUDIO", QStringLiteral("ALSA outputs: %1 / inputs: %2")
                           .arg(alsaOutputIds_.join(QStringLiteral(", ")), alsaInputIds_.join(QStringLiteral(", "))));
    if (outNames != outputNames_) {
        outputNames_ = outNames;
        emit outputsChanged();
    }
    if (inNames != inputNames_) {
        inputNames_ = inNames;
        emit inputsChanged();
    }
    emit devicesChanged();
    for (int i = 0; i < GroupCount; ++i) {
        if (alsaDevice(static_cast<Group>(i)) != before[i]) emit deviceChangedFor(i);
    }
    if (alsaMicDevice() != micBefore) emit micChanged();
    if (autoAnnounced_ != autoOutput()) {
        autoAnnounced_ = autoOutput();   // 知らせるのは上で済んでいる
        log::info("AUDIO", QStringLiteral("automatic output: %1").arg(autoAnnounced_));
    }
#endif
}

AudioSettings::Group AudioSettings::groupForKind(int kind) {
    switch (kind) {
    case 1: return Music;
    case 2: return Map;
    default: return System; // 0 (Android Auto のシステム音)
    }
}

double AudioSettings::individualGain(Group group) const {
    const double linear = volumes_[group] / 100.0;
    return linear * linear;
}

double AudioSettings::masterGain() const {
    const double linear = masterVolume_ / 100.0;
    return linear * linear;
}

double AudioSettings::gain(Group group) const {
    // 個別 × マスターを、ここ 1 か所だけで合成する
    return individualGain(group) * masterGain();
}

void AudioSettings::setMasterVolume(int volume) {
    volume = std::clamp(volume, 0, 100);
    if (volume == masterVolume_) {
        return;
    }
    masterVolume_ = volume;
    openStore().setValue(QStringLiteral("audio/masterVolume"), volume);
    emit masterVolumeChanged();
    // 再生中の出力へ反映させるため、全グループの音量が変わったものとして通知する(個別の設定値そのものは変わらない)
    for (int i = 0; i < GroupCount; ++i) {
        emit volumeChangedFor(i);
    }
}

void AudioSettings::adjustMasterVolume(int delta) {
    setMasterVolume(masterVolume_ + delta);
}

void AudioSettings::setVolume(Group group, int volume) {
    volume = std::clamp(volume, 0, 100);
    if (volume == volumes_[group]) {
        return;
    }
    volumes_[group] = volume;
    openStore().setValue(QStringLiteral("audio/%1Volume").arg(keyName(group)), volume);
    emit volumesChanged();
    emit volumeChangedFor(static_cast<int>(group));
}

QByteArray AudioSettings::resolvedId(Group group) const {
    if (!selectedIds_[group].isEmpty()) {
        for (const QAudioDevice &dev : outputs_) {
            if (dev.id() == selectedIds_[group]) {
                return dev.id();
            }
        }
    }
    return QMediaDevices::defaultAudioOutput().id();
}

int AudioSettings::deviceIndex(Group group) const {
#ifdef OPENCRUISE_WITH_ALSA
    return alsaOutputIds_.indexOf(alsaSelected_[group]) + 1;   // 見つからなければ 0(システム既定)
#endif
    if (selectedIds_[group].isEmpty()) {
        return 0;
    }
    for (int i = 0; i < outputs_.size(); ++i) {
        if (outputs_[i].id() == selectedIds_[group]) {
            return i + 1;
        }
    }
    return 0; // 保存した機器が未接続の間はシステム既定で鳴らす(選択は保持し、再接続で戻る)
}

QAudioDevice AudioSettings::device(Group group) const {
    const int index = deviceIndex(group);
    if (index > 0) {
        return outputs_[index - 1];
    }
    return QMediaDevices::defaultAudioOutput();
}

void AudioSettings::setDeviceIndex(Group group, int index) {
#ifdef OPENCRUISE_WITH_ALSA
    if (index < 0 || index > alsaOutputIds_.size()) {
        return;
    }
    {
        const QString id = index == 0 ? QString() : alsaOutputIds_[index - 1];
        if (id == alsaSelected_[group]) {
            return;
        }
        const QString before = alsaDevice(group);
        alsaSelected_[group] = id;
        openStore().setValue(QStringLiteral("audio/%1Alsa").arg(keyName(group)), id);
        log::info("AUDIO", QStringLiteral("%1 output: %2").arg(keyName(group), id.isEmpty() ? QStringLiteral("default") : id));
        emit devicesChanged();
        if (alsaDevice(group) != before) emit deviceChangedFor(static_cast<int>(group));
        return;
    }
#endif
    if (index < 0 || index > outputs_.size()) {
        return;
    }
    const QByteArray id = index == 0 ? QByteArray() : outputs_[index - 1].id();
    if (id == selectedIds_[group]) {
        return;
    }
    selectedIds_[group] = id;
    openStore().setValue(QStringLiteral("audio/%1Device").arg(keyName(group)), QString::fromLatin1(id.toBase64()));
    log::info("AUDIO", QStringLiteral("%1 output: %2")
                           .arg(keyName(group), index == 0 ? QStringLiteral("system default") : outputNames_.value(index)));
    emit devicesChanged();
    emit deviceChangedFor(static_cast<int>(group));
}

void AudioSettings::refreshOutputs() {
#ifdef OPENCRUISE_WITH_ALSA
    refreshAlsa();   // Qt の一覧は使わない
    return;
#endif
    QByteArray before[GroupCount];
    for (int i = 0; i < GroupCount; ++i) {
        before[i] = resolvedId(static_cast<Group>(i));
    }

    outputs_ = QMediaDevices::audioOutputs();
    outputNames_.clear();
    outputNames_ << QStringLiteral("システム既定");
    for (const QAudioDevice &dev : std::as_const(outputs_)) {
        outputNames_ << dev.description();
    }
    log::info("AUDIO", QStringLiteral("output devices changed (%1)").arg(outputs_.size()));
    emit outputsChanged();
    emit devicesChanged(); // 番号が指す機器がずれた可能性があるので、選択表示も更新させる

    for (int i = 0; i < GroupCount; ++i) {
        if (resolvedId(static_cast<Group>(i)) != before[i]) {
            emit deviceChangedFor(i);
        }
    }
}

void AudioSettings::setMicEnabled(bool enabled) {
    if (enabled == micEnabled_) {
        return;
    }
    micEnabled_ = enabled;
    openStore().setValue(QStringLiteral("audio/micEnabled"), enabled);
    log::info("AUDIO", QStringLiteral("microphone: %1").arg(enabled ? QStringLiteral("on") : QStringLiteral("off")));
    emit micChanged();
}

int AudioSettings::micDeviceIndex() const {
#ifdef OPENCRUISE_WITH_ALSA
    return alsaInputIds_.indexOf(alsaMicSelected_) + 1;
#endif
    if (selectedMicId_.isEmpty()) {
        return 0;
    }
    for (int i = 0; i < inputs_.size(); ++i) {
        if (inputs_[i].id() == selectedMicId_) {
            return i + 1;
        }
    }
    return 0; // 保存した機器が未接続の間はシステム既定を使う(選択は保持し、再接続で戻る)
}

QAudioDevice AudioSettings::micDevice() const {
    const int index = micDeviceIndex();
    if (index > 0) {
        return inputs_[index - 1];
    }
    return QMediaDevices::defaultAudioInput();
}

void AudioSettings::setMicDeviceIndex(int index) {
#ifdef OPENCRUISE_WITH_ALSA
    if (index < 0 || index > alsaInputIds_.size()) {
        return;
    }
    {
        const QString id = index == 0 ? QString() : alsaInputIds_[index - 1];
        if (id == alsaMicSelected_) {
            return;
        }
        alsaMicSelected_ = id;
        openStore().setValue(QStringLiteral("audio/micAlsa"), id);
        log::info("AUDIO", QStringLiteral("microphone input: %1").arg(id.isEmpty() ? QStringLiteral("default") : id));
        emit micChanged();
        return;
    }
#endif
    if (index < 0 || index > inputs_.size()) {
        return;
    }
    const QByteArray id = index == 0 ? QByteArray() : inputs_[index - 1].id();
    if (id == selectedMicId_) {
        return;
    }
    selectedMicId_ = id;
    openStore().setValue(QStringLiteral("audio/micDevice"), QString::fromLatin1(id.toBase64()));
    log::info("AUDIO", QStringLiteral("microphone input: %1").arg(index == 0 ? QStringLiteral("system default") : inputNames_.value(index)));
    emit micChanged();
}

void AudioSettings::refreshInputs() {
#ifdef OPENCRUISE_WITH_ALSA
    refreshAlsa();
    return;
#endif
    inputs_ = QMediaDevices::audioInputs();
    inputNames_.clear();
    inputNames_ << QStringLiteral("システム既定");
    for (const QAudioDevice &dev : std::as_const(inputs_)) {
        inputNames_ << dev.description();
    }
    log::info("AUDIO", QStringLiteral("input devices changed (%1)").arg(inputs_.size()));
    emit inputsChanged();
    emit micChanged(); // 番号が指す機器がずれた/選んだ機器が現れた・消えた可能性があるので、録音側にも見直させる
}

} // namespace opencruise
