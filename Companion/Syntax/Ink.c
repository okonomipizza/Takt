#include "Ink.h"
#include <tree_sitter/api.h>
#include <string.h>

static const TSLanguage *grammar(const char *name) {
#define LANG(n) extern const TSLanguage *tree_sitter_##n(void); if (!strcmp(name,#n)) return tree_sitter_##n();
    LANG(zig) LANG(go) LANG(swift) LANG(python) LANG(rust) LANG(nix)
    LANG(javascript) LANG(typescript) LANG(tsx) LANG(c) LANG(cpp)
    return NULL;
}

// Capture groups share the existing Reader palette.
static uint8_t ink(const char *s, uint32_t n) {
#define IS(x) (n >= sizeof(x)-1 && !memcmp(s,x,sizeof(x)-1) && (n == sizeof(x)-1 || s[sizeof(x)-1]=='.'))
    if (IS("comment")) return 1;
    if (IS("string") || IS("character") || IS("escape")) return 2;
    if (IS("keyword") || IS("conditional") || IS("repeat") || IS("include") || IS("exception")) return 4;
    if (IS("constant") || IS("boolean") || IS("number") || IS("float")) return 5;
    if (IS("function") || IS("method") || IS("constructor")) return 6;
    if (IS("type") || IS("module") || IS("namespace")) return 7;
    return 0;
}

int takt_highlight(const char *language, const char *query, const uint16_t *text, uint32_t length, uint8_t *colors, TaktDecl *rows, uint32_t capacity, uint32_t *count) {
    const TSLanguage *lang = grammar(language);
    if (!lang || !length || length > 1048576) return 0;
    TSParser *parser = ts_parser_new();
    int ok = 0;
    if (!ts_parser_set_language(parser,lang)) goto end;
    TSQueryError error;
    uint32_t offset;
    TSQuery *q = ts_query_new(lang,query,strlen(query),&offset,&error);
    if (!q) goto end;
    // Core returns unevaluated predicates. Never treat conditional captures
    // as unconditional (e.g. every identifier would become a type).
    for (uint32_t i=0;i<ts_query_pattern_count(q);i++) {
        uint32_t count;
        const TSQueryPredicateStep *steps = ts_query_predicates_for_pattern(q,i,&count);
        if (count) {
            uint32_t size;
            const char *op = ts_query_string_value_for_id(q,steps[0].value_id,&size);
            if (size!=4 || memcmp(op,"set!",4)) ts_query_disable_pattern(q,i);
        }
    }
    TSTree *tree = ts_parser_parse_string_encoding(parser,NULL,(const char*)text,length*2,TSInputEncodingUTF16LE);
    if (tree) {
        TSQueryCursor *cursor = ts_query_cursor_new();
        ts_query_cursor_exec(cursor,q,ts_tree_root_node(tree));
        TSQueryMatch match;
        while (ts_query_cursor_next_match(cursor,&match)) {
            for (uint16_t i=0;i<match.capture_count;i++) {
                TSQueryCapture c = match.captures[i];
                uint32_t size;
                const char *name = ts_query_capture_name_for_id(q,c.index,&size);
                uint8_t value = ink(name,size);
                uint32_t a = ts_node_start_byte(c.node)/2, b = ts_node_end_byte(c.node)/2;
                if (value && a<b && b<=length) memset(colors+a,value,b-a);
            }
        }
        ok = 1;
        ts_query_cursor_delete(cursor);
        if (rows && count && (!strcmp(language,"swift") || !strcmp(language,"go") || !strcmp(language,"zig"))) {
            TSTreeCursor it = ts_tree_cursor_new(ts_tree_root_node(tree));
            bool done = false;
            while (!done && *count < capacity) {
                TSNode n = ts_tree_cursor_current_node(&it);
                const char *t = ts_node_type(n);
                if ((!strcmp(t,"function_declaration") || !strcmp(t,"method_declaration") ||
                     !strcmp(t,"type_spec") || !strcmp(t,"class_declaration") ||
                     !strcmp(t,"protocol_declaration") || !strcmp(t,"Decl")) && !ts_node_has_error(n)) {
                    rows[(*count)++] = (TaktDecl){ts_node_start_point(n).row+1,ts_node_end_point(n).row+1,
                                                  ts_node_start_byte(n)/2,ts_node_end_byte(n)/2};
                }
                if (ts_tree_cursor_goto_first_child(&it)) continue;
                while (!ts_tree_cursor_goto_next_sibling(&it)) {
                    if (!ts_tree_cursor_goto_parent(&it)) { done = true; break; }
                }
            }
            ts_tree_cursor_delete(&it);
        }
        ts_tree_delete(tree);
    }
    ts_query_delete(q);
end:
    ts_parser_delete(parser);
    return ok;
}
