// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import EmuCore
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Save-state slots for one game: slot-N.ss plus a slot-N.png thumbnail.
/// Slot 0 is the automatic "resume" slot written when you leave a game.
struct SaveStateSlot: Identifiable {
    let index: Int
    let date: Date?
    let thumbnail: UIImage?
    var id: Int { index }
    var isEmpty: Bool { date == nil }
}

final class SaveStateStore {
    static let autoSlot = 0
    static let manualSlots = 1...8

    let folder: URL

    init(folder: URL) {
        self.folder = folder
    }

    func stateURL(_ slot: Int) -> URL { folder.appendingPathComponent("slot-\(slot).ss") }
    func thumbnailURL(_ slot: Int) -> URL { folder.appendingPathComponent("slot-\(slot).png") }
    /// A small note of which emulator core made the state, since states don't carry over between core versions.
    func infoURL(_ slot: Int) -> URL { folder.appendingPathComponent("slot-\(slot).json") }

    /// The core that writes states in this build.
    static var coreIdentifier: String { "mGBA \(CreditsView.coreVersion)" }

    /// The core a slot was saved with, when it isn't this build's (so loading it may fail or misbehave).
    /// Nil when it matches or wasn't recorded (states from before the note existed were all this core).
    func differentCore(in slot: Int) -> String? {
        guard let data = try? Data(contentsOf: infoURL(slot)),
              let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let core = info["core"] as? String, core != Self.coreIdentifier else { return nil }
        return core
    }

    func slots() -> [SaveStateSlot] {
        ([Self.autoSlot] + Array(Self.manualSlots)).map(slot)
    }

    func slot(_ index: Int) -> SaveStateSlot {
        let attributes = try? FileManager.default.attributesOfItem(atPath: stateURL(index).path)
        let date = attributes?[.modificationDate] as? Date
        let image = date == nil ? nil : UIImage(contentsOfFile: thumbnailURL(index).path)
        return SaveStateSlot(index: index, date: date, thumbnail: image)
    }

    func hasState(_ slot: Int) -> Bool {
        FileManager.default.fileExists(atPath: stateURL(slot).path)
    }

    func delete(_ slot: Int) {
        try? FileManager.default.removeItem(at: stateURL(slot))
        try? FileManager.default.removeItem(at: thumbnailURL(slot))
        try? FileManager.default.removeItem(at: infoURL(slot))
    }

    // MARK: Quick save

    private var quickRecordURL: URL { folder.appendingPathComponent("quick-save.txt") }

    /// Where Quick Save writes next: the first empty manual slot, or the
    /// oldest one when all are taken.
    func nextQuickSaveSlot() -> Int {
        let manual = Self.manualSlots.map(slot)
        if let empty = manual.first(where: \.isEmpty) { return empty.index }
        return manual.min { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }?.index ?? Self.manualSlots.lowerBound
    }

    /// The slot the most recent Quick Save went to, if it still exists.
    var latestQuickSaveSlot: Int? {
        guard let text = try? String(contentsOf: quickRecordURL),
              let index = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              hasState(index) else { return nil }
        return index
    }

    func recordQuickSave(_ slot: Int) {
        try? "\(slot)".write(to: quickRecordURL, atomically: true, encoding: .utf8)
    }

    /// Saves on the emulation thread and calls back on the main thread.
    func save(slot: Int, session: EmulatorSession, completion: @escaping (Bool) -> Void) {
        let stateURL = self.stateURL(slot), thumbURL = self.thumbnailURL(slot), infoURL = self.infoURL(slot)
        session.perform { [weak session] core in
            let ok = emu_save_state(core, stateURL.path)
            if ok, let image = session?.makeImage() {
                Self.writePNG(image, to: thumbURL)
            }
            if ok, let info = try? JSONSerialization.data(withJSONObject: ["core": Self.coreIdentifier]) {
                try? info.write(to: infoURL, options: .atomic)
            }
            DispatchQueue.main.async { completion(ok) }
        }
    }

    func load(slot: Int, session: EmulatorSession, completion: @escaping (Bool) -> Void) {
        let stateURL = self.stateURL(slot)
        session.perform { core in
            let ok = emu_load_state(core, stateURL.path)
            DispatchQueue.main.async { completion(ok) }
        }
    }

    private static func writePNG(_ image: CGImage, to url: URL) {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
}
