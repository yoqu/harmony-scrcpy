#ifndef HARMONYMIRROR_INPUT_INJECTOR_H
#define HARMONYMIRROR_INPUT_INJECTOR_H

#include <atomic>
#include <cstdint>
#include <mutex>
#include <string>
#include <thread>

#include <database/pasteboard/oh_pasteboard.h>
#include <multimodalinput/oh_input_manager.h>

// Persistent control channel that injects pointer/key events with low latency
// and bridges the system pasteboard to the macOS client.
//
// The device acts as a TCP server on 127.0.0.1:<port>; the macOS client connects
// through an `hdc fport` tunnel and streams a compact binary protocol of input
// events. Each event is injected immediately via OH_Input_InjectTouchEvent /
// OH_Input_InjectKeyEvent so dragging follows the pointer in real time.
//
// Wire protocol (big-endian), one message at a time:
//   [u8 type]
//     type 1 TOUCH:          [u8 action(0=down,1=move,2=up)][i32 x][i32 y]   (in)
//     type 2 KEY:            [u8 action(0=down,1=up)][i32 keyCode]           (in)
//     type 3 SET_CLIPBOARD:  [u32 len][utf8 bytes]                           (in)
//     type 4 CLIPBOARD_TEXT: [u32 len][utf8 bytes]   (out — pushed to the
//           client whenever the local pasteboard changes; reads that fail,
//           e.g. for permission reasons, simply push nothing)
class InputInjector {
public:
    static InputInjector &instance();

    int start(int port);
    void stop();

    // Request system authorization to inject input (shows a one-time consent
    // dialog). Call while the app is foreground.
    void requestAuthorization();
    int authorizationStatus() const { return authStatus_.load(); }

    void onAuthStatus(Input_InjectionStatus status) { authStatus_.store(static_cast<int>(status)); }

private:
    InputInjector() = default;
    ~InputInjector();
    InputInjector(const InputInjector &) = delete;
    InputInjector &operator=(const InputInjector &) = delete;

    void acceptLoop(int port);
    void handleClient(int fd);
    void injectTouch(int action, int x, int y);
    void injectKey(int action, int keyCode);

    // Pasteboard bridge.
    void setClipboardText(const std::string &text);
    void startClipboardWatch();
    void stopClipboardWatch();
    void pushClipboardToClient(); // called from the pasteboard observer

    std::atomic<bool> running_{false};
    std::atomic<int> authStatus_{0}; // Input_InjectionStatus
    std::thread acceptThread_;
    int listenFd_ = -1;
    std::atomic<int> clientFd_{-1};

    OH_Pasteboard *pasteboard_ = nullptr;
    OH_PasteboardObserver *pasteboardObserver_ = nullptr;
    std::mutex clipboardMutex_; // guards lastSetFromClient_ and socket writes
    std::string lastSetFromClient_;

    friend void HmPasteboardChanged(void *context, Pasteboard_NotifyType type);
};

#endif // HARMONYMIRROR_INPUT_INJECTOR_H
