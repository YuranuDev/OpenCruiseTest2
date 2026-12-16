/**
 * @file CameraStudio.h
 * @brief カメラ画面(OBS のように、カメラ・日時・車の値・文字を 1 枚の画面に置いて録画する)。
 *
 * QML へは context property `cameraStudio` として公開する。画面は CameraStudioScreen.qml、設定は
 * 設定 > カメラ・録画(SettingsPageRecording.qml)。
 *
 * シーン(sceneJson): 置いた物の一覧(StudioScene.h の StudioItem。JSON の配列)。QSettings の studio/scene に保存する。
 * カメラ:
 *  - シーンにあるカメラ(機器 id ごとに 1 台)を、カメラ画面を開いている間(previewActive)と録画中だけ動かす
 *  - 1 台ずつ専用スレッドの StudioCameraWorker で動かす(開く・止めるで画面を固めない)
 *  - カメラの解像度・fps はシーンのカメラごとに決める(camWidth / camHeight / camFps。0 なら自動 = 1280x720 以下で最大)。
 *    同じ機器を 2 回置いたときは、先に置いた方の形式を使う
 *  - バックカメラと同じ機器は同時には開けない(後から開いた方がエラーになる)
 * 録画(動画):
 *  - 解像度・fps・ビットレートは、プリセット(videoPreset)か手動(videoManual + manual*)
 *  - 保存先(storageMode): 0 = 本体に保存してから USB メモリへ書き出す / 1 = 最初から USB メモリに保存する
 *  - 本体の保存先は ~/Videos/OpenCruise(OPENCRUISE_RECORD_DIR で変えられる)。USB は /run/opencruise-usb/<機器>/OpenCruise/
 *  - segmentMinutes > 0 なら、その分ごとにファイルを分ける
 *  - 空きが 300 MB を切ったら止める
 * 書き出し: 本体の録画を USB メモリへコピーする(別スレッド。進み具合は exportProgress)。deleteAfterExport なら本体から消す。
 * 取り外し: ejectUsb() で opencruise-usb-mount@<機器>.service を止める(polkit で opencruise ユーザーに許可)。
 * ログは [STUDIO] に英語で出す。
 */
#pragma once

#include <QCameraDevice>
#include <QHash>
#include <QList>
#include <QMediaDevices>
#include <QObject>
#include <QPointer>
#include <QString>
#include <QStringList>
#include <QThread>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>
#include <QVideoSink>

#include <atomic>
#include <memory>

#include "StudioScene.h"

namespace opencruise {

class StudioCameraWorker;
class StudioRecorder;

class CameraStudio : public QObject {
    Q_OBJECT
    /** 録画できるか(GStreamer つきでビルドし、H.264 エンコーダーと mp4mux がある) */
    Q_PROPERTY(bool available READ available CONSTANT)
    /** 使う H.264 エンコーダーの名前(無ければ空) */
    Q_PROPERTY(QString encoderName READ encoderName CONSTANT)
    /** カメラの一覧 [{ id, name, formats: [{ width, height, fps, label }] }] */
    Q_PROPERTY(QVariantList devices READ devices NOTIFY devicesChanged)
    /** シーン(置いた物の一覧の JSON) */
    Q_PROPERTY(QString sceneJson READ sceneJson WRITE setSceneJson NOTIFY sceneJsonChanged)
    /** カメラ画面を開いているか(QML が設定する。開いている間と録画中だけカメラを動かす) */
    Q_PROPERTY(bool previewActive READ previewActive WRITE setPreviewActive NOTIFY previewActiveChanged)
    /** カメラ(機器 id)ごとの状態 { id: "starting" / "active" / "off" / "error" / "missing" } */
    Q_PROPERTY(QVariantMap cameraStates READ cameraStates NOTIFY cameraStatesChanged)

