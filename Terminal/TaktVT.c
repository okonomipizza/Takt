#include "TaktVT.h"
#include <ghostty/vt.h>

// Each command has an independent log, including when the harness replaces
// streamed deltas with the final aggregate. Replay only that bounded log.
size_t takt_vt_text(const uint8_t *input, size_t len, uint8_t *out, size_t capacity) {
    GhosttyTerminal terminal = NULL;
    GhosttyTerminalOptions options = {.cols=160, .rows=32, .max_scrollback=4096};
    if (ghostty_terminal_new(NULL,&terminal,options) != GHOSTTY_SUCCESS) return SIZE_MAX;
    ghostty_terminal_vt_write(terminal,input,len);
    GhosttyFormatter formatter = NULL;
    GhosttyFormatterTerminalOptions opt = {
        .size=sizeof(opt), .emit=GHOSTTY_FORMATTER_FORMAT_PLAIN, .unwrap=true, .trim=true
    };
    size_t written = SIZE_MAX;
    if (ghostty_formatter_terminal_new(NULL,&formatter,terminal,opt)==GHOSTTY_SUCCESS) {
        if (ghostty_formatter_format_buf(formatter,out,capacity,&written)!=GHOSTTY_SUCCESS)
            written=SIZE_MAX;
        ghostty_formatter_free(formatter);
    }
    ghostty_terminal_free(terminal);
    return written;
}

void *takt_screen_new(uint16_t cols,uint16_t rows) {
    GhosttyTerminal terminal = NULL;
    GhosttyTerminalOptions options = {.cols=cols,.rows=rows,.max_scrollback=4096};
    return ghostty_terminal_new(NULL,&terminal,options)==GHOSTTY_SUCCESS ? terminal : NULL;
}
void takt_screen_free(void *screen) {ghostty_terminal_free(screen);}
size_t takt_screen_feed(void *screen,uint16_t cols,uint16_t rows,const uint8_t *bytes,size_t len,uint8_t *out,size_t capacity,uint16_t *cursor) {
    uint16_t w=0,h=0;
    ghostty_terminal_get(screen,GHOSTTY_TERMINAL_DATA_COLS,&w);
    ghostty_terminal_get(screen,GHOSTTY_TERMINAL_DATA_ROWS,&h);
    if ((w!=cols || h!=rows) && ghostty_terminal_resize(screen,cols,rows,8,16)!=GHOSTTY_SUCCESS) return SIZE_MAX;
    if(len) ghostty_terminal_vt_write(screen,bytes,len);
    ghostty_terminal_get(screen,GHOSTTY_TERMINAL_DATA_CURSOR_X,cursor);
    ghostty_terminal_get(screen,GHOSTTY_TERMINAL_DATA_CURSOR_Y,cursor+1);
    GhosttyFormatter f=NULL;
    GhosttyFormatterTerminalOptions opt={.size=sizeof(opt),.emit=GHOSTTY_FORMATTER_FORMAT_PLAIN,.trim=true};
    if(ghostty_formatter_terminal_new(NULL,&f,screen,opt)!=GHOSTTY_SUCCESS)return SIZE_MAX;
    size_t n=0;
    GhosttyResult r=ghostty_formatter_format_buf(f,out,capacity,&n);
    ghostty_formatter_free(f);
    return r==GHOSTTY_SUCCESS?n:SIZE_MAX;
}
