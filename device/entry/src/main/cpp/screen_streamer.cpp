#include "screen_streamer.h"

#include <arpa/inet.h>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <sys/socket.h>
#include <unistd.h>

#include <hilog/log.h>

#undef LOG_TAG
#define LOG_TAG "HMStreamer"
#define LOGI(...) OH_LOG_Print(LOG_APP, LOG_INFO, 0x4849, LOG_TAG, __VA_ARGS__)
#define LOGE(...) OH_LOG_Print(LOG_APP, LOG_ERROR, 0x4849, LOG_TAG, __VA_ARGS__)

namespace {
constexpr uint8_t kMagic[4] = {0x48, 0x4D, 0x53, 0x43}; // "HMSC"
constexpr uint8_t kVersion = 1;
constexpr uint8_t kCodecH264 = 0;

void putU32BE(uint8_t *p, uint32_t v) {
    p[0] = static_cast<uint8_t>((v >> 24) & 0xFF);
    p[1] = static_cast<uint8_t>((v >> 16) & 0xFF);
    p[2] = static_cast<uint8_t>((v >> 8) & 0xFF);
    p[3] = static_cast<uint8_t>(v & 0xFF);
}

void putI64BE(uint8_t *p, int64_t v) {
    auto u = static_cast<uint64_t>(v);
    for (int i = 0; i < 8; ++i) {
        p[i] = static_cast<uint8_t>((u >> (56 - 8 * i)) & 0xFF);
    }
}

// Encoder C callbacks ---------------------------------------------------------
void OnError(OH_AVCodec *, int32_t errorCode, void *) {
    LOGE("encoder error: %{public}d", errorCode);
}
void OnStreamChanged(OH_AVCodec *, OH_AVFormat *, void *) {}
void OnNeedInputBuffer(OH_AVCodec *, uint32_t, OH_AVBuffer *, void *) {
    // Surface-mode input: nothing to do here.
}
void OnNewOutputBuffer(OH_AVCodec *codec, uint32_t index, OH_AVBuffer *buffer, void *userData) {
    auto *self = static_cast<ScreenStreamer *>(userData);
    if (self != nullptr) {
        self->onEncodedBuffer(codec, index, buffer);
    }
}
} // namespace

ScreenStreamer &ScreenStreamer::instance() {
    static ScreenStreamer s;
    return s;
}

ScreenStreamer::~ScreenStreamer() {
    stop();
}

int ScreenStreamer::start(int port, int width, int height, int64_t bitrate, int fps) {
    bool expected = false;
    if (!running_.compare_exchange_strong(expected, true)) {
        LOGI("already running");
        return 0;
    }
    LOGI("start port=%{public}d %{public}dx%{public}d br=%{public}lld fps=%{public}d",
         port, width, height, static_cast<long long>(bitrate), fps);
    acceptThread_ = std::thread([this, port, width, height, bitrate, fps]() {
        acceptLoop(port, width, height, bitrate, fps);
    });
    return 0;
}

void ScreenStreamer::stop() {
    if (!running_.exchange(false)) {
        return;
    }
    LOGI("stop");
    if (listenFd_ >= 0) {
        ::shutdown(listenFd_, SHUT_RDWR);
        ::close(listenFd_);
        listenFd_ = -1;
    }
    {
        std::lock_guard<std::mutex> lock(writeMutex_);
        if (clientFd_ >= 0) {
            ::shutdown(clientFd_, SHUT_RDWR);
            ::close(clientFd_);
            clientFd_ = -1;
        }
    }
    if (acceptThread_.joinable()) {
        acceptThread_.join();
    }
    teardown();
    clientConnected_.store(false);
}

