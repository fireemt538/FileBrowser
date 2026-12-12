#import <Foundation/Foundation.h>
#include <stdint.h>

#define BM_KEY_FPID 0x2070u

/// Returns the payload-relative offset of the fpid item, or UINT32_MAX.
uint32_t bm_find_fpid(const uint8_t *data, size_t len);

/// Rewrites the bookmark's fpid item. Caller frees *out.
int bm_replace_fpid(const uint8_t *in, size_t in_len, const char *fpid,
                    uint8_t **out, size_t *out_len);
