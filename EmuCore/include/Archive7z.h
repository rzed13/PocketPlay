// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

#ifndef ARCHIVE7Z_H
#define ARCHIVE7Z_H

#include <stdbool.h>
#include <stddef.h>

/// Reading .7z archives, for importing the games in them. Built on the
/// LZMA SDK (public domain), from mGBA's copy.
typedef struct Archive7z Archive7z;

/// Nil if the file isn't a 7z archive this can read.
Archive7z *ar7z_open(const char *path);
void ar7z_close(Archive7z *archive);
size_t ar7z_count(Archive7z *archive);
bool ar7z_is_directory(Archive7z *archive, size_t index);
/// The entry's path inside the archive (UTF-8), or false if it doesn't fit.
bool ar7z_name(Archive7z *archive, size_t index, char *buffer, size_t length);
unsigned long long ar7z_size(Archive7z *archive, size_t index);
/// Writes one entry to `path`. Its block is decompressed in memory.
bool ar7z_extract(Archive7z *archive, size_t index, const char *path);

#endif
