// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

#ifndef EMU_LINK_H
#define EMU_LINK_H

#include "EmuCore.h"

#ifdef __cplusplus
extern "C" {
#endif

/// A link cable between two Game Boy Advance games running on mGBA in this
/// process. Both run on the caller's thread, a slice at a time, held in step
/// by mGBA's own lockstep (the same code its desktop app uses for multiplayer).
typedef struct EmuLink EmuLink;

/// Connects `first` (player 1, the parent) and `second` (player 2). NULL if
/// either isn't a GBA game on mGBA. Both cores must outlive the link.
EmuLink *emu_link_create(EmuCore *first, EmuCore *second);
/// Runs one frame of player 1 and as much of player 2 as keeps them in step.
void emu_link_run_frame(EmuLink *link);
/// Unplugs the cable; the games keep their state.
void emu_link_destroy(EmuLink *link);

/// Reads the console's memory as its CPU sees it (Game Boy family on mGBA, and
/// Game Boy Advance); false for other cores.
bool emu_read_memory(EmuCore *core, uint32_t address, uint8_t *out, size_t length);

#ifdef __cplusplus
}
#endif

#endif
