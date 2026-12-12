#import "bs_bookmark.h"
#include <string.h>
#include <stdlib.h>

#define BM_TYPE_STRING 0x101u
#define BM_MAGIC       0x6b6f6f62u

static size_t align4(size_t n) { return (n + 3) & ~(size_t)3; }

static uint32_t rd(const uint8_t *b, size_t len, size_t off, BOOL *ok) {
    if (!*ok || off + 4 > len) { *ok = NO; return 0; }
    uint32_t v; memcpy(&v, b + off, 4); return v;
}
static void wr(uint8_t *b, size_t off, uint32_t v) { memcpy(b + off, &v, 4); }

// payload-relative offsets only ever grow/shrink by delta when they sit
// strictly past the replaced item.
static void fix_field(uint8_t *b, size_t off, size_t len, uint32_t limit, ptrdiff_t delta) {
    if (off + 4 > len) return;
    uint32_t v; memcpy(&v, b + off, 4);
    if (v > limit) { v = (uint32_t)((ptrdiff_t)v + delta); memcpy(b + off, &v, 4); }
}

static uint32_t find_key(const uint8_t *b, size_t len, size_t header,
                         uint32_t wanted, BOOL *ok) {
    uint32_t toc = rd(b, len, header, ok);
    for (int chain = 0; toc && *ok && chain < 16; chain++) {
        if (header + (size_t)toc + 20 > len) { *ok = NO; break; }
        size_t base = header + toc;
        uint32_t next  = rd(b, len, base + 12, ok);
        uint32_t count = rd(b, len, base + 16, ok);
        if (!*ok || count > 512) { *ok = NO; break; }
        for (uint32_t i = 0; i < count; i++) {
            size_t e = base + 20 + (size_t)i * 12;
            if (e + 12 > len) { *ok = NO; break; }
            uint32_t key = rd(b, len, e, ok);
            uint32_t off = rd(b, len, e + 4, ok);
            if (!*ok) break;
            if (key == wanted) return off;
        }
        toc = next;
    }
    return UINT32_MAX;
}

uint32_t bm_find_fpid(const uint8_t *data, size_t len) {
    if (!data || len < 16) return UINT32_MAX;
    BOOL ok = YES;
    if (rd(data, len, 0, &ok) != BM_MAGIC) return UINT32_MAX;
    uint32_t total = rd(data, len, 4, &ok);
    if (!ok || total > len || total < 16) return UINT32_MAX;
    uint32_t header = rd(data, total, 12, &ok);
    if (!ok || header < 16 || (size_t)header + 4 > total) return UINT32_MAX;
    return find_key(data, total, header, BM_KEY_FPID, &ok);
}

int bm_replace_fpid(const uint8_t *in, size_t in_len, const char *fpid,
                    uint8_t **out, size_t *out_len) {
    if (!in || in_len < 16 || !fpid || !out || !out_len) return 0;

    BOOL ok = YES;
    if (rd(in, in_len, 0, &ok) != BM_MAGIC) return 0;
    uint32_t total = rd(in, in_len, 4, &ok);
    if (!ok || total > in_len || total < 16) return 0;

    uint32_t header = rd(in, total, 12, &ok);
    if (!ok || header < 16 || (size_t)header + 4 > total) return 0;

    uint32_t voff = find_key(in, total, header, BM_KEY_FPID, &ok);
    if (!ok || voff == UINT32_MAX) return 0;

    size_t item = (size_t)header + voff;
    if (item + 8 > total) return 0;

    uint32_t old_size = rd(in, total, item, &ok);
    uint32_t old_type = rd(in, total, item + 4, &ok);
    if (!ok || (old_type & 0xff) != 0x01) return 0;

    size_t old_span = 8 + align4(old_size);
    if (item + old_span > total) return 0;

    size_t new_size = strlen(fpid);
    size_t new_span = 8 + align4(new_size);
    ptrdiff_t delta = (ptrdiff_t)new_span - (ptrdiff_t)old_span;
    size_t new_total = (size_t)((ptrdiff_t)total + delta);

    uint8_t *buf = calloc(1, new_total);
    if (!buf) return 0;

    memcpy(buf, in, item);
    wr(buf, item, (uint32_t)new_size);
    wr(buf, item + 4, BM_TYPE_STRING);
    memcpy(buf + item + 8, fpid, new_size);
    memcpy(buf + item + new_span, in + item + old_span, total - (item + old_span));

    if (delta != 0) {
        // 1. the payload's first-TOC pointer
        fix_field(buf, header, new_total, voff, delta);

        // 2. every TOC entry value offset, then 3. offsets nested in
        //    array / dictionary / relative-URL items.
        uint32_t toc; memcpy(&toc, buf + header, 4);
        for (int chain = 0; toc && chain < 16; chain++) {
            size_t base = (size_t)header + toc;
            if (base + 20 > new_total) break;
            uint32_t next;  memcpy(&next,  buf + base + 12, 4);
            uint32_t count; memcpy(&count, buf + base + 16, 4);
            if (count > 512) break;

            for (uint32_t i = 0; i < count; i++) {
                size_t e = base + 20 + (size_t)i * 12;
                if (e + 12 > new_total) break;
                fix_field(buf, e + 4, new_total, voff, delta);

                uint32_t off; memcpy(&off, buf + e + 4, 4);
                size_t v = (size_t)header + off;
                if (v + 8 > new_total) continue;
                uint32_t vsize = 0, vtype = 0;
                memcpy(&vsize, buf + v, 4);
                memcpy(&vtype, buf + v + 4, 4);
                if (v + 8 + vsize > new_total) continue;

                if (vtype == 0x601 || vtype == 0x701) {
                    for (uint32_t k = 0; k + 4 <= vsize; k += 4)
                        fix_field(buf, v + 8 + k, new_total, voff, delta);
                } else if (vtype == 0x902 && vsize >= 8) {
                    fix_field(buf, v + 8, new_total, voff, delta);
                    fix_field(buf, v + 12, new_total, voff, delta);
                }
            }
            toc = next;
        }
    }

    wr(buf, 4, (uint32_t)new_total);
    *out = buf;
    *out_len = new_total;
    return 1;
}
