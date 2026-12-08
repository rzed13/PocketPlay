// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

final class TouchLayoutTests: XCTestCase {
    private let closed = CGSize(width: 466, height: 678)
    private let insets = UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)

    private func defaults() throws -> UserDefaults {
        try XCTUnwrap(UserDefaults(suiteName: "TouchLayoutTests-\(UUID())"))
    }

    func testNoCustomLayoutLeavesTheDefault() {
        let layout = SkinLayout(size: closed, insets: insets, platform: .gb)
        let applied = layout.applying(nil)
        for control in TouchControl.allCases { XCTAssertEqual(applied[control], layout[control], control.title) }
        XCTAssertEqual(applied.controlOpacity, 1)
    }

    func testControlsAndIDs() {
        let gb = SkinLayout(size: closed, insets: insets, platform: .gb)
        XCTAssertFalse(gb.controls.contains(.l), "no shoulders on GB")
        XCTAssertTrue(gb.controls.contains(.dpad) && gb.controls.contains(.a))
        let gba = SkinLayout(size: closed, insets: insets, platform: .gba)
        XCTAssertTrue(gba.controls.contains(.l) && gba.controls.contains(.r))
        XCTAssertEqual(gb.layoutID, "portrait-466x678")
        let full = SkinLayout(size: CGSize(width: 678, height: 466), insets: .zero, platform: .gb, fullScreen: true)
        XCTAssertEqual(full.layoutID, "fullScreen-678x466")
        XCTAssertTrue(full.controls.contains(.ab))
    }

    func testCustomFramesApplyAndStayOnScreen() {
        let layout = SkinLayout(size: closed, insets: insets, platform: .gb)
        var custom = CustomTouchLayout()
        custom.frames["a"] = CGRect(x: 100, y: 100, width: 80, height: 80)
        custom.frames["b"] = CGRect(x: 440, y: 650, width: 80, height: 80)    // off the bottom-right
        custom.frames["l"] = CGRect(x: 10, y: 10, width: 50, height: 20)      // GB has no L: ignored
        custom.opacity = 0.5
        let applied = layout.applying(custom)
        XCTAssertEqual(applied.a, CGRect(x: 100, y: 100, width: 80, height: 80))
        XCTAssertEqual(applied.b, CGRect(x: 386, y: 598, width: 80, height: 80))
        XCTAssertEqual(applied.dpad, layout.dpad, "untouched controls keep the default")
        XCTAssertFalse(applied.controls.contains(.l))
        XCTAssertEqual(applied.controlOpacity, 0.5)
    }

    func testSaveLoadResetPerConsoleAndLayout() throws {
        let store = try defaults()
        var custom = CustomTouchLayout()
        custom.frames["dpad"] = CGRect(x: 20, y: 400, width: 150, height: 150)
        custom.opacity = 0.6
        custom.save(platform: .gbc, layoutID: "portrait-466x678", defaults: store)
        XCTAssertEqual(CustomTouchLayout.load(platform: .gbc, layoutID: "portrait-466x678", defaults: store), custom)
        XCTAssertNil(CustomTouchLayout.load(platform: .gb, layoutID: "portrait-466x678", defaults: store))
        XCTAssertNil(CustomTouchLayout.load(platform: .gbc, layoutID: "landscape-678x466", defaults: store))

        CustomTouchLayout.reset(platform: .gbc, layoutID: "portrait-466x678", defaults: store)
        XCTAssertNil(CustomTouchLayout.load(platform: .gbc, layoutID: "portrait-466x678", defaults: store))

        // Saving an unchanged layout stores nothing.
        CustomTouchLayout().save(platform: .gba, layoutID: "x", defaults: store)
        XCTAssertNil(store.object(forKey: CustomTouchLayout.key(platform: .gba, layoutID: "x")))
    }

    /// The Edit Layout panel sits where it covers no control, in every display shape,
    /// and stays on screen. Covers the full panel and the folded bar.
    func testEditPanelStaysClearOfTheControls() {
        let shapes: [(String, CGSize, UIEdgeInsets, Bool)] = [
            ("closed portrait", CGSize(width: 466, height: 678), UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84), false),
            ("closed landscape", CGSize(width: 678, height: 466), UIEdgeInsets(top: 0, left: 84, bottom: 34, right: 0), false),
            ("closed full screen", CGSize(width: 678, height: 466), UIEdgeInsets(top: 0, left: 84, bottom: 34, right: 0), true),
            ("open landscape", CGSize(width: 951, height: 669), UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84), false),
            ("open full screen", CGSize(width: 951, height: 669), UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84), true),
            ("phone landscape", CGSize(width: 852, height: 393), UIEdgeInsets(top: 0, left: 59, bottom: 21, right: 59), false),
            ("phone full screen", CGSize(width: 852, height: 393), UIEdgeInsets(top: 0, left: 59, bottom: 21, right: 59), true),
        ]
        for (name, size, insets, full) in shapes {
            for platform in GamePlatform.allCases {
                let layout = SkinLayout(size: size, insets: insets, platform: platform, fullScreen: full)
                for panel in [CGSize(width: min(size.width - 32, 320), height: 190), CGSize(width: 200, height: 44)] {
                    let centre = TouchLayoutEditor.panelCentre(size: panel, avoiding: layout)
                    let rect = CGRect(x: centre.x - panel.width / 2, y: centre.y - panel.height / 2,
                                      width: panel.width, height: panel.height)
                    let label = "\(name), \(platform), panel \(panel)"
                    XCTAssertTrue(layout.bounds.contains(rect), label)
                    // The full panel may not fit beside the controls on a short phone in landscape;
                    // the folded bar always must.
                    if panel.height < 60 || size.height > 400 {
                        for control in layout.controls {
                            XCTAssertFalse(layout[control].intersects(rect), "\(label) covers \(control)")
                        }
                    }
                }
            }
        }
    }

    /// A panel dragged past the edge stays on screen.
    func testEditPanelIsKeptOnScreen() {
        let area = CGRect(x: 0, y: 0, width: 400, height: 800)
        let size = CGSize(width: 300, height: 190)
        XCTAssertEqual(TouchLayoutEditor.keep(CGPoint(x: -50, y: 900), size: size, inside: area), CGPoint(x: 150, y: 705))
        XCTAssertEqual(TouchLayoutEditor.keep(CGPoint(x: 200, y: 400), size: size, inside: area), CGPoint(x: 200, y: 400))
    }

    func testSnapping() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 800)
        let other = CGRect(x: 40, y: 500, width: 60, height: 60)   // centre (70, 530)
        // Near the display's middle and the other control's row: both snap.
        var (frame, guides) = TouchSnap.snap(CGRect(x: 175, y: 495, width: 60, height: 60), others: [other],
                                             screen: .zero, bounds: bounds)
        XCTAssertEqual(frame.midX, 200)
        XCTAssertEqual(frame.midY, 530)
        XCTAssertEqual(Set(guides), [.vertical(200), .horizontal(530)])
        // Near the right edge margin.
        (frame, guides) = TouchSnap.snap(CGRect(x: 320, y: 100, width: 60, height: 60), others: [],
                                         screen: .zero, bounds: bounds)
        XCTAssertEqual(frame.maxX, 400 - TouchSnap.edgeMargin)
        XCTAssertEqual(guides, [.vertical(384)])
        // Far from everything: unchanged.
        let free = CGRect(x: 250, y: 250, width: 40, height: 40)
        (frame, guides) = TouchSnap.snap(free, others: [other], screen: .zero, bounds: bounds)
        XCTAssertEqual(frame, free)
        XCTAssertTrue(guides.isEmpty)
    }
}
