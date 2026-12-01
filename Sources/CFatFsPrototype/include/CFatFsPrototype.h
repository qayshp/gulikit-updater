#ifndef GK_FATFS_PROTOTYPE_H
#define GK_FATFS_PROTOTYPE_H
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum { GK_FAT_READ = 1, GK_FAT_WRITE = 2, GK_FAT_SYNC = 3 };
typedef void (*GKFATTraceFn)(void *context, int operation, uint32_t lba,
                            uint32_t count);

/* The only backing store is the caller's disposable RAM image. Changes made
 * before an error are NOT rolled back. The caller must keep all buffers
 * disjoint and alive for the call. Callbacks are synchronous, and must not
 * reenter or mutate the backing bytes. The image must consist of complete
 * sectors. Missing sectors are never synthesized. 0 = success; no disk,
 * file-descriptor, USB, retry, overwrite, format, or firmware trust API.
 * Optional label is the original volume label, limited to its buffer size. */
int gk_fatfs_copy(uint8_t *image, size_t image_len, uint32_t sector_size,
                  const char *filename, const uint8_t *file_bytes, size_t file_len,
                  GKFATTraceFn trace, void *context,
                  char *label, size_t label_len, char *error, size_t error_len);

#ifdef __cplusplus
}
#endif
#endif
