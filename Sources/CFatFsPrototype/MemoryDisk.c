#include "include/CFatFsPrototype.h"
#include "vendor/ff.h"
#include "vendor/diskio.h"
#include <pthread.h>
#include <stdio.h>
#include <string.h>

/* FatFs's volume registry is process-global. No identifier supplied by callers
 * is ever interpreted as a host path, device number, or USB endpoint. */
static pthread_mutex_t fatfs_lock = PTHREAD_MUTEX_INITIALIZER;
static _Thread_local int in_call;

typedef struct {
    uint8_t *bytes;
    uint32_t sectors, sector_size, budget;
    GKFATTraceFn trace;
    void *context;
    int readonly;
    const char *fault;
    uint32_t fault_lba, fault_count;
} MemoryDisk;
static MemoryDisk *disk;

static int record(int op, LBA_t lba, UINT count) {
    if (!disk || disk->fault) return 0;
    if (!disk->budget) {
        disk->fault = "I/O limit exceeded";
    } else if (op != GK_FAT_SYNC &&
               (!count || lba >= disk->sectors || count > disk->sectors - lba)) {
        disk->fault = "outside supplied image";
    } else if (op == GK_FAT_WRITE && disk->readonly) {
        disk->fault = "unexpected write during readback";
    }
    if (disk->fault) {
        disk->fault_lba = lba;
        disk->fault_count = count;
        return 0;
    }
    --disk->budget;
    if (disk->trace) disk->trace(disk->context, op, lba, count);
    return 1;
}

DSTATUS disk_status(BYTE drive) {
    return drive || !disk ? STA_NOINIT : disk->readonly ? STA_PROTECT : 0;
}
DSTATUS disk_initialize(BYTE drive) { return disk_status(drive); }

DRESULT disk_read(BYTE drive, BYTE *dst, LBA_t lba, UINT count) {
    if (drive || !dst || !record(GK_FAT_READ, lba, count)) return RES_ERROR;
    memcpy(dst, disk->bytes + (size_t)lba * disk->sector_size,
           (size_t)count * disk->sector_size);
    return RES_OK;
}
DRESULT disk_write(BYTE drive, const BYTE *src, LBA_t lba, UINT count) {
    if (drive || !src || !record(GK_FAT_WRITE, lba, count)) return RES_ERROR;
    memcpy(disk->bytes + (size_t)lba * disk->sector_size, src,
           (size_t)count * disk->sector_size);
    return RES_OK;
}
DRESULT disk_ioctl(BYTE drive, BYTE request, void *out) {
    if (drive || !disk || disk->fault) return RES_ERROR;
    if (request == CTRL_SYNC) return record(GK_FAT_SYNC, 0, 0) ? RES_OK : RES_ERROR;
    if (!out) return RES_PARERR;
    switch (request) {
        case GET_SECTOR_SIZE:  *(WORD *)out = (WORD)disk->sector_size; return RES_OK;
        case GET_SECTOR_COUNT: *(LBA_t *)out = disk->sectors; return RES_OK;
        case GET_BLOCK_SIZE:   *(DWORD *)out = 1; return RES_OK;
        default: return RES_PARERR;
    }
}

static int ordinary_name(const char *name) {
    if (!name) return 0;
    size_t n = strnlen(name, FF_MAX_LFN + 1);
    if (!n || n > FF_MAX_LFN || name[0] == '.' || name[0] == ' ' ||
        name[n - 1] == '.' || name[n - 1] == ' ') return 0;
    for (size_t i = 0; i < n; ++i) {
        unsigned char c = (unsigned char)name[i];
        if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
              (c >= '0' && c <= '9') || c == '_' || c == '-' ||
              c == '.' || c == ' ')) return 0;
    }
    return 1;
}

