/**
 * @file StudioRecorder.cpp
 * @brief シーンの合成と録画(GStreamer appsrc → H.264 → MP4)の実装。
 */
#include "StudioRecorder.h"

#include "StudioScene.h"
#include "core/Log.h"

#include <QDateTime>
#include <QDir>
#include <QFileInfo>
#include <QFont>
#include <QFontMetricsF>
#include <QPainter>
#include <QVideoFrame>

#include <algorithm>
#include <cmath>

#ifdef OPENCRUISE_WITH_GST
#include <gst/app/gstappsrc.h>
#include <gst/gst.h>
#endif

namespace opencruise {

namespace {
#ifdef OPENCRUISE_WITH_GST
void ensureGst() {
    static bool done = false;
    if (!done) {
        gst_init(nullptr, nullptr);   // Qt Multimedia が先に初期化していても何もしない
        done = true;
    }
}

bool hasElement(const char *name) {
    GstElementFactory *f = gst_element_factory_find(name);
    if (f == nullptr) return false;
    gst_object_unref(f);
    return true;
}

// エンコーダーごとの設定(ビットレートの単位が違う: openh264enc だけ bps、ほかは kbps)
QString encoderDescription(const QString &name, int bitrateKbps, int fps) {
    const int gop = std::max(1, fps * 2);
    if (name == QLatin1String("vah264enc"))
        return QStringLiteral("vah264enc bitrate=%1 key-int-max=%2 rate-control=cbr").arg(bitrateKbps).arg(gop);
    if (name == QLatin1String("vaapih264enc"))
        return QStringLiteral("vaapih264enc bitrate=%1 keyframe-period=%2 rate-control=cbr").arg(bitrateKbps).arg(gop);
    if (name == QLatin1String("openh264enc"))
        return QStringLiteral("openh264enc bitrate=%1 gop-size=%2 rate-control=bitrate complexity=low").arg(bitrateKbps * 1000).arg(gop);
    return QStringLiteral("x264enc bitrate=%1 key-int-max=%2 tune=zerolatency speed-preset=veryfast").arg(bitrateKbps).arg(gop);
}
#endif
} // namespace

// timer_ は子にしておく(moveToThread で一緒に録画のスレッドへ移るように)
StudioRecorder::StudioRecorder(StudioShared *shared, QObject *parent) : QObject(parent), shared_(shared), timer_(this) {

    timer_.setTimerType(Qt::PreciseTimer);
    connect(&timer_, &QTimer::timeout, this, &StudioRecorder::tick);
}

StudioRecorder::~StudioRecorder() {
    if (running_) {
        timer_.stop();
        closeFile();
    }
}

bool StudioRecorder::built() {
#ifdef OPENCRUISE_WITH_GST
    return true;
#else
    return false;
#endif
}

QString StudioRecorder::findEncoder() {
#ifdef OPENCRUISE_WITH_GST
    ensureGst();
    if (!hasElement("appsrc") || !hasElement("mp4mux") || !hasElement("h264parse") || !hasElement("videoconvert")) return QString();
    // OPENCRUISE_RECORD_ENCODER で決め打ちもできる(調べるとき用)
    const QString forced = qEnvironmentVariable("OPENCRUISE_RECORD_ENCODER");
    if (!forced.isEmpty()) return hasElement(forced.toUtf8().constData()) ? forced : QString();
    for (const char *name : {"vah264enc", "vaapih264enc", "openh264enc", "x264enc"})
        if (hasElement(name)) return QString::fromLatin1(name);
#endif
    return QString();
}

void StudioRecorder::start(const QVariantMap &params) {
    if (running_) return;
#ifndef OPENCRUISE_WITH_GST
    emit failed(QStringLiteral("unavailable"), QStringLiteral("built without GStreamer"));
    return;
#else
    encoder_ = findEncoder();
    if (encoder_.isEmpty()) {
        log::warn("STUDIO", QStringLiteral("no usable H.264 encoder / mp4mux"));
        emit failed(QStringLiteral("noencoder"), QStringLiteral("no H.264 encoder"));
        return;
    }
    dir_ = params.value(QStringLiteral("dir")).toString();
    width_ = std::clamp(params.value(QStringLiteral("width"), 1280).toInt() & ~1, 160, 3840);
    height_ = std::clamp(params.value(QStringLiteral("height"), 720).toInt() & ~1, 120, 2160);
    fps_ = std::clamp(params.value(QStringLiteral("fps"), 30).toInt(), 1, 60);
    bitrate_ = std::clamp(params.value(QStringLiteral("bitrate"), 4000).toInt(), 200, 50000);
    segmentSeconds_ = std::max(0, params.value(QStringLiteral("segmentSeconds"), 0).toInt());
    if (!QDir().mkpath(dir_) || !QFileInfo(dir_).isWritable()) {
        log::warn("STUDIO", QStringLiteral("cannot write to %1").arg(dir_));
        emit failed(QStringLiteral("folder"), dir_);
        return;
    }
    canvas_ = QImage(width_, height_, QImage::Format_RGB32);   // メモリ上は B,G,R,X の順 = GStreamer の BGRx
    frames_ = dropped_ = 0;
    if (!openFile()) return;
    running_ = true;
    clock_.start();
    timer_.start(std::max(1, int(std::lround(1000.0 / fps_))));
#endif
}

bool StudioRecorder::openFile() {
#ifdef OPENCRUISE_WITH_GST
    file_ = QDir(dir_).filePath(QStringLiteral("OpenCruise_%1.mp4")
                                    .arg(QDateTime::currentDateTime().toString(QStringLiteral("yyyyMMdd_HHmmss"))));
    for (int n = 2; QFileInfo::exists(file_); ++n)
        file_ = QDir(dir_).filePath(QStringLiteral("OpenCruise_%1_%2.mp4")
                                        .arg(QDateTime::currentDateTime().toString(QStringLiteral("yyyyMMdd_HHmmss"))).arg(n));
    QString location = file_;
    location.replace(QLatin1Char('\\'), QLatin1String("\\\\")).replace(QLatin1Char('"'), QLatin1String("\\\""));
    const QString desc = QStringLiteral(
        "appsrc name=src is-live=true format=time do-timestamp=false block=false max-bytes=%1 "
        "caps=video/x-raw,format=BGRx,width=%2,height=%3,framerate=%4/1 "
        "! queue leaky=downstream max-size-buffers=8 max-size-bytes=0 max-size-time=0 "
        "! videoconvert ! %5 ! h264parse ! mp4mux fragment-duration=1000 ! filesink location=\"%6\" sync=false")
        .arg(qint64(width_) * height_ * 4 * 4).arg(width_).arg(height_).arg(fps_)
        .arg(encoderDescription(encoder_, bitrate_, fps_), location);
    GError *error = nullptr;
    GstElement *pipeline = gst_parse_launch(desc.toUtf8().constData(), &error);
    if (pipeline == nullptr || error != nullptr) {
        const QString text = error != nullptr ? QString::fromUtf8(error->message) : QStringLiteral("unknown");
        if (error != nullptr) g_error_free(error);
        if (pipeline != nullptr) gst_object_unref(pipeline);
        log::warn("STUDIO", QStringLiteral("pipeline error: %1 (%2)").arg(text, desc));
        emit failed(QStringLiteral("pipeline"), text);
        return false;
    }
    GstElement *src = gst_bin_get_by_name(GST_BIN(pipeline), "src");
    if (gst_element_set_state(pipeline, GST_STATE_PLAYING) == GST_STATE_CHANGE_FAILURE) {
        if (src != nullptr) gst_object_unref(src);
        gst_element_set_state(pipeline, GST_STATE_NULL);
        gst_object_unref(pipeline);
        log::warn("STUDIO", QStringLiteral("cannot start the pipeline (%1)").arg(file_));
        emit failed(QStringLiteral("write"), file_);
        return false;
    }
    pipeline_ = pipeline;
    appsrc_ = src;
    fileFrames_ = 0;
    fileClock_.start();
    log::info("STUDIO", QStringLiteral("recording %1 (%2x%3 %4fps %5kbps, %6)")
                            .arg(file_).arg(width_).arg(height_).arg(fps_).arg(bitrate_).arg(encoder_));
    emit started(file_, encoder_);
    return true;
#else
    return false;
#endif
}

void StudioRecorder::closeFile() {
#ifdef OPENCRUISE_WITH_GST
    if (pipeline_ == nullptr) return;
    auto *pipeline = static_cast<GstElement *>(pipeline_);
    auto *src = static_cast<GstElement *>(appsrc_);
    if (src != nullptr) gst_app_src_end_of_stream(GST_APP_SRC(src));
    // 最後の区切りまで書き終わるのを待つ(EOS かエラー。最大 5 秒)
    GstBus *bus = gst_element_get_bus(pipeline);
    GstMessage *msg = gst_bus_timed_pop_filtered(bus, 5 * GST_SECOND,
                                                 GstMessageType(GST_MESSAGE_EOS | GST_MESSAGE_ERROR));
    if (msg == nullptr) log::warn("STUDIO", QStringLiteral("timed out waiting for EOS (%1)").arg(file_));
    else gst_message_unref(msg);
    gst_object_unref(bus);
    gst_element_set_state(pipeline, GST_STATE_NULL);
    if (src != nullptr) gst_object_unref(src);
    gst_object_unref(pipeline);
    pipeline_ = nullptr;
    appsrc_ = nullptr;
    log::info("STUDIO", QStringLiteral("closed %1 (%2 frames)").arg(file_).arg(fileFrames_));
    emit fileFinished(file_);
#endif
}

void StudioRecorder::stop() {
    if (!running_) return;
    running_ = false;
    timer_.stop();
    closeFile();
    log::info("STUDIO", QStringLiteral("recording stopped (%1 frames, %2 dropped)").arg(frames_).arg(dropped_));
    emit stopped();
}

void StudioRecorder::finishWithError(const QString &code, const QString &detail) {
    running_ = false;
    timer_.stop();
#ifdef OPENCRUISE_WITH_GST
    if (pipeline_ != nullptr) {
        auto *pipeline = static_cast<GstElement *>(pipeline_);
        gst_element_set_state(pipeline, GST_STATE_NULL);
        if (appsrc_ != nullptr) gst_object_unref(static_cast<GstElement *>(appsrc_));
        gst_object_unref(pipeline);
        pipeline_ = nullptr;
        appsrc_ = nullptr;
        emit fileFinished(file_);
    }
#endif
    log::warn("STUDIO", QStringLiteral("recording failed: %1 %2").arg(code, detail));
    emit failed(code, detail);
    emit stopped();
}

void StudioRecorder::tick() {
#ifdef OPENCRUISE_WITH_GST
    if (!running_ || pipeline_ == nullptr) return;
    // エラー(書き込みの失敗など)が来ていないか
    GstBus *bus = gst_element_get_bus(static_cast<GstElement *>(pipeline_));
    GstMessage *msg = gst_bus_pop_filtered(bus, GST_MESSAGE_ERROR);
    gst_object_unref(bus);
    if (msg != nullptr) {
        GError *err = nullptr;
        gchar *dbg = nullptr;
        gst_message_parse_error(msg, &err, &dbg);
        const QString text = err != nullptr ? QString::fromUtf8(err->message) : QStringLiteral("unknown");
        const bool write = err != nullptr && err->domain == GST_RESOURCE_ERROR;
        if (err != nullptr) g_error_free(err);
        g_free(dbg);
        gst_message_unref(msg);
        finishWithError(write ? QStringLiteral("write") : QStringLiteral("pipeline"), text);
        return;
    }
    // 区切り
    if (segmentSeconds_ > 0 && fileClock_.elapsed() >= qint64(segmentSeconds_) * 1000) {
        closeFile();
        if (!openFile()) { running_ = false; timer_.stop(); emit stopped(); return; }
    }

    compose(canvas_);
    const guint64 pts = guint64(fileClock_.nsecsElapsed());
    const gsize size = gsize(canvas_.sizeInBytes());
    GstBuffer *buffer = gst_buffer_new_allocate(nullptr, size, nullptr);
    gst_buffer_fill(buffer, 0, canvas_.constBits(), size);
    GST_BUFFER_PTS(buffer) = pts;
    GST_BUFFER_DTS(buffer) = pts;
    GST_BUFFER_DURATION(buffer) = GST_SECOND / guint64(fps_);
    const GstFlowReturn ret = gst_app_src_push_buffer(GST_APP_SRC(static_cast<GstElement *>(appsrc_)), buffer);   // buffer は appsrc のものになる
    if (ret != GST_FLOW_OK) {
        ++dropped_;
        if (ret != GST_FLOW_FLUSHING) { finishWithError(QStringLiteral("pipeline"), QStringLiteral("push %1").arg(int(ret))); return; }
    } else {
        ++frames_;
        ++fileFrames_;
    }
    if (frames_ % fps_ == 0) emit progress(clock_.elapsed() / 1000.0, frames_, dropped_);
#endif
}

void StudioRecorder::compose(QImage &image) {
    image.fill(Qt::black);
    QPainter p(&image);
    p.setRenderHint(QPainter::SmoothPixmapTransform, true);
    p.setRenderHint(QPainter::Antialiasing, true);
    p.setRenderHint(QPainter::TextAntialiasing, true);
    const qreal W = image.width();
    const qreal H = image.height();
    const QList<StudioItem> items = shared_->items();
    for (const StudioItem &item : items) {
        const QRectF r(item.rect.x() * W, item.rect.y() * H, item.rect.width() * W, item.rect.height() * H);
        if (r.width() < 2 || r.height() < 2) continue;
        if (item.kind == QLatin1String("camera")) {
            QVideoFrame frame = shared_->frame(item.deviceId);
            QImage img = frame.isValid() ? frame.toImage() : QImage();
            if (img.isNull()) {
                p.fillRect(r, QColor(24, 26, 30));
                QFont f;
                f.setPixelSize(std::max(10, int(r.height() * 0.08)));
                p.setFont(f);
                p.setPen(QColor(150, 150, 150));
                p.drawText(r, Qt::AlignCenter, QStringLiteral("NO SIGNAL"));
                continue;
            }
            if (item.mirror) img = img.mirrored(true, false);
            const qreal ia = qreal(img.width()) / img.height();
            const qreal ra = r.width() / r.height();
            if (item.fill) {
                // はみ出しを切って埋める
                QRectF src(0, 0, img.width(), img.height());
                if (ia > ra) { const qreal w = img.height() * ra; src = QRectF((img.width() - w) / 2, 0, w, img.height()); }
                else { const qreal h = img.width() / ra; src = QRectF(0, (img.height() - h) / 2, img.width(), h); }
                p.drawImage(r, img, src);
            } else {
                // 全体を入れる(余りは黒)
                p.fillRect(r, Qt::black);
                QRectF dst = r;
                if (ia > ra) { const qreal h = r.width() / ia; dst = QRectF(r.x(), r.y() + (r.height() - h) / 2, r.width(), h); }
                else { const qreal w = r.height() * ia; dst = QRectF(r.x() + (r.width() - w) / 2, r.y(), w, r.height()); }
                p.drawImage(dst, img);
            }
            continue;
        }
        QString text;
        if (item.kind == QLatin1String("datetime"))
            text = QDateTime::currentDateTime().toString(item.text.isEmpty() ? QStringLiteral("yyyy/MM/dd HH:mm:ss") : item.text);
        else if (item.kind == QLatin1String("vehicle"))
            text = shared_->overlayText(item.id);
        else
            text = item.text;
        if (text.isEmpty()) continue;
        // 枠の高さの 7 割の文字。横に入らなければ縮める
        QFont f;
        f.setPixelSize(std::max(6, int(r.height() * 0.7)));
        f.setBold(true);
        QFontMetricsF fm(f);
        const qreal tw = fm.horizontalAdvance(text);
        if (tw > r.width() * 0.94) {
            f.setPixelSize(std::max(6, int(f.pixelSize() * r.width() * 0.94 / tw)));
            fm = QFontMetricsF(f);
        }
        const qreal w = fm.horizontalAdvance(text);
        const qreal pad = fm.height() * 0.25;
        const Qt::Alignment ha = item.align == 1 ? Qt::AlignHCenter : (item.align == 2 ? Qt::AlignRight : Qt::AlignLeft);
        qreal x = item.align == 1 ? r.center().x() - w / 2 : (item.align == 2 ? r.right() - pad - w : r.left() + pad);
        if (item.background) {
            const QRectF bg(x - pad, r.center().y() - fm.height() / 2 - pad / 2, w + pad * 2, fm.height() + pad);
            p.setPen(Qt::NoPen);
            p.setBrush(QColor(0, 0, 0, 115));
            p.drawRoundedRect(bg.intersected(r), pad, pad);
        }
        p.setFont(f);
        p.setPen(item.color);
        p.drawText(r.adjusted(pad, 0, -pad, 0), ha | Qt::AlignVCenter, text);
    }
}

} // namespace opencruise
