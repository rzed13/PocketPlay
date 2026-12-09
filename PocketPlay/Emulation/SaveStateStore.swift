// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// One save state: slot-N.ss with a slot-N.png thumbnail and a slot-N.json note
/// (the core that made it, its name, whether it's locked). Slot 0 is the
/// resume point written when you leave a game. Other states have unlimited,
/// time-based ids (states made before 0.5.0 keep 1-8, and are named "Slot N").
/// Automatic states are auto-N.ss and friends: kept on this device only.
struct SaveStateSlot: Identifiable, Equatable {
    let index: Int
    let date: Date?
    let thumbnail: UIImage?
    var name: String = ""
    var locked = false
    var isAutomatic = false
    var id: String { (isAutomatic ? "auto-" : "slot-") + "\(index)" }
    var isEmpty: Bool { date == nil }

    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.date == b.date && a.name == b.name && a.locked == b.locked
    }
}

final class SaveStateStore {
    static let autoSlot = 0
    /// How many automatic states each game keeps.
    static let automaticKept = 5

    let folder: URL

    init(folder: URL) {
        self.folder = folder
    }

    func stateURL(_ slot: Int) -> URL { folder.appendingPathComponent("slot-\(slot).ss") }
    func thumbnailURL(_ slot: Int) -> URL { folder.appendingPathComponent("slot-\(slot).png") }
    /// A small note of which core (name and version) made the state, since
    /// states don't carry over between cores or always between versions; and
    /// the state's name and lock.
    func infoURL(_ slot: Int) -> URL { folder.appendingPathComponent("slot-\(slot).json") }

    func autoURL(_ id: Int, ext: String) -> URL { folder.appendingPathComponent("auto-\(id).\(ext)") }

