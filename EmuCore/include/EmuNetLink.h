// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

#ifndef EMU_NET_LINK_H
#define EMU_NET_LINK_H

#include "EmuCore.h"

#ifdef __cplusplus
extern "C" {
#endif

/// A link cable to a GBA game running somewhere else (another phone). Each
/// side runs its own game and sends a small packet per frame: the transfers it
/// started that frame, and its answers to the other side's transfers.
///
/// The two games are held `delay` frames apart, like a cable `delay` frames
/// long: frame f runs once the other side's packet for frame f - delay is
/// here. In it are the other side's transfers, replayed here at the same point
/// of the frame, and its answers to this side's transfers of frame
/// f - 2 * delay, given to this side's transfers of frame f in the same order.
/// Both sides see every word the other sent, in order and once, and each
/// frame's transfers stay together, which is how games send their packets.
typedef struct EmuNetLink EmuNetLink;

enum { EMU_NET_LINK_MAX_PACKET = 1400 };

/// `player` 0 is the parent (the phone that hosted), 1 the other. NULL if the
/// core isn't a GBA game on mGBA. The core must outlive the link.
EmuNetLink *emu_netlink_create(EmuCore *core, int player, int delay);
/// True when the next frame can run: the other side's packet for it is here.
bool emu_netlink_ready(const EmuNetLink *link);
/// Runs the next frame (call only when ready) and writes this side's packet
/// for it to `packet`; returns its length.
size_t emu_netlink_run_frame(EmuNetLink *link, uint8_t *packet, size_t capacity);
/// Takes a packet from the other side; false if it isn't one, or is for a
/// frame too far ahead to keep.
bool emu_netlink_receive(EmuNetLink *link, const uint8_t *packet, size_t length);
/// The next frame this side will run.
uint32_t emu_netlink_frame(const EmuNetLink *link);
/// Transfers started here, and the other side's replayed here, so far.
void emu_netlink_counts(const EmuNetLink *link, uint32_t *started, uint32_t *replayed);
/// Unplugs the cable; the game keeps its state.
void emu_netlink_destroy(EmuNetLink *link);

#ifdef __cplusplus
}
#endif

#endif
