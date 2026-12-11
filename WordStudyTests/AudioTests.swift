import XCTest
@testable import WordStudy

final class AudioTextTests: XCTestCase {
    func testTimeText() {
        XCTAssertEqual(TimeText.format(0), "0:00")
        XCTAssertEqual(TimeText.format(83.9), "1:23")
        XCTAssertEqual(TimeText.format(3725), "1:02:05")
        XCTAssertEqual(TimeText.format(.nan), "0:00")
    }

    func testRateText() {
        XCTAssertEqual(PlayerView.rateText(0.75), "0.75x")
        XCTAssertEqual(PlayerView.rateText(1.0), "1x")
        XCTAssertEqual(PlayerView.rateText(1.25), "1.25x")
        XCTAssertEqual(PlayerView.rateText(1.5), "1.5x")
    }
}
