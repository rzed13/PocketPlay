// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import AVFoundation
import Combine
import CoreHaptics
import CoreMotion
import EmuCore
import GameController
import UIKit

// MARK: - Settings

/// Settings › Hardware: the phone standing in for the extra hardware some cartridges had.
enum HardwareSettings {
    /// Tilt and turning sensors in GBA and Game Boy cartridges, read from the phone's motion.
    static let motionKey = "hardware.motion"
    /// Rumble cartridges and the DS Rumble Pak, through the phone's (or controller's) vibration.
    static let rumbleKey = "hardware.rumble"
    /// The DS microphone, from the phone's microphone. Off until turned on.
    static let dsMicKey = "hardware.dsMicrophone"
    /// Lighter 3DS drawing and slower fast forward while Low Power Mode is on.
    static let batterySaverKey = "hardware.batterySaver"
    /// Whether the floating Blow button shows over DS games.
    static let blowButtonKey = "hardware.blowButton"

    static func isOn(_ key: String, _ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? (key == motionKey || key == rumbleKey || key == batterySaverKey)
    }
}

/// The cartridge hardware a game uses (EmuSensor bits).
struct GameSensors: OptionSet, Equatable {
    let rawValue: UInt32
    static let tilt = GameSensors(rawValue: 1 << 0)   // EmuSensorTilt
    static let gyro = GameSensors(rawValue: 1 << 1)   // EmuSensorGyro
    static let rumble = GameSensors(rawValue: 1 << 2) // EmuSensorRumble
    static let mic = GameSensors(rawValue: 1 << 3)    // EmuSensorMic

    var usesMotion: Bool { !intersection([.tilt, .gyro]).isEmpty }
}

// MARK: - Motion

/// Turns the phone's gravity into tilt across the game screen, whichever way up the app is.
enum MotionMapper {
    /// Gravity in the phone's own axes (x to its right edge, y to its top, in g) as
    /// gravity across the screen as the game is shown: x to the screen's right, y up it.
    static func screenAxes(x: Double, y: Double, orientation: UIInterfaceOrientation) -> (x: Double, y: Double) {
        switch orientation {
        case .landscapeRight: return (-y, x)   // the phone's top is on the left
        case .landscapeLeft: return (y, -x)    // the phone's top is on the right
        case .portraitUpsideDown: return (-x, -y)
        default: return (x, y)
        }
    }

    /// The tilt the game reads: away from the level the player set, at most 1 g either way.
    static func tilt(x: Double, y: Double, orientation: UIInterfaceOrientation,
                     level: (x: Double, y: Double)) -> (x: Double, y: Double) {
        let screen = screenAxes(x: x, y: y, orientation: orientation)
        return (clamp(screen.x - level.x), clamp(screen.y - level.y))
    }

    private static func clamp(_ value: Double) -> Double { min(max(value, -1), 1) }
}

// MARK: - Rumble

/// Where a game's rumble goes.
enum RumbleTarget: Equatable {
    case none, phone, controller
}

enum RumbleRouter {
    /// A controller that can vibrate takes the rumble (the phone may be on a stand);
    /// otherwise the phone does, if it can. Nothing when Rumble is off.
    static func target(enabled: Bool, controllerHasHaptics: Bool, phoneHasHaptics: Bool) -> RumbleTarget {
        guard enabled else { return .none }
        if controllerHasHaptics { return .controller }
        return phoneHasHaptics ? .phone : .none
    }
}

/// Smooths the motor's on and off into steady buzzes: games pulse it every frame or
/// two, so it only stops after a few quiet frames.
struct RumbleGate {
    static let quietFrames = 3
    private(set) var isOn = false
    private var quiet = 0

    /// The level the game gave this frame; returns the new state when it changes.
    mutating func frame(level: Float) -> Bool? {
        if level > 0.05 {
            quiet = 0
            guard !isOn else { return nil }
            isOn = true
            return true
        }
        guard isOn else { return nil }
        quiet += 1
        guard quiet >= Self.quietFrames else { return nil }
        isOn = false
        quiet = 0
        return false
    }
}

