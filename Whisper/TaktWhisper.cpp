extern "C" {
#include "TaktWhisper.h"
}
#include "whisper.h"
#include <atomic>
#include <string>
#include <new>
using Flag = std::atomic<bool>;
void *takt_cancel_new() { return new(std::nothrow) Flag(false); }
void takt_cancel_set(void *token) { static_cast<Flag *>(token)->store(true); }
void takt_cancel_free(void *token) { delete static_cast<Flag *>(token); }
static bool cancelled(void *token) { return static_cast<Flag *>(token)->load(); }
struct Engine {
    whisper_context *ctx;
    std::string text;
    ~Engine() { if (ctx) whisper_free(ctx); }
};
void *takt_whisper_open(const char *model, bool gpu) {
    auto params = whisper_context_default_params();
    params.use_gpu = gpu;
    auto engine = new(std::nothrow) Engine{};
    if (!engine) return nullptr;
    engine->ctx = whisper_init_from_file_with_params(model,params);
    if (!engine->ctx) { delete engine; return nullptr; }
    return engine;
}
void takt_whisper_close(void *ctx) { delete static_cast<Engine *>(ctx); }
// Called serially by the Swift worker. Result is valid until its next call.
const char *takt_whisper_run(void *ctx,const float *samples,int count,void *token) {
    auto engine = static_cast<Engine *>(ctx);
    auto p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    p.language = "ja";
    p.n_threads = 4;
    p.greedy.best_of = 1;
    p.temperature_inc = 0.0f; // Avoid retrying uncertain clips at higher temperatures.
    p.no_context = true;
    p.print_progress = p.print_realtime = p.print_timestamps = p.print_special = false;
    p.suppress_nst = true;
    p.abort_callback = cancelled;
    p.abort_callback_user_data = token;
    engine->text.clear();
    if (cancelled(token) || whisper_full(engine->ctx,p,samples,count) || cancelled(token)) return nullptr;
    for (int i=0;i<whisper_full_n_segments(engine->ctx);++i) {
        if (whisper_full_get_segment_no_speech_prob(engine->ctx,i) < 0.45f)
            engine->text += whisper_full_get_segment_text(engine->ctx,i);
    }
    return engine->text.c_str();
}