    /// The ids of the states (slot-N.ss) in a folder, resume point included.
    static func slotIDs(in folder: URL, prefix: String = "slot-") -> [Int] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { name -> Int? in
            guard name.hasPrefix(prefix), name.hasSuffix(".ss") else { return nil }
            return Int(name.dropFirst(prefix.count).dropLast(3))
        }.sorted()
    }

    /// An id for a new state: from the time, so two devices never pick the same one.
    func newSlotID(now: Date = Date()) -> Int {
        var id = Int(now.timeIntervalSince1970 * 1000)
        let taken = Set(Self.slotIDs(in: folder))
        while taken.contains(id) || id <= 8 { id += 1 }
        return id
    }

    // MARK: Names and locks

    private func info(_ url: URL) -> [String: Any] {
        (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    private func writeInfo(_ info: [String: Any], to url: URL) {
        guard let data = try? JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]) else { return }
        try? data.write(to: url, options: .atomic)
    }

    func name(of slot: Int) -> String {
        if slot == Self.autoSlot { return "Resume Point" }
        return info(infoURL(slot))["name"] as? String ?? "Slot \(slot)"
    }

    func rename(_ slot: Int, to name: String) {
        var note = info(infoURL(slot))
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        note["name"] = trimmed.isEmpty ? nil : trimmed
        writeInfo(note, to: infoURL(slot))
    }

    func isLocked(_ slot: Int) -> Bool { info(infoURL(slot))["locked"] as? Bool ?? false }

    func setLocked(_ slot: Int, _ locked: Bool) {
        var note = info(infoURL(slot))
        note["locked"] = locked ? true : nil
        writeInfo(note, to: infoURL(slot))
    }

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

    /// The resume point (if any), then every other state, newest first.
    func slots() -> [SaveStateSlot] {
        let states = Self.slotIDs(in: folder).filter { $0 != Self.autoSlot }.map(slot)
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        let resume = slot(Self.autoSlot)
        return (resume.isEmpty ? [] : [resume]) + states
    }

    func slot(_ index: Int) -> SaveStateSlot {
        let attributes = try? FileManager.default.attributesOfItem(atPath: stateURL(index).path)
        let date = attributes?[.modificationDate] as? Date
        let image = date == nil ? nil : UIImage(contentsOfFile: thumbnailURL(index).path)
        return SaveStateSlot(index: index, date: date, thumbnail: image, name: name(of: index), locked: isLocked(index))
    }

    /// Automatic states, newest first.
    func automaticSlots() -> [SaveStateSlot] {
        Self.slotIDs(in: folder, prefix: "auto-").map { id in
            let date = (try? FileManager.default.attributesOfItem(atPath: autoURL(id, ext: "ss").path))?[.modificationDate] as? Date
            return SaveStateSlot(index: id, date: date, thumbnail: UIImage(contentsOfFile: autoURL(id, ext: "png").path),
                                 name: "Automatic", isAutomatic: true)
        }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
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

    func deleteAutomatic(_ id: Int) {
        for ext in ["ss", "png", "json"] { try? FileManager.default.removeItem(at: autoURL(id, ext: ext)) }
    }

    /// Keeps an automatic state as a regular one (which syncs), named after its time.
    @discardableResult
    func keepAutomatic(_ id: Int, now: Date = Date()) -> Int? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: autoURL(id, ext: "ss").path) else { return nil }
        let date = (try? fm.attributesOfItem(atPath: autoURL(id, ext: "ss").path))?[.modificationDate] as? Date ?? now
        let slot = newSlotID(now: now)
        try? fm.copyItem(at: autoURL(id, ext: "ss"), to: stateURL(slot))
        try? fm.copyItem(at: autoURL(id, ext: "png"), to: thumbnailURL(slot))
        var note = info(autoURL(id, ext: "json"))
        note["name"] = "Automatic, " + DateFormatter.localizedString(from: date, dateStyle: .short, timeStyle: .short)
        writeInfo(note, to: infoURL(slot))
        try? fm.setAttributes([.modificationDate: date], ofItemAtPath: stateURL(slot).path)
        deleteAutomatic(id)
        return slot
    }

    /// The automatic states past the newest `automaticKept`, which go.
    func pruneAutomatic() {
        for old in automaticSlots().dropFirst(Self.automaticKept) { deleteAutomatic(old.index) }
    }

    // MARK: Quick save

    private var quickRecordURL: URL { folder.appendingPathComponent("quick-save.txt") }

    /// Quick Save makes a new state each time.
    func nextQuickSaveSlot() -> Int { newSlotID() }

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
    func save(slot: Int, session: EmulatorSession, name: String? = nil, completion: @escaping (Bool) -> Void) {
        // A closed game has no core to ask: answer straight away so callers never wait.
        guard !session.isClosed else { return DispatchQueue.main.async { completion(false) } }
        let stateURL = self.stateURL(slot), thumbURL = self.thumbnailURL(slot), infoURL = self.infoURL(slot)
        // The core's note, keeping the state's name and lock (or naming a new one).
        var note = info(infoURL)
        let stamp = session.emulationCore.stamp
        note["core"] = stamp.description
        note["coreName"] = stamp.name
        note["coreVersion"] = stamp.version
        if let name { note["name"] = name }
        let sidecar = try? JSONSerialization.data(withJSONObject: note, options: [.sortedKeys])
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

    /// Writes an automatic state, keeping the newest `automaticKept`.
    func saveAutomatic(session: EmulatorSession, now: Date = Date(), completion: @escaping (Bool) -> Void = { _ in }) {
        guard !session.isClosed else { return DispatchQueue.main.async { completion(false) } }
        let id = Int(now.timeIntervalSince1970 * 1000)
        let stateURL = autoURL(id, ext: "ss"), thumbURL = autoURL(id, ext: "png"), infoURL = autoURL(id, ext: "json")
        let sidecar = session.emulationCore.stamp.sidecar
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        session.perform { [weak self, weak session] core in
            let ok = emu_save_state(core, stateURL.path)
            if ok, let image = session?.makeImage() { Self.writePNG(image, to: thumbURL) }
            if ok, let sidecar { try? sidecar.write(to: infoURL, options: .atomic) }
            DispatchQueue.main.async {
                self?.pruneAutomatic()
                completion(ok)
            }
        }
    }

    func loadAutomatic(_ id: Int, session: EmulatorSession, completion: @escaping (Bool) -> Void) {
        load(url: autoURL(id, ext: "ss"), session: session, completion: completion)
    }

    func load(slot: Int, session: EmulatorSession, completion: @escaping (Bool) -> Void) {
        load(url: stateURL(slot), session: session, completion: completion)
    }

    private func load(url stateURL: URL, session: EmulatorSession, completion: @escaping (Bool) -> Void) {
        // A closed game has no core to ask: answer straight away so callers never wait.
        guard !session.isClosed else { return DispatchQueue.main.async { completion(false) } }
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
