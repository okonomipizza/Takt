#pragma once
#include <stdint.h>
#include <stddef.h>
size_t takt_vt_text(const uint8_t *input, size_t len, uint8_t *out, size_t capacity);
void *takt_screen_new(uint16_t cols,uint16_t rows);
void takt_screen_free(void *screen);
size_t takt_screen_feed(void *screen,uint16_t cols,uint16_t rows,const uint8_t *bytes,size_t len,uint8_t *out,size_t capacity,uint16_t *cursor);
