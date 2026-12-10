// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import AVFoundation

/// Whether PocketPlay may use the microphone.
enum MicPermission: Equatable {
    case undetermined, granted, denied
}

/// Where the permission comes from: iOS, or a stand-in in tests.
protocol MicPermissionSource {
    var status: MicPermission { get }
    func request(_ done: @escaping (Bool) -> Void)
}

struct SystemMicPermission: MicPermissionSource {
    var status: MicPermission {
        if #available(iOS 17.0, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: return .granted
            case .denied: return .denied
            default: return .undetermined
            }
        }
        switch AVAudioSession.sharedInstance().recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        default: return .undetermined
        }
    }

    func request(_ done: @escaping (Bool) -> Void) {
        let finish = { (ok: Bool) in DispatchQueue.main.async { done(ok) } }
        if #available(iOS 17.0, *) {
            AVAudioApplication.requestRecordPermission(completionHandler: finish)
        } else {
            AVAudioSession.sharedInstance().requestRecordPermission(finish)
        }
    }
}

/// The steps of Settings › Hardware › Use Microphone for DS.
enum MicSetup {
    enum Step: Equatable {
        /// The setting is off.
        case off
        /// iOS hasn't been asked yet: ask, and turn on only if allowed.
        case ask
        /// Allowed: the setting is on.
        case on
        /// Refused before: it stays off, with a pointer to the Settings app.
        case blocked
    }

    /// What turning the setting on does.
    static func turningOn(permission: MicPermission) -> Step {
        switch permission {
        case .undetermined: return .ask
        case .granted: return .on
        case .denied: return .blocked
        }
    }

    /// The answer to the iOS question.
    static func answered(_ allowed: Bool) -> Step { allowed ? .on : .blocked }

    /// Whether the microphone listens: only for a DS game that's playing, with the setting on and iOS allowing it.
    static func listens(enabled: Bool, permission: MicPermission, isDS: Bool, playing: Bool) -> Bool {
        enabled && permission == .granted && isDS && playing
    }

    /// Turns the setting on through the steps above; `done` gets the step it ended on.
    static func enable(using source: MicPermissionSource, defaults: UserDefaults = .standard,
                       done: @escaping (Step) -> Void) {
        let finish = { (step: Step) in
            defaults.set(step == .on, forKey: HardwareSettings.dsMicKey)
            done(step)
        }
        switch turningOn(permission: source.status) {
        case .ask: source.request { finish(answered($0)) }
        case let step: finish(step)
        }
    }
}

/// The phone's microphone as the DS's: 48 kHz mono samples, kept until the
/// running game takes them. The audio session records only while this listens.
final class MicInput {
    private let permission: MicPermissionSource
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var samples: [Int16] = []
    private var converter: AVAudioConverter?
    private(set) var isListening = false
    private static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, channels: 1, interleaved: true)!
    /// At most a fifth of a second waits; older sound is dropped.
    private static let keep = 9_600

    init(permission: MicPermissionSource = SystemMicPermission()) {
        self.permission = permission
    }

    /// Main thread: listen (if allowed) or stop.
    func setWanted(_ wanted: Bool) {
        let listen = MicSetup.listens(enabled: wanted, permission: permission.status, isDS: true, playing: true)
            && !AudioOutput.isSilenced
        guard listen != isListening else { return }
        listen ? start() : stop()
    }

    /// Hands over the sound so far (on the emulation thread).
    func drain(_ body: ([Int16]) -> Void) {
        let taken: [Int16] = lock.holding {
            defer { samples.removeAll(keepingCapacity: true) }
            return samples
        }
        if !taken.isEmpty { body(taken) }
    }

    private func start() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default,
                                    options: AudioSettings.options.union([.defaultToSpeaker, .allowBluetoothA2DP]))
            try session.setActive(true)
            let input = engine.inputNode
            let inputFormat = input.outputFormat(forBus: 0)
            guard inputFormat.sampleRate > 0 else { throw CocoaError(.featureUnsupported) }
            converter = AVAudioConverter(from: inputFormat, to: Self.format)
            input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
                self?.take(buffer)
            }
            try engine.start()
            isListening = true
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            AudioSettings.apply()
        }
    }

    private func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isListening = false
        lock.holding { samples.removeAll() }
        // Back to playing only.
        AudioSettings.apply()
    }

    private func take(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = Self.format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: capacity) else { return }
        var given = false
        converter.convert(to: out, error: nil) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return buffer
        }
        guard let data = out.int16ChannelData?[0], out.frameLength > 0 else { return }
        let chunk = UnsafeBufferPointer(start: data, count: Int(out.frameLength))
        lock.holding {
            samples.append(contentsOf: chunk)
            if samples.count > Self.keep { samples.removeFirst(samples.count - Self.keep) }
        }
    }
}

private extension NSLock {
    func holding<T>(_ body: () -> T) -> T {
        lock(); defer { unlock() }
        return body()
    }
}
