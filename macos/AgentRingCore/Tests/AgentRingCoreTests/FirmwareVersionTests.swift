import XCTest
@testable import AgentRingCore

final class FirmwareVersionTests: XCTestCase {
    func testEqualVersions() {
        XCTAssertEqual(FirmwareVersion.compare("0.4.0", "0.4.0"), 0)
        XCTAssertEqual(FirmwareVersion.compare("1.0", "1.0.0"), 0)
        XCTAssertFalse(FirmwareVersion.isNewer("0.4.0", than: "0.4.0"))
    }

    func testPatchAndMinorOrdering() {
        XCTAssertEqual(FirmwareVersion.compare("0.4.1", "0.4.0"), 1)
        XCTAssertEqual(FirmwareVersion.compare("0.4.0", "0.4.1"), -1)
        XCTAssertEqual(FirmwareVersion.compare("0.10.0", "0.9.0"), 1)
        XCTAssertTrue(FirmwareVersion.isNewer("1.0.0", than: "0.9.9"))
    }

    func testLongerVersionWinsByMissingZeroes() {
        XCTAssertEqual(FirmwareVersion.compare("1.0.1", "1.0"), 1)
        XCTAssertEqual(FirmwareVersion.compare("1.0", "1.0.1"), -1)
    }

    func testSuffixAfterDigitsIsIgnored() {
        XCTAssertEqual(FirmwareVersion.compare("0.4.0-rc1", "0.4.0"), 0)
    }

    func testUnparsableVersionsAreUnknown() {
        XCTAssertNil(FirmwareVersion.compare("dev", "0.4.0"))
        XCTAssertNil(FirmwareVersion.compare("", "0.4.0"))
        XCTAssertNil(FirmwareVersion.compare("v1.0", "1.0"))
        XCTAssertFalse(FirmwareVersion.isNewer("dev", than: "0.4.0"))
    }

    func testWhitespaceIsTrimmed() {
        XCTAssertEqual(FirmwareVersion.compare(" 0.4.0\n", "0.4.0"), 0)
    }
}
