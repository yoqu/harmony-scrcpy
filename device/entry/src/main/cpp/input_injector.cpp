#include "input_injector.h"

#include <arpa/inet.h>
#include <cerrno>
#include <cstring>
#include <ctime>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <sys/socket.h>
#include <unistd.h>
#include <vector>

#include <database/udmf/udmf.h>
#include <database/udmf/uds.h>
#include <hilog/log.h>

#undef LOG_TAG
#define LOG_TAG "HMInput"
#define LOGI(...) OH_LOG_Print(LOG_APP, LOG_INFO, 0x4849, LOG_TAG, __VA_ARGS__)
#define LOGE(...) OH_LOG_Print(LOG_APP, LOG_ERROR, 0x4849, LOG_TAG, __VA_ARGS__)

namespace {
constexpr uint32_t kMaxClipboardBytes = 1u << 20;

int64_t nowMicros() {
    struct timespec ts {};
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return static_cast<int64_t>(ts.tv_sec) * 1000000 + ts.tv_nsec / 1000;
}

int32_t readI32BE(const uint8_t *p) {
    return (static_cast<int32_t>(p[0]) << 24) | (static_cast<int32_t>(p[1]) << 16) |
           (static_cast<int32_t>(p[2]) << 8) | static_cast<int32_t>(p[3]);
}

// Map wire action (0=down,1=move,2=up) to Input_TouchEventAction.
int touchAction(uint8_t a) {
    switch (a) {
        case 0: return TOUCH_ACTION_DOWN;
        case 1: return TOUCH_ACTION_MOVE;
        case 2: return TOUCH_ACTION_UP;
        default: return TOUCH_ACTION_CANCEL;
    }
}

void AuthCallback(Input_InjectionStatus status) {
    LOGI("injection auth status: %{public}d", static_cast<int>(status));
    InputInjector::instance().onAuthStatus(status);
}

// Read the system pasteboard's primary plain text. Empty when there is none
// or the read is denied (background app without READ_PASTEBOARD).
std::string ReadPasteboardText(OH_Pasteboard *pb) {
    if (pb == nullptr) return {};
    std::string out;
    int status = -1;
    OH_UdmfData *data = OH_Pasteboard_GetData(pb, &status);
    if (data != nullptr) {
        if (status == 0) {
            OH_UdsPlainText *pt = OH_UdsPlainText_Create();
            if (pt != nullptr) {
                if (OH_UdmfData_GetPrimaryPlainText(data, pt) == 0) {
                    const char *content = OH_UdsPlainText_GetContent(pt);
                    if (content != nullptr) out = content;
                }
                OH_UdsPlainText_Destroy(pt);
            }
        }
        OH_UdmfData_Destroy(data);
    }
    if (status != 0) LOGE("pasteboard read failed status=%{public}d", status);
    return out;
}

bool WritePasteboardText(OH_Pasteboard *pb, const std::string &text) {
    if (pb == nullptr) return false;
    bool ok = false;
    OH_UdmfData *data = OH_UdmfData_Create();
    OH_UdmfRecord *record = OH_UdmfRecord_Create();
    OH_UdsPlainText *pt = OH_UdsPlainText_Create();
    if (data != nullptr && record != nullptr && pt != nullptr &&
        OH_UdsPlainText_SetContent(pt, text.c_str()) == 0 &&
        OH_UdmfRecord_AddPlainText(record, pt) == 0 &&
        OH_UdmfData_AddRecord(data, record) == 0) {
        int rc = OH_Pasteboard_SetData(pb, data);
        ok = (rc == 0);
        if (!ok) LOGE("pasteboard write failed rc=%{public}d", rc);
    }
    if (pt != nullptr) OH_UdsPlainText_Destroy(pt);
    if (record != nullptr) OH_UdmfRecord_Destroy(record);
    if (data != nullptr) OH_UdmfData_Destroy(data);
    return ok;
}

bool SendAll(int fd, const uint8_t *buf, size_t n) {
    size_t off = 0;
    while (off < n) {
        ssize_t w = ::send(fd, buf + off, n - off, MSG_NOSIGNAL);
        if (w <= 0) {
            if (w < 0 && errno == EINTR) continue;
            return false;
        }
        off += static_cast<size_t>(w);
    }
    return true;
}
} // namespace

// Pasteboard observer trampoline (friend of InputInjector).
void HmPasteboardChanged(void *context, Pasteboard_NotifyType type) {
    (void)context;
    if (type != NOTIFY_LOCAL_DATA_CHANGE) return;
    InputInjector::instance().pushClipboardToClient();
}