    /** 動画のプリセット [{ id, label, width, height, fps, bitrate }] */
    Q_PROPERTY(QVariantList presets READ presets CONSTANT)
    Q_PROPERTY(QString videoPreset READ videoPreset WRITE setVideoPreset NOTIFY videoChanged)
    Q_PROPERTY(bool videoManual READ videoManual WRITE setVideoManual NOTIFY videoChanged)
    Q_PROPERTY(int manualWidth READ manualWidth WRITE setManualWidth NOTIFY videoChanged)
    Q_PROPERTY(int manualHeight READ manualHeight WRITE setManualHeight NOTIFY videoChanged)
    Q_PROPERTY(int manualFps READ manualFps WRITE setManualFps NOTIFY videoChanged)
    Q_PROPERTY(int manualBitrate READ manualBitrate WRITE setManualBitrate NOTIFY videoChanged)
    /** 実際に使う動画の形式(プリセットか手動) */
    Q_PROPERTY(int videoWidth READ videoWidth NOTIFY videoChanged)
    Q_PROPERTY(int videoHeight READ videoHeight NOTIFY videoChanged)
    Q_PROPERTY(int videoFps READ videoFps NOTIFY videoChanged)
    Q_PROPERTY(int videoBitrate READ videoBitrate NOTIFY videoChanged)

    /** 保存先。0 = 本体に保存してから書き出す / 1 = 最初から USB メモリへ */
    Q_PROPERTY(int storageMode READ storageMode WRITE setStorageMode NOTIFY storageChanged)
    /** ファイルを分ける間隔(分。0 = 分けない) */
    Q_PROPERTY(int segmentMinutes READ segmentMinutes WRITE setSegmentMinutes NOTIFY storageChanged)
    /** 書き出したら本体から消す */
    Q_PROPERTY(bool deleteAfterExport READ deleteAfterExport WRITE setDeleteAfterExport NOTIFY storageChanged)

    Q_PROPERTY(bool recording READ recording NOTIFY recordingChanged)
    /** 録画を始めてからの秒数 */
    Q_PROPERTY(double recordSeconds READ recordSeconds NOTIFY recordProgressChanged)
    /** 今書いているファイル */
    Q_PROPERTY(QString recordFile READ recordFile NOTIFY recordingChanged)
    /** 最後のエラー("" / "unavailable" / "noencoder" / "pipeline" / "write" / "folder" / "nousb" / "full")。画面の文言は QML */
    Q_PROPERTY(QString recordError READ recordError NOTIFY recordingChanged)

    /** 本体の録画 [{ path, file, size, date }](新しい順) */
    Q_PROPERTY(QVariantList recordings READ recordings NOTIFY recordingsChanged)
    Q_PROPERTY(QString internalDir READ internalDir CONSTANT)
    Q_PROPERTY(double internalFree READ internalFree NOTIFY recordingsChanged)
    /** 書き込める USB メモリ [{ device, path, free, total }] */
    Q_PROPERTY(QVariantList usbTargets READ usbTargets NOTIFY usbTargetsChanged)

    /** 書き出しの状態 "idle" / "copying" / "done" / "error" / "canceled" */
    Q_PROPERTY(QString exportState READ exportState NOTIFY exportChanged)
    Q_PROPERTY(double exportProgress READ exportProgress NOTIFY exportChanged)
    /** 書き出し中のファイル名 / 終わったときの件数など(英語の詳細。画面の文言は QML) */
    Q_PROPERTY(QString exportDetail READ exportDetail NOTIFY exportChanged)

public:
    explicit CameraStudio(QObject *parent = nullptr);
    ~CameraStudio() override;

    bool available() const { return available_; }
    QString encoderName() const { return encoderName_; }
    QVariantList devices() const;
    QString sceneJson() const { return sceneJson_; }
    void setSceneJson(const QString &json);
    bool previewActive() const { return previewActive_; }
    void setPreviewActive(bool on);
    QVariantMap cameraStates() const { return cameraStates_; }

    QVariantList presets() const;
    QString videoPreset() const { return videoPreset_; }
    void setVideoPreset(const QString &id);
    bool videoManual() const { return videoManual_; }
    void setVideoManual(bool on);
    int manualWidth() const { return manualWidth_; }
    void setManualWidth(int v);
    int manualHeight() const { return manualHeight_; }
    void setManualHeight(int v);
    int manualFps() const { return manualFps_; }
    void setManualFps(int v);
    int manualBitrate() const { return manualBitrate_; }
    void setManualBitrate(int v);
    int videoWidth() const;
    int videoHeight() const;
    int videoFps() const;
    int videoBitrate() const;

    int storageMode() const { return storageMode_; }
    void setStorageMode(int mode);
    int segmentMinutes() const { return segmentMinutes_; }
    void setSegmentMinutes(int minutes);
    bool deleteAfterExport() const { return deleteAfterExport_; }
    void setDeleteAfterExport(bool on);

    bool recording() const { return recording_; }
    double recordSeconds() const { return recordSeconds_; }
    QString recordFile() const { return recordFile_; }
    QString recordError() const { return recordError_; }

