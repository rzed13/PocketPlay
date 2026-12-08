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
}
