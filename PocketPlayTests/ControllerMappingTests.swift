// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import GameController
import XCTest
@testable import PocketPlay

/// Controller remapping: defaults, reassigning, storage and the one-shot actions.
final class ControllerMappingTests: XCTestCase {
    private var store: UserDefaults!

    override func setUpWithError() throws {
        store = try XCTUnwrap(UserDefaults(suiteName: "ControllerMappingTests-\(UUID())"))
    }

    /// The defaults are the buttons the app used before remapping existed.
    func testDefaultsMatchTheOldLayout() {
        let pad = ControllerMapping.defaultGamepad
        XCTAssertEqual(pad.resolve(["buttonB"], previous: []).buttons, [.a])
        XCTAssertEqual(pad.resolve(["buttonA"], previous: []).buttons, [.b])
        XCTAssertEqual(pad.resolve(["buttonX"], previous: []).buttons, [.select])
        XCTAssertEqual(pad.resolve(["buttonOptions"], previous: []).buttons, [.select])
        XCTAssertEqual(pad.resolve(["buttonY"], previous: []).buttons, [.start])
        XCTAssertEqual(pad.resolve(["leftTrigger", "rightShoulder"], previous: []).buttons, [.l, .r])
        XCTAssertEqual(pad.resolve(["dpad.up", "leftStick.left"], previous: []).buttons, [.up, .left])

        let keys = ControllerMapping.defaultKeyboard
        let pressed: Set<String> = [ControllerMapping.key(.keyX), ControllerMapping.key(.returnOrEnter),
                                    ControllerMapping.key(.leftArrow)]
        XCTAssertEqual(keys.resolve(pressed, previous: []).buttons, [.a, .start, .left])
        XCTAssertEqual(ControllerMapping.defaults(for: .keyboard), keys)
        XCTAssertEqual(ControllerMapping.defaults(for: .gamepad("DualSense")), pad)
    }

    func testAssigningMovesAnInputOffOtherActions() {
        var mapping = ControllerMapping.defaultGamepad
        mapping.assign("buttonA", to: .a)    // buttonA was B
        XCTAssertEqual(mapping.inputs(for: .a), ["buttonA"])
        XCTAssertEqual(mapping.inputs(for: .b), [])
        XCTAssertEqual(mapping.resolve(["buttonA"], previous: []).buttons, [.a])
        XCTAssertEqual(mapping.resolve(["buttonB"], previous: []).buttons, [])

        mapping.assign("dpad.up", to: .start)
        XCTAssertEqual(mapping.inputs(for: .up), ["leftStick.up"])
        mapping.clear(.start)
        XCTAssertEqual(mapping.inputs(for: .start), [])
    }

    func testMenuAndFastForwardFireOncePerPress() {
        var mapping = ControllerMapping.defaultGamepad
        mapping.assign("rightThumbstickButton", to: .fastForward)

        var result = mapping.resolve(["rightThumbstickButton"], previous: [])
        XCTAssertEqual(result.justPressed, [.fastForward])
        XCTAssertEqual(result.buttons, [])
        // Still held: nothing new.
        result = mapping.resolve(["rightThumbstickButton", "buttonB"], previous: result.held)
        XCTAssertEqual(result.justPressed, [])
        XCTAssertEqual(result.buttons, [.a])
        // Released, then pressed again.
        result = mapping.resolve([], previous: result.held)
        result = mapping.resolve(["rightThumbstickButton", "buttonMenu"], previous: result.held)
        XCTAssertEqual(result.justPressed, [.fastForward, .menu])
    }

    func testMappingsAreSavedPerKindAndReset() {
        let dualSense = ControllerKind.gamepad("DualSense")
        let xbox = ControllerKind.gamepad("Xbox One")
        var mapping = ControllerMapping.load(dualSense, defaults: store)
        XCTAssertEqual(mapping, .defaultGamepad)
        mapping.assign("buttonX", to: .a)
        mapping.save(dualSense, defaults: store)

        XCTAssertEqual(ControllerMapping.load(dualSense, defaults: store), mapping)
        XCTAssertEqual(ControllerMapping.load(xbox, defaults: store), .defaultGamepad)
        XCTAssertEqual(ControllerMapping.load(.keyboard, defaults: store), .defaultKeyboard)
        XCTAssertEqual(ControllerMapping.savedGamepadKinds(defaults: store), [dualSense])

        ControllerMapping.reset(dualSense, defaults: store)
        XCTAssertEqual(ControllerMapping.load(dualSense, defaults: store), .defaultGamepad)
        XCTAssertEqual(ControllerMapping.savedGamepadKinds(defaults: store), [])
    }

    func testSavingAndResettingTellControllersToReload() {
        let saved = expectation(forNotification: .controllerMappingChanged, object: nil)
        ControllerMapping.defaultKeyboard.save(.keyboard, defaults: store)
        wait(for: [saved], timeout: 1)
        let reset = expectation(forNotification: .controllerMappingChanged, object: nil)
        ControllerMapping.reset(.keyboard, defaults: store)
        wait(for: [reset], timeout: 1)
    }

