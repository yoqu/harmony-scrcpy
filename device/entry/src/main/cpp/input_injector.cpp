#include "input_injector.h"

#include <arpa/inet.h>
#include <cerrno>
#include <cstring>
#include <ctime>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <sys/socket.h>
#include <unistd.h>

#include <hilog/log.h>

#undef LOG_TAG
#define LOG_TAG "HMInput"
#define LOGI(...) OH_LOG_Print(LOG_APP, LOG_INFO, 0x4849, LOG_TAG, __VA_ARGS__)
#define LOGE(...) OH_LOG_Print(LOG_APP, LOG_ERROR, 0x4849, LOG_TAG, __VA_ARGS__)

namespace {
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
} // namespace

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
    acceptThread_ = std::thread([this, port]() { acceptLoop(port); });
    return 0;
}

void InputInjector::stop() {
    if (!running_.exchange(false)) return;
    if (listenFd_ >= 0) { ::shutdown(listenFd_, SHUT_RDWR); ::close(listenFd_); listenFd_ = -1; }
    if (clientFd_ >= 0) { ::shutdown(clientFd_, SHUT_RDWR); ::close(clientFd_); clientFd_ = -1; }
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
        } else {
            LOGE("unknown input msg type %{public}d", type);
            break;
        }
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
