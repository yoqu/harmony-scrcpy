#ifndef HARMONYMIRROR_SCREEN_STREAMER_H
#define HARMONYMIRROR_SCREEN_STREAMER_H

#include <atomic>
#include <cstdint>
#include <mutex>
#include <thread>

#include <multimedia/player_framework/native_avscreen_capture.h>
#include <multimedia/player_framework/native_avscreen_capture_base.h>
#include <multimedia/player_framework/native_avcodec_videoencoder.h>
#include <multimedia/player_framework/native_avcodec_base.h>
#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avbuffer_info.h>
#include <multimedia/player_framework/native_avformat.h>

// Single screen-capture → H.264 encode → TCP stream pipeline.
//
// The device acts as a TCP server bound to 127.0.0.1:<port>; the macOS client
// connects through an `hdc fport` tunnel. On connect, a fixed StreamHeader is
// sent, followed by length-prefixed H.264 packets matching the Swift
// HarmonyKit StreamProtocol.
class ScreenStreamer {
public:
    static ScreenStreamer &instance();

    // Returns 0 on success, negative on failure.
    int start(int port, int width, int height, int64_t bitrate, int fps);
    void stop();
    bool isStreaming() const { return clientConnected_.load(); }

    // Internal: invoked from the encoder output callback.
    void onEncodedBuffer(OH_AVCodec *codec, uint32_t index, OH_AVBuffer *buffer);

private:
    ScreenStreamer() = default;
    ~ScreenStreamer();
    ScreenStreamer(const ScreenStreamer &) = delete;
    ScreenStreamer &operator=(const ScreenStreamer &) = delete;

    void acceptLoop(int port, int width, int height, int64_t bitrate, int fps);
    int setupEncoder(int width, int height, int64_t bitrate, int fps, OHNativeWindow **windowOut);
    int setupCapture(int width, int height, OHNativeWindow *window);
    void teardown();

    bool sendHeader(int width, int height, int rotation);
    bool writeAll(const uint8_t *data, size_t len);

    std::atomic<bool> running_{false};
    std::atomic<bool> clientConnected_{false};

    std::thread acceptThread_;

    int listenFd_ = -1;
    int clientFd_ = -1;
    std::mutex writeMutex_;

    OH_AVCodec *encoder_ = nullptr;
    OH_AVScreenCapture *capture_ = nullptr;
    OHNativeWindow *encoderWindow_ = nullptr;
};

#endif // HARMONYMIRROR_SCREEN_STREAMER_H