int gk_fatfs_copy(uint8_t *image, size_t image_len, uint32_t sector_size,
                  const char *filename, const uint8_t *file_bytes, size_t file_len,
                  GKFATTraceFn trace, void *context, char *label, size_t label_len,
                  char *error, size_t error_len) {
    if (error && error_len) *error = 0;
    if (label && label_len) *label = 0;
    if (in_call || !image || !file_bytes || !file_len || !ordinary_name(filename) ||
        !(sector_size == 512 || sector_size == 1024 || sector_size == 2048 || sector_size == 4096) ||
        !image_len || image_len > 256U * 1024 * 1024 || image_len % sector_size ||
        file_len > 4U * 1024 * 1024) {
        if (error && error_len) snprintf(error, error_len, "Invalid arguments, bounds, or reentrant call");
        return 1;
    }
    if (pthread_mutex_lock(&fatfs_lock) != 0) {
        if (error && error_len) snprintf(error, error_len, "Could not lock FatFs volume");
        return 1;
    }
    in_call = 1;
    MemoryDisk state = { .bytes = image, .sectors = (uint32_t)(image_len / sector_size),
        .sector_size = sector_size, .budget = 262144, .trace = trace, .context = context };
    disk = &state;
    FATFS fs = {0};
    FIL file = {0};
    UINT count = 0;
    char disk_label[12] = {0}; /* FAT, not exFAT; SBCS API. */
    const char *phase = "mount";
    FRESULT fr = f_mount(&fs, "", 1);
    if (fr != FR_OK) goto done;
    phase = "read original label";
    if ((fr = f_getlabel("", disk_label, NULL)) != FR_OK) goto done;
    if (label && label_len) snprintf(label, label_len, "%s", disk_label);
    phase = "create new file";
    if ((fr = f_open(&file, filename, FA_CREATE_NEW | FA_WRITE)) != FR_OK) goto done;
    phase = "write";
    if ((fr = f_write(&file, file_bytes, (UINT)file_len, &count)) != FR_OK) goto done;
    if (count != file_len) { phase = "short write (space exhausted)"; fr = FR_DENIED; goto done; }
    phase = "close writer";
    if ((fr = f_close(&file)) != FR_OK) goto done;
    if (state.fault) goto done; /* Do not overlook failure writing a mirrored FAT. */

    phase = "unmount before readback";
    if ((fr = f_mount(NULL, "", 0)) != FR_OK) goto done;
    /* Re-open by the requested name with a fresh FatFs cache. */
    state.readonly = 1;
    memset(&fs, 0, sizeof fs);
    memset(&file, 0, sizeof file);
    phase = "remount for readback";
    if ((fr = f_mount(&fs, "", 1)) != FR_OK) goto done;
    phase = "reopen for readback";
    if ((fr = f_open(&file, filename, FA_READ)) != FR_OK) goto done;
    phase = "compare remounted file length";
    if (f_size(&file) != file_len) { fr = FR_INT_ERR; goto done; }
    BYTE scratch[4096];
    phase = "verify remounted file bytes";
    for (size_t at = 0; at < file_len;) {
        UINT want = (UINT)(file_len - at < sizeof scratch ? file_len - at : sizeof scratch);
        if ((fr = f_read(&file, scratch, want, &count)) != FR_OK) goto done;
        if (count != want || memcmp(file_bytes + at, scratch, count)) {
            fr = FR_INT_ERR;
            goto done;
        }
        at += count;
    }
    phase = "close reader";
    fr = f_close(&file);
done:
    /* Unregister even on errors; never close/sync a failed writer to continue
     * a partial copy. FIL/FATFS have no allocated external resources here. */
    (void)f_mount(NULL, "", 0);
    const int failed = fr != FR_OK || state.fault;
    if (failed && error && error_len) {
        if (state.fault) snprintf(error, error_len, "%s: %s at LBA %u count %u",
                                  phase, state.fault, state.fault_lba, state.fault_count);
        else snprintf(error, error_len, "%s: FatFs result %d", phase, (int)fr);
    }
    disk = NULL;
    in_call = 0;
    pthread_mutex_unlock(&fatfs_lock);
    return failed;
}