/// Plays rumble on the phone's vibration motor or a controller's.
final class RumbleMotor {
    private let queue = DispatchQueue(label: "Rumble")
    private var engine: CHHapticEngine?
    private var engineTarget: RumbleTarget = .none
    private var player: CHHapticAdvancedPatternPlayer?

    static var phoneHasHaptics: Bool { CHHapticEngine.capabilitiesForHardware().supportsHaptics }
    static var controllerHaptics: GCDeviceHaptics? { GCController.current?.haptics }

    func set(_ on: Bool) {
        queue.async { [self] in
            if on { start() } else { stopPlaying() }
        }
    }

    func shutDown() {
        queue.async { [self] in
            stopPlaying()
            engine?.stop()
            engine = nil
        }
    }

    private func start() {
        let target = RumbleRouter.target(enabled: HardwareSettings.isOn(HardwareSettings.rumbleKey),
                                         controllerHasHaptics: Self.controllerHaptics != nil,
                                         phoneHasHaptics: Self.phoneHasHaptics)
        guard target != .none, !AudioOutput.isSilenced else { return }
        if engine == nil || engineTarget != target {
            engine?.stop()
            engine = target == .controller
                ? Self.controllerHaptics?.createEngine(withLocality: .default)
                : try? CHHapticEngine()
            engineTarget = target
            engine?.isAutoShutdownEnabled = true
            engine?.resetHandler = { [weak self] in self?.queue.async { self?.player = nil } }
        }
        guard let engine else { return }
        do {
            try engine.start()
            if player == nil {
                let buzz = CHHapticEvent(eventType: .hapticContinuous, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.8),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.3),
                ], relativeTime: 0, duration: 30)
                player = try engine.makeAdvancedPlayer(with: CHHapticPattern(events: [buzz], parameters: []))
                player?.loopEnabled = true
            }
            try player?.start(atTime: CHHapticTimeImmediate)
        } catch {
            player = nil
        }
    }

    private func stopPlaying() {
        try? player?.stop(atTime: CHHapticTimeImmediate)
    }
}

// MARK: - Battery saver

/// What Low Power Mode changes while Battery Saver is on.
enum BatterySaver {
    static func isActive(lowPower: Bool, enabled: Bool) -> Bool { lowPower && enabled }

    /// 3DS drawing resolution: the console's own (1x) while saving battery.
    static func resolution(requested: Int, active: Bool) -> Int { active ? 1 : requested }

    /// The fastest fast forward: 2x while saving battery.
    static func maxSpeed(active: Bool) -> Int { active ? 2 : EmulatorSession.speeds.last! }

    static var isActiveNow: Bool {
        isActive(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                 enabled: HardwareSettings.isOn(HardwareSettings.batterySaverKey))
    }
}

/// Publishes whether Battery Saver is working now, for Settings and running games.
final class BatterySaverMonitor: ObservableObject {
    static let shared = BatterySaverMonitor()
    @Published private(set) var isActive = BatterySaver.isActiveNow
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        })
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        })
    }

    func refresh() {
        let active = BatterySaver.isActiveNow
        if active != isActive { isActive = active }
    }
}

// MARK: - The running game's hardware

/// The extra hardware of the game being played: the phone's motion for tilt and gyro
/// cartridges, its vibration for rumble, and its microphone for the DS. Each part runs
/// only while the game uses it, the matching setting is on and the game isn't paused.
final class GameHardware {
    let sensors: GameSensors
    private weak var session: EmulatorSession?
    private let lock = NSLock()

    private let motion = CMMotionManager()
    private var motionRunning = false
    private var gravity: (x: Double, y: Double) = (0, 0)
    private var sampled = false
    private var turnRate: Double = 0
    private var level: (x: Double, y: Double)?
    private var orientation: UIInterfaceOrientation = .portrait
    private var orientationObserver: NSObjectProtocol?

    private let rumble = RumbleMotor()
    private var gate = RumbleGate()

    let microphone: MicInput?
    private var blowing = false
    private var active = false
    private var batteryObserver: AnyCancellable?

