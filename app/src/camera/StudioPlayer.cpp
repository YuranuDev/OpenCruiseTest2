/**
 * @file StudioPlayer.cpp
 * @brief 録画した動画の再生とサムネイル作りの実装。
 */
#include "StudioPlayer.h"

#include "StudioLog.h"
#include "core/Log.h"
#ifdef OPENCRUISE_WITH_ALSA
#include "audio/AlsaAudio.h"
#else
namespace opencruise::alsa { class QueueSource {}; }
#endif

#include <QFileInfo>
#include <QImage>
#include <QImageReader>
#include <QUrl>
#include <QVideoFrameFormat>

#include <algorithm>
#include <cmath>
#include <cstring>

#ifdef OPENCRUISE_WITH_GST
#include <gst/app/gstappsink.h>
#include <gst/gst.h>
#include <gst/video/video.h>
#endif

// Qt 6.4(Ubuntu 24.04)は、BT.709 の映像を RGB に直す係数の U と V が入れ替わっていて、橙が黄色く出る(実際の色で確認)。
// 古い Qt のときは、GStreamer 側で BT.601 に直してから渡す
#if QT_VERSION < QT_VERSION_CHECK(6, 5, 0)
#define STUDIO_VIDEO_CAPS "video/x-raw,format=I420,colorimetry=bt601"
#else
#define STUDIO_VIDEO_CAPS "video/x-raw,format=I420"
#endif

