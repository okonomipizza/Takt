#pragma once
#include <stdbool.h>
void *takt_cancel_new(void);
void takt_cancel_set(void *token);
void takt_cancel_free(void *token);
void *takt_whisper_open(const char *model, bool gpu);
void takt_whisper_close(void *ctx);
const char *takt_whisper_run(void *ctx, const float *samples, int count, void *token);
