// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
import UIKit
@testable import PocketPlay

/// The Skins screen's previews come out the same whichever way up the window was when they
/// were worked out (iOS lays the window out sideways for its snapshots while the app is
/// away), and always fit the width they have.
final class SkinsPreviewTests: XCTestCase {
    private func same(_ a: PreviewShape, _ b: PreviewShape, _ what: String) {
        XCTAssertEqual(a.size, b.size, what)
        XCTAssertEqual(a.insets, b.insets, what)
        XCTAssertEqual(a.cornerRadius, b.cornerRadius, what)
    }

    func testPhonePreviewsDoNotDependOnWhichWayUpTheWindowIs() {
        let upright = PreviewDevice.make(window: CGSize(width: 393, height: 852), safe: UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0))
        let sideways = PreviewDevice.make(window: CGSize(width: 852, height: 393), safe: UIEdgeInsets(top: 0, left: 59, bottom: 21, right: 59))
        same(upright.portrait, sideways.portrait, "portrait")
        same(upright.landscape, sideways.landscape, "landscape")
        XCTAssertEqual(upright.portrait.size, CGSize(width: 393, height: 852))
        XCTAssertEqual(upright.portrait.insets, UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0))
        XCTAssertEqual(upright.landscape.insets, UIEdgeInsets(top: 0, left: 59, bottom: 21, right: 59))
        XCTAssertFalse(upright.isFoldable)
        // A home-button iPhone: no home indicator either way.
        let se = PreviewDevice.make(window: CGSize(width: 667, height: 375), safe: .zero)
        XCTAssertEqual(se.portrait.size, CGSize(width: 375, height: 667))
        XCTAssertEqual(se.portrait.insets.bottom, 0)
        XCTAssertEqual(se.landscape.insets.bottom, 0)
    }

    func testFoldableIsRecognisedFoldedAndOpenEitherWayUp() {
        for window in [CGSize(width: 466, height: 678), CGSize(width: 678, height: 466),
                       CGSize(width: 669, height: 951), CGSize(width: 951, height: 669)] {
            XCTAssertTrue(PreviewDevice.make(window: window, safe: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)).isFoldable, "\(window)")
        }
    }

    /// Each row of the foldable's previews fills the width it has and never runs past it,
    /// at every width the Skins screen can have: folded or open, upright or sideways.
    func testFoldablePreviewRowsFitTheirWidth() {
        for width in [300.0, 380, 426, 466, 600, 629, 669, 900] as [CGFloat] {
            let (portrait, landscape) = SkinsView.foldableRowHeights(width: width)
            let portraitRow = portrait * (466.0 / 678.0 + 669.0 / 951.0) + 12
            let landscapeRow = landscape * (678.0 / 466.0 + 951.0 / 669.0) + 12
            XCTAssertLessThanOrEqual(portraitRow, width + 0.5, "portrait row at \(width)")
            XCTAssertLessThanOrEqual(landscapeRow, width + 0.5, "landscape row at \(width)")
            XCTAssertGreaterThan(portrait, 0)
        }
        // A phone's pair: full size where there's room, scaled down together where there isn't.
        let phone = PreviewDevice.make(window: CGSize(width: 393, height: 852), safe: UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0))
        for width in [200.0, 280, 329, 361, 600] as [CGFloat] {
            let (portrait, landscape) = SkinsView.phoneRowHeights(width: width, device: phone)
            let row = portrait * 393 / 852 + landscape * 852 / 393 + 12
            XCTAssertLessThanOrEqual(row, max(width, 72) + 0.5, "phone row at \(width)")
            XCTAssertLessThanOrEqual(portrait, 220)
            XCTAssertEqual(portrait / landscape, 2.2, accuracy: 0.001, "the pair scales together")
        }
        // The same width gives the same sizes, however many times it's worked out.
        XCTAssertEqual(SkinsView.foldableRowHeights(width: 426).portrait, SkinsView.foldableRowHeights(width: 426).portrait)
    }
}