    init(session: EmulatorSession, platform: GamePlatform) {
        self.session = session
        sensors = GameSensors(rawValue: emu_sensors(session.core))
        microphone = sensors.contains(.mic) ? MicInput() : nil
        orientationObserver = NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification,
                                                                    object: nil, queue: .main) { [weak self] _ in
            self?.readOrientation()
        }
        readOrientation()
        RunningHardware.current = self
        // Low Power Mode turned on mid-game: no faster than the battery-saving speed.
        batteryObserver = BatterySaverMonitor.shared.$isActive.sink { [weak session] active in
            guard let session else { return }
            let fastest = BatterySaver.maxSpeed(active: active)
            if session.speed > fastest { session.speed = fastest }
        }
    }

    deinit {
        if let orientationObserver { NotificationCenter.default.removeObserver(orientationObserver) }
    }

    /// Playing (true) or paused / closed (false).
    func setActive(_ on: Bool) {
        DispatchQueue.main.async { [self] in
            active = on
            updateMotion()
            microphone?.setWanted(on && HardwareSettings.isOn(HardwareSettings.dsMicKey))
            if !on { gate = RumbleGate(); rumble.set(false) }
        }
    }

    func stop() {
        setActive(false)
        rumble.shutDown()
        DispatchQueue.main.async { [self] in microphone?.setWanted(false) }
    }

    /// Settings changed while playing (from the pause menu, or Settings over the game).
    func settingsChanged() { setActive(active) }

    /// Pause menu › Set Level: the way the phone is held now counts as level.
    func setLevel() {
        lock.holding { level = MotionMapper.screenAxes(x: gravity.x, y: gravity.y, orientation: orientation) }
    }

    /// The floating Blow button, held.
    func setBlowing(_ on: Bool) { lock.holding { blowing = on } }

    /// Called on the emulation thread before each frame the player sees.
    func frame(_ core: OpaquePointer) {
        let (tilt, turn, blow) = lock.holding { () -> ((x: Double, y: Double), Double, Bool) in
            if sampled, level == nil { level = MotionMapper.screenAxes(x: gravity.x, y: gravity.y, orientation: orientation) }
            let tilt = MotionMapper.tilt(x: gravity.x, y: gravity.y, orientation: orientation, level: level ?? (0, 0))
            return (motionRunning ? tilt : (0, 0), motionRunning ? turnRate : 0, blowing)
        }
        if sensors.usesMotion { emu_set_motion(core, Float(tilt.x), Float(tilt.y), Float(turn)) }
        if sensors.contains(.mic) {
            emu_set_mic_blow(core, blow)
            microphone?.drain { samples in
                samples.withUnsafeBufferPointer { emu_feed_mic(core, $0.baseAddress, $0.count) }
            }
        }
        if sensors.contains(.rumble), let change = gate.frame(level: emu_take_rumble(core)) {
            rumble.set(change)
        }
    }

    private func readOrientation() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let value = scene?.interfaceOrientation ?? .portrait
        lock.holding { orientation = value }
    }

    private func updateMotion() {
        let wanted = active && sensors.usesMotion && HardwareSettings.isOn(HardwareSettings.motionKey)
            && motion.isDeviceMotionAvailable
        guard wanted != lock.holding({ motionRunning }) else { return }
        if wanted {
            motion.deviceMotionUpdateInterval = 1.0 / 60
            motion.startDeviceMotionUpdates(to: OperationQueue()) { [weak self] data, _ in
                guard let self, let data else { return }
                self.lock.holding {
                    self.gravity = (data.gravity.x, data.gravity.y)
                    self.sampled = true
                    self.turnRate = data.rotationRate.z
                }
            }
        } else {
            motion.stopDeviceMotionUpdates()
        }
        lock.holding {
            motionRunning = wanted
            if !wanted { gravity = (0, 0); turnRate = 0; sampled = false }
        }
    }
}

private extension NSLock {
    func holding<T>(_ body: () -> T) -> T {
        lock(); defer { unlock() }
        return body()
    }
}