void ScreenStreamer::acceptLoop(int port, int width, int height, int64_t bitrate, int fps) {
    listenFd_ = ::socket(AF_INET, SOCK_STREAM, 0);
    if (listenFd_ < 0) {
        LOGE("socket() failed");
        running_.store(false);
        return;
    }
    int opt = 1;
    ::setsockopt(listenFd_, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt));

    sockaddr_in addr {};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(static_cast<uint16_t>(port));
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

    if (::bind(listenFd_, reinterpret_cast<sockaddr *>(&addr), sizeof(addr)) < 0) {
        LOGE("bind() failed on port %{public}d", port);
        ::close(listenFd_);
        listenFd_ = -1;
        running_.store(false);
        return;
    }
    if (::listen(listenFd_, 1) < 0) {
        LOGE("listen() failed");
        ::close(listenFd_);
        listenFd_ = -1;
        running_.store(false);
        return;
    }

    while (running_.load()) {
        LOGI("waiting for client on 127.0.0.1:%{public}d", port);
        int fd = ::accept(listenFd_, nullptr, nullptr);
        if (fd < 0) {
            if (running_.load()) {
                LOGE("accept() failed");
            }
            break;
        }
        int nodelay = 1;
        ::setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &nodelay, sizeof(nodelay));
        {
            std::lock_guard<std::mutex> lock(writeMutex_);
            clientFd_ = fd;
        }
        LOGI("client connected");

        if (!sendHeader(width, height, 0)) {
            LOGE("failed to send header");
            goto cleanup_client;
        }
        if (setupEncoder(width, height, bitrate, fps, &encoderWindow_) != 0) {
            LOGE("encoder setup failed");
            goto cleanup_client;
        }
        if (setupCapture(width, height, encoderWindow_) != 0) {
            LOGE("capture setup failed");
            goto cleanup_client;
        }
        clientConnected_.store(true);

        // Frames now flow via the encoder callback until the client disconnects
        // (detected by a failed write) or stop() is called.
        while (running_.load() && clientConnected_.load()) {
            uint8_t probe;
            ssize_t r = ::recv(fd, &probe, 1, MSG_PEEK);
            if (r == 0) {
                LOGI("client closed");
                break;
            }
            if (r < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) {
                break;
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(200));
        }

    cleanup_client:
        clientConnected_.store(false);
        teardown();
        {
            std::lock_guard<std::mutex> lock(writeMutex_);
            if (clientFd_ >= 0) {
                ::close(clientFd_);
                clientFd_ = -1;
            }
        }
        LOGI("client session ended");
    }
    running_.store(false);
}

int ScreenStreamer::setupEncoder(int width, int height, int64_t bitrate, int fps, OHNativeWindow **windowOut) {
    encoder_ = OH_VideoEncoder_CreateByMime(OH_AVCODEC_MIMETYPE_VIDEO_AVC);
    if (encoder_ == nullptr) {
        LOGE("OH_VideoEncoder_CreateByMime failed");
        return -1;
    }
    OH_AVCodecCallback cb;
    cb.onError = OnError;
    cb.onStreamChanged = OnStreamChanged;
    cb.onNeedInputBuffer = OnNeedInputBuffer;
    cb.onNewOutputBuffer = OnNewOutputBuffer;
    if (OH_VideoEncoder_RegisterCallback(encoder_, cb, this) != AV_ERR_OK) {
        LOGE("RegisterCallback failed");
        return -2;
    }

    OH_AVFormat *fmt = OH_AVFormat_Create();
    OH_AVFormat_SetIntValue(fmt, OH_MD_KEY_WIDTH, width);
    OH_AVFormat_SetIntValue(fmt, OH_MD_KEY_HEIGHT, height);
    OH_AVFormat_SetIntValue(fmt, OH_MD_KEY_PIXEL_FORMAT, AV_PIXEL_FORMAT_SURFACE_FORMAT);
    OH_AVFormat_SetDoubleValue(fmt, OH_MD_KEY_FRAME_RATE, static_cast<double>(fps));
    OH_AVFormat_SetLongValue(fmt, OH_MD_KEY_BITRATE, bitrate);
    OH_AVFormat_SetIntValue(fmt, OH_MD_KEY_VIDEO_ENCODE_BITRATE_MODE, CBR);
    OH_AVFormat_SetIntValue(fmt, OH_MD_KEY_I_FRAME_INTERVAL, 2000); // keyframe every 2s

    int ret = OH_VideoEncoder_Configure(encoder_, fmt);
    OH_AVFormat_Destroy(fmt);
    if (ret != AV_ERR_OK) {
        LOGE("Configure failed: %{public}d", ret);
        return -3;
    }
    // GetSurface MUST be called before Prepare for surface-input encoding.
    if (OH_VideoEncoder_GetSurface(encoder_, windowOut) != AV_ERR_OK || *windowOut == nullptr) {
        LOGE("GetSurface failed");
        return -5;
    }
    if (OH_VideoEncoder_Prepare(encoder_) != AV_ERR_OK) {
        LOGE("Prepare failed");
        return -4;
    }
    if (OH_VideoEncoder_Start(encoder_) != AV_ERR_OK) {
        LOGE("encoder Start failed");
        return -6;
    }
    LOGI("encoder started");
    return 0;
}