    func testInputNames() {
        XCTAssertEqual(ControllerInputs.name(of: ControllerMapping.key(.keyZ)), "Z")
        XCTAssertEqual(ControllerInputs.name(of: ControllerMapping.key(.returnOrEnter)), "Return")
        XCTAssertEqual(ControllerInputs.name(of: "dpad.left"), "D-pad Left")
        XCTAssertEqual(ControllerInputs.name(of: "buttonB"), "B (right)")
    }

    // MARK: Several inputs per button

    /// By default the d-pad and the left stick both move, and both together still do.
    func testDpadAndStickBothMove() {
        let pad = ControllerMapping.defaultGamepad
        for direction in ["up", "down", "left", "right"] {
            let button = ControllerAction(rawValue: direction)!.gameButton!
            XCTAssertEqual(pad.resolve(["dpad.\(direction)"], previous: []).buttons, [button])
            XCTAssertEqual(pad.resolve(["leftStick.\(direction)"], previous: []).buttons, [button])
            XCTAssertEqual(pad.resolve(["dpad.\(direction)", "leftStick.\(direction)"], previous: []).buttons, [button])
        }
        // Home opens the menu as well as the Menu button.
        XCTAssertEqual(pad.resolve(["buttonHome"], previous: []).justPressed, [.menu])
    }

    func testAddingKeepsTheOtherInputs() {
        var mapping = ControllerMapping.defaultGamepad
        mapping.assign("dpad.up", to: .up)              // just the d-pad, as remapping did before
        mapping.add("leftStick.up", to: .up)
        mapping.add("rightStick.up", to: .up)
        XCTAssertEqual(mapping.inputs(for: .up), ["dpad.up", "leftStick.up", "rightStick.up"])
        XCTAssertEqual(mapping.resolve(["rightStick.up"], previous: []).buttons, [.up])
        // Adding an input moves it off whatever else had it.
        mapping.add("buttonB", to: .b)
        XCTAssertEqual(mapping.inputs(for: .b), ["buttonA", "buttonB"])
        XCTAssertFalse(mapping.inputs(for: .a).contains("buttonB"))
    }

    func testRemovingOneInputKeepsTheOther() {
        var mapping = ControllerMapping.defaultGamepad
        mapping.remove("dpad.left", from: .left)
        XCTAssertEqual(mapping.inputs(for: .left), ["leftStick.left"])
        XCTAssertEqual(mapping.resolve(["leftStick.left"], previous: []).buttons, [.left])
        XCTAssertEqual(mapping.resolve(["dpad.left"], previous: []).buttons, [])
        mapping.save(.gamepad("Test"), defaults: store)
        XCTAssertEqual(ControllerMapping.load(.gamepad("Test"), defaults: store).inputs(for: .left), ["leftStick.left"])
    }

    /// A mapping saved before several inputs were possible: a direction set to just the d-pad
    /// gets the stick back (and the other way round), custom buttons stay, and it's done once.
    func testOldSingleMappingsAreMigrated() {
        let kind = ControllerKind.gamepad("Old")
        store.set(["up": ["dpad.up"], "down": ["leftStick.down"], "left": ["dpad.left"], "right": ["dpad.right"],
                   "a": ["buttonA"], "b": ["buttonB"], "r": ["leftStick.left"]], forKey: kind.storageKey)
        let migrated = ControllerMapping.load(kind, defaults: store)
        XCTAssertEqual(migrated.inputs(for: .up), ["dpad.up", "leftStick.up"])
        XCTAssertEqual(migrated.inputs(for: .down), ["leftStick.down", "dpad.down"])
        XCTAssertEqual(migrated.inputs(for: .right), ["dpad.right", "leftStick.right"])
        // The stick's left was set to R: it stays there.
        XCTAssertEqual(migrated.inputs(for: .left), ["dpad.left"])
        XCTAssertEqual(migrated.inputs(for: .r), ["leftStick.left"])
        XCTAssertEqual(migrated.inputs(for: .a), ["buttonA"])
        XCTAssertEqual(migrated.inputs(for: .b), ["buttonB"])
        // Once: removing the stick again afterwards sticks.
        var edited = migrated
        edited.remove("leftStick.up", from: .up)
        edited.save(kind, defaults: store)
        XCTAssertEqual(ControllerMapping.load(kind, defaults: store).inputs(for: .up), ["dpad.up"])
    }
}

