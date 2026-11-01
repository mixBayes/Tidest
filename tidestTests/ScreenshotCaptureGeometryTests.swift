import CoreGraphics
import XCTest
@testable import tidest

final class ScreenshotCaptureGeometryTests: XCTestCase {
    func testMainDisplayWindowConvertsFromTopLeftToBottomLeft() {
        let result = ScreenshotCaptureGeometry.localWindowRect(CGRect(x: 120, y: 80, width: 400, height: 300),
            screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), primaryScreenTop: 900)
        XCTAssertEqual(result, CGRect(x: 120, y: 520, width: 400, height: 300))
    }

    func testDisplayAboveMainUsesNegativeWindowServerY() {
        let result = ScreenshotCaptureGeometry.localWindowRect(CGRect(x: 50, y: -700, width: 200, height: 200),
            screenFrame: CGRect(x: 0, y: 900, width: 1440, height: 900), primaryScreenTop: 900)
        XCTAssertEqual(result, CGRect(x: 50, y: 500, width: 200, height: 200))
    }

    func testWindowSpanningLeftDisplayIsClippedAndLocal() {
        let result = ScreenshotCaptureGeometry.localWindowRect(CGRect(x: -100, y: 200, width: 500, height: 300),
            screenFrame: CGRect(x: -1280, y: 0, width: 1280, height: 800), primaryScreenTop: 900)
        XCTAssertEqual(result, CGRect(x: 1180, y: 400, width: 100, height: 300))
    }

    func testOtherDisplayAndZeroAreaHaveNoSelectableRegion() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        XCTAssertNil(ScreenshotCaptureGeometry.localWindowRect(CGRect(x: -600, y: 20, width: 200, height: 200),
            screenFrame: screen, primaryScreenTop: 900))
        XCTAssertNil(ScreenshotCaptureGeometry.localWindowRect(CGRect(x: 10, y: 10, width: 0, height: 200),
            screenFrame: screen, primaryScreenTop: 900))
    }

    func testEachDisplayRetainsItsOwnPixelScale() {
        XCTAssertEqual(ScreenshotCaptureGeometry.pixelSize(pointSize: CGSize(width: 1512, height: 982), scale: 2),
                       CGSize(width: 3024, height: 1964))
        XCTAssertEqual(ScreenshotCaptureGeometry.pixelSize(pointSize: CGSize(width: 1920, height: 1080), scale: 1),
                       CGSize(width: 1920, height: 1080))
    }
}
