#include "screen_streamer.h"
#include "input_injector.h"

#include <napi/native_api.h>

namespace {

int32_t getInt(napi_env env, napi_value v, int32_t fallback) {
    int32_t out = fallback;
    napi_get_value_int32(env, v, &out);
    return out;
}

napi_value Start(napi_env env, napi_callback_info info) {
    size_t argc = 5;
    napi_value args[5] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int port = getInt(env, args[0], 8642);
    int width = getInt(env, args[1], 720);
    int height = getInt(env, args[2], 1560);
    int64_t bitrate = static_cast<int64_t>(getInt(env, args[3], 8000000));
    int fps = getInt(env, args[4], 60);

    int rc = ScreenStreamer::instance().start(port, width, height, bitrate, fps);

    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

napi_value Stop(napi_env env, napi_callback_info info) {
    ScreenStreamer::instance().stop();
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    return undefined;
}

napi_value IsStreaming(napi_env env, napi_callback_info info) {
    napi_value result;
    napi_get_boolean(env, ScreenStreamer::instance().isStreaming(), &result);
    return result;
}

napi_value StartInput(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int port = getInt(env, args[0], 8643);
    int rc = InputInjector::instance().start(port);
    napi_value result;
    napi_create_int32(env, rc, &result);
    return result;
}

napi_value StopInput(napi_env env, napi_callback_info info) {
    InputInjector::instance().stop();
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    return undefined;
}

napi_value RequestInputAuth(napi_env env, napi_callback_info info) {
    InputInjector::instance().requestAuthorization();
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    return undefined;
}

napi_value InputAuthStatus(napi_env env, napi_callback_info info) {
    napi_value result;
    napi_create_int32(env, InputInjector::instance().authorizationStatus(), &result);
    return result;
}

napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        {"start", nullptr, Start, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"stop", nullptr, Stop, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"isStreaming", nullptr, IsStreaming, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"startInput", nullptr, StartInput, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"stopInput", nullptr, StopInput, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"requestInputAuth", nullptr, RequestInputAuth, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"inputAuthStatus", nullptr, InputAuthStatus, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}

} // namespace

static napi_module streamerModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "streamer",
    .nm_priv = nullptr,
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterStreamerModule(void) {
    napi_module_register(&streamerModule);
}