/// With a controller in use the game fills the display, keeping its shape and the safe area.
final class ControllerOnlyLayoutTests: XCTestCase {
    let shapes: [(String, CGSize, UIEdgeInsets)] = [
        ("phone portrait", CGSize(width: 402, height: 874), UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)),
        ("phone landscape", CGSize(width: 874, height: 402), UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)),
        ("closed portrait", CGSize(width: 466, height: 678), UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)),
        ("closed landscape", CGSize(width: 678, height: 466), UIEdgeInsets(top: 0, left: 84, bottom: 34, right: 0)),
        ("open portrait", CGSize(width: 669, height: 951), UIEdgeInsets(top: 20, left: 0, bottom: 16, right: 0)),
        ("open landscape", CGSize(width: 951, height: 669), UIEdgeInsets(top: 0, left: 20, bottom: 16, right: 20)),
    ]

    func testGameFillsTheSafeAreaAtItsShape() {
        for (name, size, insets) in shapes {
            // The folded foldable's camera side doesn't count: the game may run under the camera.
            let camera = SkinLayout.coverCamera(size: size, insets: insets) != nil
            let side = camera ? 0 : max(insets.left, insets.right)
            let safe = CGRect(x: side, y: insets.top, width: size.width - 2 * side,
                              height: size.height - insets.top - insets.bottom)
            for platform in [GamePlatform.gb, .gba, .snes] {
                let l = SkinLayout.controllerOnly(size: size, insets: insets, platform: platform)
                XCTAssertTrue(l.controllerOnly)
                XCTAssertTrue(safe.insetBy(dx: -0.5, dy: -0.5).contains(l.screen), "\(name) \(platform): in the safe area")
                XCTAssertEqual(l.screen.width / l.screen.height, DisplaySettings.aspect(for: platform), accuracy: 0.01)
                // As large as fits: it touches the safe area's sides or its top and bottom.
                XCTAssertTrue(abs(l.screen.width - safe.width) < 1 || abs(l.screen.height - safe.height) < 1, "\(name) \(platform): fills")
                // Centred on the display (the folded foldable's camera may sit over the game).
                XCTAssertEqual(l.screen.midX, size.width / 2, accuracy: 1, "\(name) \(platform): centred across")
                XCTAssertEqual(l.screen.midY, size.height / 2, accuracy: max(1, abs(insets.top - insets.bottom) / 2 + 1), "\(name) \(platform): centred down")
                XCTAssertTrue([l.dpad, l.a, l.b, l.l, l.r, l.start, l.select].allSatisfy(\.isEmpty), "\(name): no touch controls")
                XCTAssertFalse(l.menu.isEmpty || l.home.isEmpty, "\(name): Menu and Home keys")
                XCTAssertTrue(l.bounds.contains(l.menu) && l.bounds.contains(l.home), "\(name): Menu and Home on the display")
                XCTAssertFalse(l.menu.intersects(l.home), "\(name): Menu and Home apart")
            }
            for platform in [GamePlatform.nds, .n3ds] {
                let l = SkinLayout.controllerOnly(size: size, insets: insets, platform: platform)
                let topAspect: CGFloat = platform == .n3ds ? 5.0 / 3.0 : 4.0 / 3.0
                XCTAssertEqual(l.upperScreen.width / l.upperScreen.height, topAspect, accuracy: 0.01)
                XCTAssertEqual(l.lowerScreen.width / l.lowerScreen.height, 4.0 / 3.0, accuracy: 0.01)
                XCTAssertTrue(safe.insetBy(dx: -0.5, dy: -0.5).contains(l.screen), "\(name) \(platform): in the safe area")
                if size.width > size.height {
                    XCTAssertGreaterThan(l.lowerScreen.minX, l.upperScreen.maxX, "\(name): side by side")
                    XCTAssertEqual(l.lowerScreen.height, l.upperScreen.height, accuracy: 0.5)
                } else {
                    XCTAssertGreaterThan(l.lowerScreen.minY, l.upperScreen.maxY, "\(name): stacked")
                }
                XCTAssertTrue(abs(l.screen.width - safe.width) < 1 || abs(l.screen.height - safe.height) < 1, "\(name) \(platform): fills")
                // The touch screen still takes touches.
                XCTAssertEqual(l.touchScreen, l.lowerScreen)
                XCTAssertNotNil(l.touchScreenPixel(at: CGPoint(x: l.lowerScreen.midX, y: l.lowerScreen.midY)))
                XCTAssertEqual(l.screenParts.count, 2)
                XCTAssertFalse(l.menu.intersects(l.lowerScreen), "\(name) \(platform): Menu key off the touch screen")
                XCTAssertFalse(l.home.isEmpty || l.home.intersects(l.lowerScreen), "\(name) \(platform): Home key, off the touch screen")
                XCTAssertEqual(l.screen.midX, size.width / 2, accuracy: 1, "\(name) \(platform): screens centred across")
            }
        }
    }

    func testSettingDefaultsOnAndSwitches() throws {
        let store = try XCTUnwrap(UserDefaults(suiteName: "HideTouch-\(UUID())"))
        XCTAssertTrue(HideTouchControlsSetting.isOn(store), "on by default")
        store.set(false, forKey: HideTouchControlsSetting.key)
        XCTAssertFalse(HideTouchControlsSetting.isOn(store))
    }
}
