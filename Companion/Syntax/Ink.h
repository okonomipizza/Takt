#include <stdint.h>
typedef struct { uint32_t start, end, offset, limit; } TaktDecl;
int takt_highlight(const char *language, const char *query, const uint16_t *text, uint32_t length, uint8_t *colors, TaktDecl *rows, uint32_t capacity, uint32_t *count);