namespace opencruise {

#ifdef OPENCRUISE_WITH_GST
namespace {
struct SinkContext { StudioPlayer *player; int generation; };

GstFlowReturn takeVideo(GstAppSink *sink, SinkContext *ctx, bool preroll) {
    GstSample *sample = preroll ? gst_app_sink_pull_preroll(sink) : gst_app_sink_pull_sample(sink);
    if (sample == nullptr) return GST_FLOW_OK;
    GstVideoInfo info;
    GstVideoFrame in;
    if (gst_video_info_from_caps(&info, gst_sample_get_caps(sample)) && gst_video_frame_map(&in, &info, gst_sample_get_buffer(sample), GST_MAP_READ)) {
        QVideoFrameFormat format(QSize(info.width, info.height), QVideoFrameFormat::Format_YUV420P);
        format.setColorSpace(info.colorimetry.matrix == GST_VIDEO_COLOR_MATRIX_BT709 ? QVideoFrameFormat::ColorSpace_BT709 : QVideoFrameFormat::ColorSpace_BT601);
        format.setColorRange(info.colorimetry.range == GST_VIDEO_COLOR_RANGE_0_255 ? QVideoFrameFormat::ColorRange_Full : QVideoFrameFormat::ColorRange_Video);
        QVideoFrame out(format);
        if (out.map(QVideoFrame::WriteOnly)) {
            for (int plane = 0; plane < 3; ++plane) {
                const int rows = plane == 0 ? info.height : (info.height + 1) / 2;
                const int cols = plane == 0 ? info.width : (info.width + 1) / 2;
                const auto *src = static_cast<const uchar *>(GST_VIDEO_FRAME_PLANE_DATA(&in, plane));
                const int stride = GST_VIDEO_FRAME_PLANE_STRIDE(&in, plane);
                for (int y = 0; y < rows; ++y) std::memcpy(out.bits(plane) + qsizetype(y) * out.bytesPerLine(plane), src + qsizetype(y) * stride, size_t(cols));
            }
            out.unmap();
            ctx->player->deliverFrame(out, ctx->generation);
        }
        gst_video_frame_unmap(&in);
    }
    gst_sample_unref(sample);
    return GST_FLOW_OK;
}
GstFlowReturn onVideo(GstAppSink *sink, gpointer ctx) { return takeVideo(sink, static_cast<SinkContext *>(ctx), false); }
GstFlowReturn onVideoPreroll(GstAppSink *sink, gpointer ctx) { return takeVideo(sink, static_cast<SinkContext *>(ctx), true); }
GstFlowReturn onAudio(GstAppSink *sink, gpointer ctx) {
    GstSample *sample = gst_app_sink_pull_sample(sink);
    if (sample == nullptr) return GST_FLOW_OK;
    GstMapInfo map;
    GstBuffer *buffer = gst_sample_get_buffer(sample);
    if (gst_buffer_map(buffer, &map, GST_MAP_READ)) {
        static_cast<SinkContext *>(ctx)->player->deliverAudio(QByteArray(reinterpret_cast<const char *>(map.data), qsizetype(map.size)));
        gst_buffer_unmap(buffer, &map);
    }
    gst_sample_unref(sample);
    return GST_FLOW_OK;
}
void freeContext(gpointer ctx) { delete static_cast<SinkContext *>(ctx); }

GstElement *makeSink(const char *description, const char *name, GstFlowReturn (*sample)(GstAppSink *, gpointer),
                     GstFlowReturn (*preroll)(GstAppSink *, gpointer), StudioPlayer *player, int generation) {
    GError *error = nullptr;
    GstElement *bin = gst_parse_bin_from_description(description, TRUE, &error);
    if (error != nullptr) {
        log::warn("STUDIO", QStringLiteral("player sink error: %1").arg(QString::fromUtf8(error->message)));
        g_error_free(error);
        if (bin != nullptr) gst_object_unref(gst_object_ref_sink(bin));
        return nullptr;
    }
    GstElement *sink = gst_bin_get_by_name(GST_BIN(bin), name);
    if (sink != nullptr) {
        GstAppSinkCallbacks callbacks;
        std::memset(&callbacks, 0, sizeof(callbacks));
        callbacks.new_sample = sample;
        callbacks.new_preroll = preroll;
        gst_app_sink_set_callbacks(GST_APP_SINK(sink), &callbacks, new SinkContext{player, generation}, freeContext);
        gst_object_unref(sink);
    }
    return bin;
}
} // namespace
#endif

StudioPlayer::StudioPlayer(QObject *parent) : QObject(parent) {
    pollTimer_.setInterval(100);
    connect(&pollTimer_, &QTimer::timeout, this, &StudioPlayer::poll);
}

StudioPlayer::~StudioPlayer() { close(); }

void StudioPlayer::setState(const QString &state) {
    if (state_ == state) return;
    state_ = state;
    audible_ = state == QLatin1String("playing") && rate_ == 1.0;
    if (!audible_) clearAudio();
    emit stateChanged();
}

void StudioPlayer::setVideoSink(QObject *sink) {
    sink_ = qobject_cast<QVideoSink *>(sink);
    if (sink_ && lastFrame_.isValid()) sink_->setVideoFrame(lastFrame_);
}

void StudioPlayer::deliverFrame(const QVideoFrame &frame, int generation) {
    QMetaObject::invokeMethod(this, [this, frame, generation]() {
        if (generation != generation_ || pipeline_ == nullptr) return;
        lastFrame_ = frame;
        if (sink_) sink_->setVideoFrame(frame);
    }, Qt::QueuedConnection);
}

void StudioPlayer::deliverAudio(const QByteArray &pcm) {
#ifdef OPENCRUISE_WITH_ALSA
    if (!audible_) return;
    std::lock_guard<std::mutex> lock(audioMutex_);
    if (audio_) audio_->push(pcm);
#else
    Q_UNUSED(pcm)
#endif
}

void StudioPlayer::clearAudio() {
#ifdef OPENCRUISE_WITH_ALSA
    std::lock_guard<std::mutex> lock(audioMutex_);
    if (audio_) audio_->clear();
#endif
}

bool StudioPlayer::open(const QString &file) {
    close();
    file_ = file;
    position_ = duration_ = 0;
    rate_ = 1;
    log_ = StudioLog::load(file);
    // 軌跡(縦横の比を保って 0..1 に収める)
    track_.clear();
    QList<QPointF> pts;
    for (const QVariant &v : std::as_const(log_)) {
        const QVariantMap m = v.toMap();
        if (!m.contains(QStringLiteral("lat"))) continue;
        const double lat = m.value(QStringLiteral("lat")).toDouble();
        const QPointF p(m.value(QStringLiteral("lon")).toDouble() * std::cos(lat * M_PI / 180), -lat);
        if (pts.isEmpty() || std::hypot(p.x() - pts.last().x(), p.y() - pts.last().y()) > 2.7e-5) pts << p;   // 約 3 m ごと
    }
    if (pts.size() > 1) {
        double x0 = pts[0].x(), x1 = x0, y0 = pts[0].y(), y1 = y0;
        for (const QPointF &p : std::as_const(pts)) { x0 = std::min(x0, p.x()); x1 = std::max(x1, p.x()); y0 = std::min(y0, p.y()); y1 = std::max(y1, p.y()); }
        const double k = std::max({x1 - x0, y1 - y0, 1e-9});
        trackX_ = (x0 + x1) / 2;
        trackY_ = (y0 + y1) / 2;
        trackScale_ = k;
        for (const QPointF &p : std::as_const(pts))
            track_ << QVariantMap{{QStringLiteral("x"), 0.5 + (p.x() - (x0 + x1) / 2) / k}, {QStringLiteral("y"), 0.5 + (p.y() - (y0 + y1) / 2) / k}};
    }
    emit fileChanged();
    emit positionChanged();
    emit rateChanged();
    updateData();
#ifdef OPENCRUISE_WITH_GST
    gst_init(nullptr, nullptr);
    GstElement *pipeline = gst_element_factory_make("playbin", nullptr);
    const int generation = ++generation_;
    GstElement *video = makeSink("videoconvert ! " STUDIO_VIDEO_CAPS " ! appsink name=v sync=true max-buffers=3", "v", onVideo, onVideoPreroll, this, generation);
#ifdef OPENCRUISE_WITH_ALSA
    GstElement *audio = makeSink("audioconvert ! audioresample ! audio/x-raw,format=S16LE,rate=48000,channels=2,layout=interleaved "
                                 "! appsink name=a sync=true max-buffers=20", "a", onAudio, nullptr, this, generation);
    {
        std::lock_guard<std::mutex> lock(audioMutex_);
        audio_ = std::make_shared<alsa::QueueSource>(48000, 2);
        audioDevice_ = device_ ? device_() : QStringLiteral("default");
    }
    alsa::outputFor(audioDevice_)->add(audio_);
#else
    GstElement *audio = gst_element_factory_make("autoaudiosink", nullptr);
#endif
    if (pipeline == nullptr || video == nullptr || audio == nullptr) {
        log::warn("STUDIO", QStringLiteral("player: playbin or the sinks are not available"));
        if (pipeline != nullptr) gst_object_unref(pipeline);
        close();
        file_ = file;
        emit fileChanged();
        setState(QStringLiteral("error"));
        return false;
    }
    gst_util_set_object_arg(G_OBJECT(pipeline), "flags", "video+audio");
    g_object_set(pipeline, "uri", QUrl::fromLocalFile(file).toEncoded().constData(), "video-sink", video, "audio-sink", audio, nullptr);
    pipeline_ = pipeline;
    log::info("STUDIO", QStringLiteral("play %1").arg(file));
    if (gst_element_set_state(pipeline, GST_STATE_PAUSED) == GST_STATE_CHANGE_FAILURE) {
        close();
        file_ = file;
        emit fileChanged();
        setState(QStringLiteral("error"));
        return false;
    }
    setState(QStringLiteral("paused"));
    pollTimer_.start();
    return true;
#else
    setState(QStringLiteral("error"));
    return false;
#endif
}

void StudioPlayer::close() {
    pollTimer_.stop();
    audible_ = false;
#ifdef OPENCRUISE_WITH_GST
    ++generation_;
    if (pipeline_ != nullptr) {
        auto *pipeline = static_cast<GstElement *>(pipeline_);
        gst_element_set_state(pipeline, GST_STATE_NULL);   // ここで GStreamer のスレッドが止まる(この後 deliver* は呼ばれない)
        gst_object_unref(pipeline);
        pipeline_ = nullptr;
    }
#endif
#ifdef OPENCRUISE_WITH_ALSA
    std::shared_ptr<alsa::QueueSource> old;
    {
        std::lock_guard<std::mutex> lock(audioMutex_);
        old.swap(audio_);
    }
    if (old) alsa::outputFor(audioDevice_)->remove(old);
#endif
    lastFrame_ = QVideoFrame();
    if (sink_) sink_->setVideoFrame(QVideoFrame());
    log_.clear();
    track_.clear();
    data_.clear();
    const bool had = !file_.isEmpty();
    file_.clear();
    setState(QStringLiteral("stopped"));
    if (had) emit fileChanged();
}

void StudioPlayer::play() {
#ifdef OPENCRUISE_WITH_GST
    if (pipeline_ == nullptr) return;
    if (state_ == QLatin1String("ended")) seekTo(0, true);
    gst_element_set_state(static_cast<GstElement *>(pipeline_), GST_STATE_PLAYING);
    setState(QStringLiteral("playing"));
#endif
}
void StudioPlayer::pause() {
#ifdef OPENCRUISE_WITH_GST
    if (pipeline_ == nullptr || state_ != QLatin1String("playing")) return;
    gst_element_set_state(static_cast<GstElement *>(pipeline_), GST_STATE_PAUSED);
    setState(QStringLiteral("paused"));
#endif
}

bool StudioPlayer::seekTo(double seconds, bool exact) {
#ifdef OPENCRUISE_WITH_GST
    if (pipeline_ == nullptr) return false;
    seconds = std::max(0.0, duration_ > 0 ? std::min(seconds, std::max(0.0, duration_ - 0.2)) : seconds);
    clearAudio();
    const auto flags = GstSeekFlags(GST_SEEK_FLAG_FLUSH | (exact ? GST_SEEK_FLAG_ACCURATE : GST_SEEK_FLAG_KEY_UNIT));
    const bool ok = gst_element_seek(static_cast<GstElement *>(pipeline_), rate_, GST_FORMAT_TIME, flags, GST_SEEK_TYPE_SET,
                                     gint64(seconds * GST_SECOND), GST_SEEK_TYPE_NONE, 0);
    position_ = seconds;
    emit positionChanged();
    updateData();
    return ok;
#else
    Q_UNUSED(seconds) Q_UNUSED(exact)
    return false;
#endif
}

void StudioPlayer::seek(double seconds, bool exact) {
    if (state_ == QLatin1String("ended")) {
        if (duration_ > 0 && seconds >= duration_ - 0.25) return;   // 終わりで「進む」を押したとき
        setState(QStringLiteral("paused"));
    }
    if (!seekTo(seconds, exact)) return;
#ifdef OPENCRUISE_WITH_GST
    if (state_ == QLatin1String("paused")) gst_element_set_state(static_cast<GstElement *>(pipeline_), GST_STATE_PAUSED);
#endif
}

void StudioPlayer::setRate(double rate) {
    rate = std::clamp(rate, 0.25, 8.0);
    if (rate == rate_) return;
    rate_ = rate;
    audible_ = state_ == QLatin1String("playing") && rate_ == 1.0;
    if (pipeline_ != nullptr) seekTo(position_, true);   // 速さは頭出しと一緒に変える
    emit rateChanged();
}

void StudioPlayer::step(int dir) {
#ifdef OPENCRUISE_WITH_GST
    if (pipeline_ == nullptr) return;
    if (state_ == QLatin1String("ended")) setState(QStringLiteral("paused"));
    pause();
    if (dir > 0) {
        gst_element_send_event(static_cast<GstElement *>(pipeline_), gst_event_new_step(GST_FORMAT_BUFFERS, 1, 1.0, TRUE, FALSE));
        QTimer::singleShot(60, this, &StudioPlayer::poll);
    } else {
        seekTo(position_ - 1.0 / fps_, true);
    }
#else
    Q_UNUSED(dir)
#endif
}

void StudioPlayer::poll() {
#ifdef OPENCRUISE_WITH_GST
    if (pipeline_ == nullptr) return;
    auto *pipeline = static_cast<GstElement *>(pipeline_);
    GstBus *bus = gst_element_get_bus(pipeline);
    bool ended = false, failed = false;
    while (GstMessage *msg = gst_bus_pop_filtered(bus, GstMessageType(GST_MESSAGE_ERROR | GST_MESSAGE_EOS))) {
        if (GST_MESSAGE_TYPE(msg) == GST_MESSAGE_EOS) {
            ended = true;
        } else {
            GError *err = nullptr;
            gst_message_parse_error(msg, &err, nullptr);
            log::warn("STUDIO", QStringLiteral("player error: %1").arg(err != nullptr ? QString::fromUtf8(err->message) : QStringLiteral("unknown")));
            if (err != nullptr) g_error_free(err);
            failed = true;
        }
        gst_message_unref(msg);
    }
    gst_object_unref(bus);
    if (failed) {
        const QString file = file_;
        close();
        file_ = file;
        emit fileChanged();
        setState(QStringLiteral("error"));
        return;
    }
    gint64 v = 0;
    if (duration_ <= 0) {
        if (gst_element_query_duration(pipeline, GST_FORMAT_TIME, &v) && v > 0) duration_ = double(v) / GST_SECOND;
        GstElement *sinkBin = nullptr;
        g_object_get(pipeline, "video-sink", &sinkBin, nullptr);
        if (sinkBin != nullptr) {
            GstPad *pad = gst_element_get_static_pad(sinkBin, "sink");
            GstCaps *caps = pad != nullptr ? gst_pad_get_current_caps(pad) : nullptr;
            GstVideoInfo info;
            if (caps != nullptr && gst_video_info_from_caps(&info, caps) && info.fps_n > 0 && info.fps_d > 0) fps_ = double(info.fps_n) / info.fps_d;
            if (caps != nullptr) gst_caps_unref(caps);
            if (pad != nullptr) gst_object_unref(pad);
            gst_object_unref(sinkBin);
        }
    }
    if (gst_element_query_position(pipeline, GST_FORMAT_TIME, &v) && v >= 0) position_ = double(v) / GST_SECOND;
#ifdef OPENCRUISE_WITH_ALSA
    {
        std::lock_guard<std::mutex> lock(audioMutex_);
        if (audio_) audio_->gain = float(gain_ ? gain_() : 1.0);
    }
#endif
    emit positionChanged();
    updateData();
    if (ended) {
        gst_element_set_state(pipeline, GST_STATE_PAUSED);
        if (duration_ > 0) position_ = duration_;
        setState(QStringLiteral("ended"));
        emit positionChanged();
    }
#endif
}

QVariantMap StudioPlayer::trackPoint() const {
    if (track_.isEmpty() || !data_.contains(QStringLiteral("lat"))) return {};
    const double lat = data_.value(QStringLiteral("lat")).toDouble();
    const double x = data_.value(QStringLiteral("lon")).toDouble() * std::cos(lat * M_PI / 180);
    return {{QStringLiteral("x"), 0.5 + (x - trackX_) / trackScale_}, {QStringLiteral("y"), 0.5 + (-lat - trackY_) / trackScale_}};
}

void StudioPlayer::updateData() {
    QVariantMap m;
    if (!log_.isEmpty()) {
        // 今の位置より前の、いちばん新しい行
        const auto it = std::upper_bound(log_.cbegin(), log_.cend(), position_ + 0.05,
                                         [](double t, const QVariant &v) { return t < v.toMap().value(QStringLiteral("t")).toDouble(); });
        m = (it == log_.cbegin() ? *it : *(it - 1)).toMap();
    }
    if (m == data_) return;
    data_ = m;
    emit dataChanged();
}

bool StudioPlayer::makeThumbnail(const QString &file, const QString &jpeg) {
    QImage image;
    if (!file.endsWith(QLatin1String(".mp4"))) {
        QImageReader reader(file);
        const QSize s = reader.size();
        if (s.width() > 320) reader.setScaledSize(s.scaled(320, 320, Qt::KeepAspectRatio));
        image = reader.read();
    }
#ifdef OPENCRUISE_WITH_GST
    else {
        gst_init(nullptr, nullptr);
        GstElement *pipeline = gst_parse_launch("filesrc name=f ! decodebin ! videoconvert ! videoscale ! "
                                                "video/x-raw,format=RGB,width=320,pixel-aspect-ratio=1/1 ! appsink name=s sync=false max-buffers=1", nullptr);
        if (pipeline == nullptr) return false;
        GstElement *src = gst_bin_get_by_name(GST_BIN(pipeline), "f");
        GstElement *sink = gst_bin_get_by_name(GST_BIN(pipeline), "s");
        g_object_set(src, "location", file.toUtf8().constData(), nullptr);
        gst_element_set_state(pipeline, GST_STATE_PAUSED);
        if (gst_element_get_state(pipeline, nullptr, nullptr, 5 * GST_SECOND) == GST_STATE_CHANGE_SUCCESS) {
            // 始まりはカメラがまだ映っていないことがあるので、1 秒先の絵にする
            gint64 length = 0;
            if (gst_element_query_duration(pipeline, GST_FORMAT_TIME, &length) && length > 2 * gint64(GST_SECOND)) {
                gst_element_seek_simple(pipeline, GST_FORMAT_TIME, GstSeekFlags(GST_SEEK_FLAG_FLUSH | GST_SEEK_FLAG_KEY_UNIT | GST_SEEK_FLAG_SNAP_AFTER), GST_SECOND);
                gst_element_get_state(pipeline, nullptr, nullptr, 3 * GST_SECOND);
            }
            GstSample *sample = gst_app_sink_try_pull_preroll(GST_APP_SINK(sink), 2 * GST_SECOND);
            GstVideoInfo info;
            GstMapInfo map;
            if (sample != nullptr && gst_video_info_from_caps(&info, gst_sample_get_caps(sample))
                && gst_buffer_map(gst_sample_get_buffer(sample), &map, GST_MAP_READ)) {
                image = QImage(map.data, info.width, info.height, GST_VIDEO_INFO_PLANE_STRIDE(&info, 0), QImage::Format_RGB888).copy();
                gst_buffer_unmap(gst_sample_get_buffer(sample), &map);
            }
            if (sample != nullptr) gst_sample_unref(sample);
        }
        gst_element_set_state(pipeline, GST_STATE_NULL);
        gst_object_unref(src);
        gst_object_unref(sink);
        gst_object_unref(pipeline);
    }
#endif
    return !image.isNull() && image.save(jpeg, "JPG", 82);
}

} // namespace opencruise
