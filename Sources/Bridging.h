#import <Foundation/Foundation.h>
#include <stdint.h>
#include <zlib.h>

/// Grants R/W sandbox access to `target`. Must live under
/// /private/var/mobile/Media or /private/var/mobile/Containers.
/// Returns 0 on success, -1 on failure (message in *error, malloc'd).
int bs_grant(const char *target, char **error);

/// Consumes a sandbox extension token. Returns handle >= 0 on success.
int64_t bs_consume(const char *token);

/// Issues a persistent R/W token for `path` (requires existing access). malloc'd.
char *bs_issue(const char *path);

/// Releases a handle returned by bs_consume.
int bs_release(int64_t handle);

/// Escape log, newest last.
NSArray<NSString *> *bs_log_lines(void);
void bs_clear_log(void);
