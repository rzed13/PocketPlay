// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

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
    /// A small note of which core (name and version) made the state, since
    /// states don't carry over between cores or always between versions.
    func infoURL(_ slot: Int) -> URL { folder.appendingPathComponent("slot-\(slot).json") }

    /// Whether a slot can be loaded by the core that's running.
    enum Compatibility: Equatable {
        case compatible
        /// Same core, another version: it may load, so the player can choose.
        case otherVersion(CoreStamp)
        /// Another core entirely: its states can't be read by this one.
        case otherCore(CoreStamp)
    }

    /// The core a slot was saved with, if recorded.
    func stamp(in slot: Int) -> CoreStamp? {
        (try? Data(contentsOf: infoURL(slot))).flatMap(CoreStamp.init(sidecar:))
    }

    /// States from before the note existed were all made by mGBA, the only core then.
    func compatibility(of slot: Int, with core: CoreStamp) -> Compatibility {
        let saved = stamp(in: slot) ?? EmulationCore.mgba.stamp
        if saved.name != core.name { return .otherCore(saved) }
        if saved.version != core.version { return .otherVersion(saved) }
        return .compatible
    }

    /// What to tell the player when a slot can't simply be loaded, or nil when it can.
    static func warning(for compatibility: Compatibility, running core: CoreStamp) -> String? {
        switch compatibility {
        case .compatible:
            return nil
        case .otherCore(let saved):
            return "This state was made with \(saved.name); switch cores to load it. Settings › Cores chooses the core. Your in-game save isn't affected."
        case .otherVersion(let saved):
            return "This state was saved with \(saved.description); this app uses \(core.description). It may not load correctly. Your in-game save isn't affected."
        }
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

    /// Told when the player deletes a state, so sync deletes it on other devices too.
    /// Each library checks whether the folder is one of its own.
    static var deleteObservers: [(_ folder: URL, _ slot: Int) -> Void] = []

    func delete(_ slot: Int) {
        try? FileManager.default.removeItem(at: stateURL(slot))
        try? FileManager.default.removeItem(at: thumbnailURL(slot))
        try? FileManager.default.removeItem(at: infoURL(slot))
        for observer in Self.deleteObservers { observer(folder, slot) }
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
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? "\(slot)".write(to: quickRecordURL, atomically: true, encoding: .utf8)
    }

    /// Saves on the emulation thread and calls back on the main thread.
    func save(slot: Int, session: EmulatorSession, completion: @escaping (Bool) -> Void) {
        // A closed game has no core to ask: answer straight away so callers never wait.
        guard !session.isClosed else { return DispatchQueue.main.async { completion(false) } }
        let stateURL = self.stateURL(slot), thumbURL = self.thumbnailURL(slot), infoURL = self.infoURL(slot)
        let sidecar = session.emulationCore.stamp.sidecar
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        session.perform { [weak session] core in
            let ok = emu_save_state(core, stateURL.path)
            if ok, let image = session?.makeImage() {
                Self.writePNG(image, to: thumbURL)
            }
            if ok, let sidecar {
                try? sidecar.write(to: infoURL, options: .atomic)
            }
            DispatchQueue.main.async { completion(ok) }
        }
    }

    func load(slot: Int, session: EmulatorSession, completion: @escaping (Bool) -> Void) {
        // A closed game has no core to ask: answer straight away so callers never wait.
        guard !session.isClosed else { return DispatchQueue.main.async { completion(false) } }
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