InputInjector &InputInjector::instance() {
    static InputInjector s;
    return s;
}

InputInjector::~InputInjector() { stop(); }

void InputInjector::requestAuthorization() {
    Input_InjectionStatus status = UNAUTHORIZED;
    if (OH_Input_QueryAuthorizedStatus(&status) == INPUT_SUCCESS) {
        authStatus_.store(static_cast<int>(status));
        if (status == AUTHORIZED) {
            LOGI("injection already authorized");
            return;
        }
    }
    int rc = OH_Input_RequestInjection(AuthCallback);
    LOGI("OH_Input_RequestInjection rc=%{public}d", rc);
}

int InputInjector::start(int port) {
    bool expected = false;
    if (!running_.compare_exchange_strong(expected, true)) return 0;
    LOGI("input start port=%{public}d", port);
    startClipboardWatch();
    acceptThread_ = std::thread([this, port]() { acceptLoop(port); });
    return 0;
}

void InputInjector::stop() {
    if (!running_.exchange(false)) return;
    stopClipboardWatch();
    if (listenFd_ >= 0) { ::shutdown(listenFd_, SHUT_RDWR); ::close(listenFd_); listenFd_ = -1; }
    int cfd = clientFd_.exchange(-1);
    if (cfd >= 0) { ::shutdown(cfd, SHUT_RDWR); ::close(cfd); }
    if (acceptThread_.joinable()) acceptThread_.join();
    OH_Input_CancelInjection();
}

void InputInjector::acceptLoop(int port) {
    listenFd_ = ::socket(AF_INET, SOCK_STREAM, 0);
    if (listenFd_ < 0) { LOGE("socket failed"); running_.store(false); return; }
    int opt = 1;
    ::setsockopt(listenFd_, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt));
    sockaddr_in addr {};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(static_cast<uint16_t>(port));
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (::bind(listenFd_, reinterpret_cast<sockaddr *>(&addr), sizeof(addr)) < 0) {
        LOGE("bind failed port=%{public}d", port); ::close(listenFd_); listenFd_ = -1;
        running_.store(false); return;
    }
    ::listen(listenFd_, 1);
    while (running_.load()) {
        LOGI("input waiting for client on :%{public}d", port);
        int fd = ::accept(listenFd_, nullptr, nullptr);
        if (fd < 0) { if (running_.load()) LOGE("accept failed"); break; }
        int nodelay = 1;
        ::setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &nodelay, sizeof(nodelay));
        clientFd_ = fd;
        LOGI("input client connected");
        pushClipboardToClient(); // initial device→Mac sync (best effort)
        handleClient(fd);
        clientFd_ = -1;
        ::close(fd);
        LOGI("input client disconnected");
    }
    running_.store(false);
}

// Read exactly n bytes; returns false on EOF/error.
static bool readExact(int fd, uint8_t *buf, size_t n) {
    size_t off = 0;
    while (off < n) {
        ssize_t r = ::recv(fd, buf + off, n - off, 0);
        if (r <= 0) {
            if (r < 0 && (errno == EINTR)) continue;
            return false;
        }
        off += static_cast<size_t>(r);
    }
    return true;
}

void InputInjector::handleClient(int fd) {
    uint8_t type;
    while (running_.load()) {
        if (!readExact(fd, &type, 1)) break;
        if (type == 1) { // TOUCH: action(1) + x(4) + y(4)
            uint8_t buf[9];
            if (!readExact(fd, buf, 9)) break;
            injectTouch(touchAction(buf[0]), readI32BE(buf + 1), readI32BE(buf + 5));
        } else if (type == 2) { // KEY: action(1) + keycode(4)
            uint8_t buf[5];
            if (!readExact(fd, buf, 5)) break;
            injectKey(buf[0] == 0 ? KEY_ACTION_DOWN : KEY_ACTION_UP, readI32BE(buf + 1));
        } else if (type == 3) { // SET_CLIPBOARD: len(4) + utf8 bytes
            uint8_t lenBuf[4];
            if (!readExact(fd, lenBuf, 4)) break;
            uint32_t len = static_cast<uint32_t>(readI32BE(lenBuf));
            if (len > kMaxClipboardBytes) { LOGE("clipboard payload too large: %{public}u", len); break; }
            std::vector<uint8_t> payload(len);
            if (len > 0 && !readExact(fd, payload.data(), len)) break;
            setClipboardText(std::string(reinterpret_cast<const char *>(payload.data()), len));
        } else {
            LOGE("unknown input msg type %{public}d", type);
            break;
        }
    }
}

