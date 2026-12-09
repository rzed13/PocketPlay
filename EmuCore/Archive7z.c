// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

#include "Archive7z.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "7z.h"
#include "7zAlloc.h"
#include "7zCrc.h"
#include "7zFile.h"

struct Archive7z {
    CFileInStream file;
    CLookToRead2 look;
    CSzArEx db;
    ISzAlloc alloc;
    ISzAlloc allocTemp;
    // The last block decompressed, kept for the next entry in it.
    UInt32 blockIndex;
    Byte *block;
    size_t blockSize;
};

enum { kInputBufferSize = 1 << 18 };

Archive7z *ar7z_open(const char *path) {
    static bool tableReady = false;
    if (!tableReady) {
        CrcGenerateTable();
        tableReady = true;
    }
    Archive7z *archive = calloc(1, sizeof(Archive7z));
    if (!archive) return NULL;
    archive->alloc.Alloc = SzAlloc;
    archive->alloc.Free = SzFree;
    archive->allocTemp.Alloc = SzAllocTemp;
    archive->allocTemp.Free = SzFreeTemp;
    archive->blockIndex = 0xFFFFFFFF;
    if (InFile_Open(&archive->file.file, path) != 0) {
        free(archive);
        return NULL;
    }
    FileInStream_CreateVTable(&archive->file);
    LookToRead2_CreateVTable(&archive->look, False);
    archive->look.buf = ISzAlloc_Alloc(&archive->alloc, kInputBufferSize);
    if (!archive->look.buf) {
        File_Close(&archive->file.file);
        free(archive);
        return NULL;
    }
    archive->look.bufSize = kInputBufferSize;
    archive->look.realStream = &archive->file.vt;
    LookToRead2_Init(&archive->look);
    SzArEx_Init(&archive->db);
    if (SzArEx_Open(&archive->db, &archive->look.vt, &archive->alloc, &archive->allocTemp) != SZ_OK) {
        SzArEx_Free(&archive->db, &archive->alloc);
        ISzAlloc_Free(&archive->alloc, archive->look.buf);
        File_Close(&archive->file.file);
        free(archive);
        return NULL;
    }
    return archive;
}

void ar7z_close(Archive7z *archive) {
    if (!archive) return;
    ISzAlloc_Free(&archive->alloc, archive->block);
    SzArEx_Free(&archive->db, &archive->alloc);
    ISzAlloc_Free(&archive->alloc, archive->look.buf);
    File_Close(&archive->file.file);
    free(archive);
}

size_t ar7z_count(Archive7z *archive) { return archive->db.NumFiles; }

bool ar7z_is_directory(Archive7z *archive, size_t index) {
    return index < archive->db.NumFiles && SzArEx_IsDir(&archive->db, index);
}

unsigned long long ar7z_size(Archive7z *archive, size_t index) {
    return index < archive->db.NumFiles ? SzArEx_GetFileSize(&archive->db, index) : 0;
}

bool ar7z_name(Archive7z *archive, size_t index, char *buffer, size_t length) {
    if (index >= archive->db.NumFiles || length == 0) return false;
    size_t units = SzArEx_GetFileNameUtf16(&archive->db, index, NULL);
    UInt16 *name = malloc(units * sizeof(UInt16));
    if (!name) return false;
    SzArEx_GetFileNameUtf16(&archive->db, index, name);
    size_t out = 0;
    bool fits = true;
    for (size_t i = 0; i < units && name[i]; i++) {
        unsigned code = name[i];
        if (code >= 0xD800 && code < 0xDC00 && i + 1 < units && name[i + 1] >= 0xDC00 && name[i + 1] < 0xE000) {
            code = 0x10000 + ((code - 0xD800) << 10) + (name[i + 1] - 0xDC00);
            i++;
        }
        unsigned char bytes[4];
        size_t n;
        if (code < 0x80) { bytes[0] = code; n = 1; }
        else if (code < 0x800) { bytes[0] = 0xC0 | (code >> 6); bytes[1] = 0x80 | (code & 0x3F); n = 2; }
        else if (code < 0x10000) {
            bytes[0] = 0xE0 | (code >> 12); bytes[1] = 0x80 | ((code >> 6) & 0x3F); bytes[2] = 0x80 | (code & 0x3F); n = 3;
        } else {
            bytes[0] = 0xF0 | (code >> 18); bytes[1] = 0x80 | ((code >> 12) & 0x3F);
            bytes[2] = 0x80 | ((code >> 6) & 0x3F); bytes[3] = 0x80 | (code & 0x3F); n = 4;
        }
        if (out + n >= length) { fits = false; break; }
        memcpy(buffer + out, bytes, n);
        out += n;
    }
    buffer[out] = 0;
    free(name);
    return fits;
}

bool ar7z_extract(Archive7z *archive, size_t index, const char *path) {
    if (index >= archive->db.NumFiles || SzArEx_IsDir(&archive->db, index)) return false;
    size_t offset = 0, processed = 0;
    if (SzArEx_Extract(&archive->db, &archive->look.vt, (UInt32)index, &archive->blockIndex, &archive->block,
                       &archive->blockSize, &offset, &processed, &archive->alloc, &archive->allocTemp) != SZ_OK) {
        return false;
    }
    FILE *out = fopen(path, "wb");
    if (!out) return false;
    bool ok = fwrite(archive->block + offset, 1, processed, out) == processed;
    ok = fclose(out) == 0 && ok;
    return ok;
}
