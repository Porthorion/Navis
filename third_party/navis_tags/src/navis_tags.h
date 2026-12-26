/* Read-only C interface over TagLib. SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Both readers do everything in one call (open, read, close) and return one
 * malloc'd buffer of records, so no handle or open file outlives the call:
 *   u8 kind, u32le key length, key, u32le value length, value
 * Strings are UTF-8 without a terminator. Kinds:
 *   'E' error (key is one of "open", "type", "unreadable", "oversized", "internal")
 *   'P' text property (repeated key = several values)
 *   'N' audio number, decimal
 *   'C' cover (key is the MIME type)   'X' cover left out, over max_cover
 *   'F' fingerprint input (key is the format)
 * NULL means out of memory. No C++ exception leaves these functions.
 */
#ifndef NAVIS_TAGS_H
#define NAVIS_TAGS_H
#include <stddef.h>
#include <stdint.h>

#ifdef _WIN32
#define NAVIS_TAGS_API __declspec(dllexport)
#else
#define NAVIS_TAGS_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* max_cover <= 0: no cover is read. */
NAVIS_TAGS_API uint8_t *navis_tags_read_path(const char *path,
                                             int64_t max_cover, int fingerprint,
                                             size_t *length);

/* The caller keeps ownership of fd and closes it, whatever the result. It is
 * read at explicit offsets: its own file offset is not used or moved. name may
 * be "" (only an extension hint). A descriptor that is not a regular file is
 * refused. Not on Windows. */
NAVIS_TAGS_API uint8_t *navis_tags_read_fd(int fd, const char *name,
                                           int64_t max_cover, int fingerprint,
                                           size_t *length);

NAVIS_TAGS_API void navis_tags_free(uint8_t *buffer);

/* For the tests. guard: 0 if what the standard library allocates is counted
 * here. limits: negative is the default; fail: the allocation of a read that
 * fails, and all after it unless once. last: of the last read on this thread,
 * its allocations and the bytes it still held and held at least. limits and
 * last exist only in a build with NAVIS_TEST_HOOKS. */
NAVIS_TAGS_API int navis_tags_test_guard(void);
NAVIS_TAGS_API void navis_tags_test_limits(int64_t heap, int64_t cpu_ms,
                                           int64_t fail, int once);
NAVIS_TAGS_API void navis_tags_test_last(int64_t *allocations, int64_t *used,
                                         int64_t *lowest);

#ifdef __cplusplus
}
#endif
#endif