// MARK: - Pasteboard bridge

void InputInjector::setClipboardText(const std::string &text) {
    {
        std::lock_guard<std::mutex> lock(clipboardMutex_);
        lastSetFromClient_ = text;
    }
    if (!WritePasteboardText(pasteboard_, text)) {
        LOGE("setClipboardText failed (%{public}zu bytes)", text.size());
    }
}

void InputInjector::startClipboardWatch() {
    pasteboard_ = OH_Pasteboard_Create();
    if (pasteboard_ == nullptr) { LOGE("OH_Pasteboard_Create failed"); return; }
    pasteboardObserver_ = OH_PasteboardObserver_Create();
    if (pasteboardObserver_ == nullptr) return;
    OH_PasteboardObserver_SetData(pasteboardObserver_, nullptr, HmPasteboardChanged, nullptr);
    int rc = OH_Pasteboard_Subscribe(pasteboard_, NOTIFY_LOCAL_DATA_CHANGE, pasteboardObserver_);
    if (rc != 0) LOGE("pasteboard subscribe rc=%{public}d", rc);
}

void InputInjector::stopClipboardWatch() {
    if (pasteboard_ != nullptr && pasteboardObserver_ != nullptr) {
        OH_Pasteboard_Unsubscribe(pasteboard_, NOTIFY_LOCAL_DATA_CHANGE, pasteboardObserver_);
    }
    if (pasteboardObserver_ != nullptr) { OH_PasteboardObserver_Destroy(pasteboardObserver_); pasteboardObserver_ = nullptr; }
    if (pasteboard_ != nullptr) { OH_Pasteboard_Destroy(pasteboard_); pasteboard_ = nullptr; }
}

// Push the current pasteboard text to the connected client as
// [u8 4][u32 len][bytes]. Skips echoes of text the client itself just set.
void InputInjector::pushClipboardToClient() {
    int fd = clientFd_.load();
    if (fd < 0) return;
    std::string text = ReadPasteboardText(pasteboard_);
    if (text.empty() || text.size() > kMaxClipboardBytes) return;
    std::lock_guard<std::mutex> lock(clipboardMutex_);
    if (text == lastSetFromClient_) return;
    uint8_t header[5];
    header[0] = 4;
    uint32_t len = static_cast<uint32_t>(text.size());
    header[1] = static_cast<uint8_t>(len >> 24);
    header[2] = static_cast<uint8_t>(len >> 16);
    header[3] = static_cast<uint8_t>(len >> 8);
    header[4] = static_cast<uint8_t>(len);
    if (!SendAll(fd, header, sizeof(header)) ||
        !SendAll(fd, reinterpret_cast<const uint8_t *>(text.data()), text.size())) {
        LOGE("clipboard push failed");
    }
}

void InputInjector::injectTouch(int action, int x, int y) {
    Input_TouchEvent *e = OH_Input_CreateTouchEvent();
    if (e == nullptr) return;
    OH_Input_SetTouchEventAction(e, action);
    OH_Input_SetTouchEventFingerId(e, 0);
    OH_Input_SetTouchEventDisplayX(e, x);
    OH_Input_SetTouchEventDisplayY(e, y);
    OH_Input_SetTouchEventDisplayId(e, 0);
    OH_Input_SetTouchEventActionTime(e, nowMicros());
    int rc = OH_Input_InjectTouchEvent(e);
    if (rc != INPUT_SUCCESS) {
        static int errCount = 0;
        if (errCount++ % 60 == 0) LOGE("InjectTouchEvent rc=%{public}d (auth=%{public}d)", rc, authStatus_.load());
    }
    OH_Input_DestroyTouchEvent(&e);
}

void InputInjector::injectKey(int action, int keyCode) {
    Input_KeyEvent *e = OH_Input_CreateKeyEvent();
    if (e == nullptr) return;
    OH_Input_SetKeyEventAction(e, action);
    OH_Input_SetKeyEventKeyCode(e, keyCode);
    OH_Input_SetKeyEventActionTime(e, nowMicros());
    int rc = OH_Input_InjectKeyEvent(e);
    if (rc != INPUT_SUCCESS) LOGE("InjectKeyEvent rc=%{public}d", rc);
    OH_Input_DestroyKeyEvent(&e);
}
