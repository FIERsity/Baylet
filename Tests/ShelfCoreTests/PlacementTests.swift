import CoreGraphics
import XCTest
import ShelfCore

final class PlacementTests: XCTestCase {
    let display = CGRect(x: -1440, y: -240, width: 1440, height: 1100)
    let band = CGRect(x: -28, y: -160, width: 28, height: 960)

    func testClicksSmallMotionsAndTextNeverArmNormalTarget() throws {
        var drag = DragIntent(start: CGPoint(x: -1, y: 500), change: 10)
        XCTAssertNil(drag.approach(at: CGPoint(x: -1, y: 500), bands: [band]))
        XCTAssertNil(drag.approach(at: CGPoint(x: -3, y: 502), bands: [band]))
        let near = try XCTUnwrap(drag.approach(at: CGPoint(x: -1, y: 540), bands: [band]))
        XCTAssertNil(drag.receiver(near: near, edge: .right, evidence: .unsupported))
        XCTAssertEqual(drag.receiver(near: near, edge: .right, evidence: .unknown)?.minX, -5)
        XCTAssertEqual(drag.receiver(near: near, edge: .left, evidence: .unknown)?.minX, band.minX)
        XCTAssertEqual(drag.receiver(near: near, edge: .right, evidence: .files), band)
        XCTAssertNil(drag.approach(at: CGPoint(x: -550, y: 40), bands: [band]))
        XCTAssertNil(drag.approach(at: CGPoint(x: -1, y: -190), bands: [band]))
    }

    func testAllExposedSectionsAndBothSidesOfDisplay() {
        for side in [Edge.left, .right] {
            let other = CGRect(x: side == .left ? -2240 : 0, y: 180, width: 800, height: 240)
            let bands = side.activationBands(screen: display, others: [other])
            XCTAssertEqual(bands.count, 2)
            XCTAssertEqual(bands.filter { $0.contains(CGPoint(x: $0.midX, y: 320)) }.count, 0)
            for b in bands {
                for y in [b.minY + 1, b.midY, b.maxY - 1] {
                    let target = side.bubble(in: display, band: b, at: y)
                    XCTAssertTrue(display.contains(target))
                    XCTAssertTrue(target.contains(CGPoint(x: b.midX, y: y)))
                }
            }
        }
    }

    func testDockAndMenuRemainFree() throws {
        let visible = CGRect(x: -1358, y: -240, width: 1358, height: 1075)
        let left = try XCTUnwrap(Edge.left.activationBands(screen: display, visible: visible, others: []).first)
        XCTAssertEqual(left.minX, visible.minX)
        XCTAssertTrue(visible.contains(left))
        XCTAssertTrue(visible.contains(Edge.left.bubble(in: visible, band: left, at: left.maxY)))
        let broken = CGRect(x: 99, y: 200, width: 100, height: 1)
        XCTAssertEqual(Edge.right.activationBands(screen: broken, others: []), [])
    }
}