    QVariantList recordings() const { return recordings_; }
    QString internalDir() const { return internalDir_; }
    double internalFree() const { return internalFree_; }
    QVariantList usbTargets() const { return usbTargets_; }

    QString exportState() const { return exportState_; }
    double exportProgress() const { return exportProgress_; }
    QString exportDetail() const { return exportDetail_; }

    /** @brief シーンの物(itemId)の映像の表示先を登録する / 外す。sink は QML の VideoOutput.videoSink。 */
    Q_INVOKABLE void attachPreview(const QString &itemId, QObject *sink);
    Q_INVOKABLE void detachPreview(const QString &itemId, QObject *sink);
    /** @brief 車の値など、QML が作る文字を渡す(録画の合成で使う)。 */
    Q_INVOKABLE void setOverlayText(const QString &itemId, const QString &text);
    Q_INVOKABLE void startRecording();
    Q_INVOKABLE void stopRecording();
    Q_INVOKABLE void refreshDevices();
    Q_INVOKABLE void refreshRecordings();
    Q_INVOKABLE void refreshUsb();
    Q_INVOKABLE bool deleteRecording(const QString &path);
    /** @brief 本体の録画を USB メモリ(usbPath。usbTargets の path)の OpenCruise/ へ書き出す。paths が空なら全部。 */
    Q_INVOKABLE void exportRecordings(const QStringList &paths, const QString &usbPath);
    Q_INVOKABLE void cancelExport();
    /** @brief USB メモリを取り外せるようにする(書き込みを終えて、つなぎを外す)。 */
    Q_INVOKABLE void ejectUsb(const QString &device);
    /** @brief 動画の形式を表す文字(例 "1280x720 30fps 4.0Mbps") */
    Q_INVOKABLE QString videoSummary() const;

signals:
    void devicesChanged();
    void sceneJsonChanged();
    void previewActiveChanged();
    void cameraStatesChanged();
    void videoChanged();
    void storageChanged();
    void recordingChanged();
    void recordProgressChanged();
    void recordingsChanged();
    void usbTargetsChanged();
    void exportChanged();

private:
    struct Source {
        StudioCameraWorker *worker = nullptr;
        QThread *thread = nullptr;
        QByteArray deviceId;     // 実際に開いた機器
        QString formatKey;       // 開いた形式(変わったら開き直す)
    };

    void save(const QString &key, const QVariant &value);
    void applyScene();
    void updateSources();
    void stopSource(const QString &key);
    QCameraDevice resolveDevice(const QString &key) const;
    void setCameraState(const QString &key, const QString &state);
    void onRecorderFailed(const QString &code, const QString &detail);
    void setRecordError(const QString &code);
    void checkFreeSpace();
    void finishExport(const QString &state, const QString &detail);

    bool available_ = false;
    QString encoderName_;
    QMediaDevices mediaDevices_;
    QList<QCameraDevice> cameraDevices_;
    QString sceneJson_;
    QList<StudioItem> items_;
    bool previewActive_ = false;
    QVariantMap cameraStates_;
    QHash<QString, Source> sources_;                     // 機器 id(シーンに書いた値。"" = 自動)ごと
    QHash<QString, QList<QPointer<QVideoSink>>> sinks_;  // シーンの物の id ごとの表示先
    std::shared_ptr<StudioShared> shared_;

    QString videoPreset_ = QStringLiteral("720p30");
    bool videoManual_ = false;
    int manualWidth_ = 1280;
    int manualHeight_ = 720;
    int manualFps_ = 30;
    int manualBitrate_ = 4000;
    int storageMode_ = 0;
    int segmentMinutes_ = 0;
    bool deleteAfterExport_ = false;

    StudioRecorder *recorder_ = nullptr;
    QThread recorderThread_;
    bool recording_ = false;
    double recordSeconds_ = 0;
    QString recordFile_;
    QString recordDir_;
    QString recordError_;
    QTimer spaceTimer_;

    QString internalDir_;
    QString usbDir_;
    QVariantList recordings_;
    double internalFree_ = 0;
    QVariantList usbTargets_;
    QTimer usbTimer_;

    QString exportState_ = QStringLiteral("idle");
    double exportProgress_ = 0;
    QString exportDetail_;
    QThread *exportThread_ = nullptr;
    std::shared_ptr<std::atomic_bool> exportCancel_;
};

} // namespace opencruise