int ScreenStreamer::setupCapture(int width, int height, OHNativeWindow *window) {
    capture_ = OH_AVScreenCapture_Create();
    if (capture_ == nullptr) {
        LOGE("OH_AVScreenCapture_Create failed");
        return -1;
    }
    OH_AVScreenCaptureConfig config {};
    config.captureMode = OH_CAPTURE_HOME_SCREEN;
    config.dataType = OH_ORIGINAL_STREAM;
    // No audio.
    config.audioInfo.micCapInfo.audioSampleRate = 0;
    config.audioInfo.micCapInfo.audioChannels = 0;
    config.audioInfo.innerCapInfo.audioSampleRate = 0;
    config.audioInfo.innerCapInfo.audioChannels = 0;
    // Video via surface (RGBA).
    config.videoInfo.videoCapInfo.displayId = 0;
    config.videoInfo.videoCapInfo.videoFrameWidth = width;
    config.videoInfo.videoCapInfo.videoFrameHeight = height;
    config.videoInfo.videoCapInfo.videoSource = OH_VIDEO_SOURCE_SURFACE_RGBA;

    int ret = OH_AVScreenCapture_Init(capture_, config);
    if (ret != AV_SCREEN_CAPTURE_ERR_OK) {
        LOGE("AVScreenCapture_Init failed: %{public}d", ret);
        return -2;
    }
    ret = OH_AVScreenCapture_StartScreenCaptureWithSurface(capture_, window);
    if (ret != AV_SCREEN_CAPTURE_ERR_OK) {
        LOGE("StartScreenCaptureWithSurface failed: %{public}d", ret);
        return -3;
    }
    LOGI("capture started");
    return 0;
}

void ScreenStreamer::teardown() {
    if (capture_ != nullptr) {
        OH_AVScreenCapture_StopScreenCapture(capture_);
        OH_AVScreenCapture_Release(capture_);
        capture_ = nullptr;
    }
    if (encoder_ != nullptr) {
        OH_VideoEncoder_Stop(encoder_);
        OH_VideoEncoder_Destroy(encoder_);
        encoder_ = nullptr;
    }
    encoderWindow_ = nullptr;
}

void ScreenStreamer::onEncodedBuffer(OH_AVCodec *codec, uint32_t index, OH_AVBuffer *buffer) {
    OH_AVCodecBufferAttr attr {};
    if (OH_AVBuffer_GetBufferAttr(buffer, &attr) != AV_ERR_OK || attr.size <= 0) {
        OH_VideoEncoder_FreeOutputBuffer(codec, index);
        return;
    }
    uint8_t *addr = OH_AVBuffer_GetAddr(buffer);
    if (addr == nullptr) {
        OH_VideoEncoder_FreeOutputBuffer(codec, index);
        return;
    }
    const uint8_t *es = addr + attr.offset;
    const uint32_t esLen = static_cast<uint32_t>(attr.size);

    uint8_t flags = 0;
    if (attr.flags & AVCODEC_BUFFER_FLAGS_CODEC_DATA) flags |= 0x01; // config (SPS/PPS)
    if (attr.flags & AVCODEC_BUFFER_FLAGS_SYNC_FRAME) flags |= 0x02; // keyframe

    // Packet = [u32 payloadLen][payload]; payload = [u8 flags][i64 pts][es]
    const uint32_t payloadLen = 1 + 8 + esLen;
    uint8_t prefix[4 + 1 + 8];
    putU32BE(prefix, payloadLen);
    prefix[4] = flags;
    putI64BE(prefix + 5, attr.pts);

    {
        std::lock_guard<std::mutex> lock(writeMutex_);
        if (clientFd_ >= 0) {
            bool ok = true;
            // Write header chunk then ES.
            size_t off = 0;
            const size_t plen = sizeof(prefix);
            while (off < plen) {
                ssize_t w = ::send(clientFd_, prefix + off, plen - off, MSG_NOSIGNAL);
                if (w <= 0) { ok = false; break; }
                off += static_cast<size_t>(w);
            }
            if (ok) {
                off = 0;
                while (off < esLen) {
                    ssize_t w = ::send(clientFd_, es + off, esLen - off, MSG_NOSIGNAL);
                    if (w <= 0) { ok = false; break; }
                    off += static_cast<size_t>(w);
                }
            }
            if (!ok) {
                clientConnected_.store(false);
            }
        }
    }
    OH_VideoEncoder_FreeOutputBuffer(codec, index);
}

bool ScreenStreamer::sendHeader(int width, int height, int rotation) {
    uint8_t hdr[20];
    std::memcpy(hdr, kMagic, 4);
    hdr[4] = kVersion;
    hdr[5] = kCodecH264;
    hdr[6] = 0; // flags
    hdr[7] = 0; // reserved
    putU32BE(hdr + 8, static_cast<uint32_t>(width));
    putU32BE(hdr + 12, static_cast<uint32_t>(height));
    putU32BE(hdr + 16, static_cast<uint32_t>(rotation));
    return writeAll(hdr, sizeof(hdr));
}

bool ScreenStreamer::writeAll(const uint8_t *data, size_t len) {
    std::lock_guard<std::mutex> lock(writeMutex_);
    if (clientFd_ < 0) return false;
    size_t off = 0;
    while (off < len) {
        ssize_t w = ::send(clientFd_, data + off, len - off, MSG_NOSIGNAL);
        if (w <= 0) return false;
        off += static_cast<size_t>(w);
    }
    return true;
}
