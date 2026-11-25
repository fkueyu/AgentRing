import XCTest
@testable import AgentRingCore

final class FirmwareManifestTests: XCTestCase {
    func testDecodesPublishedManifestShape() throws {
        let json = """
        {
          "schema": 1,
          "version": "0.4.0",
          "builtAt": "2026-11-25T07:29:26.336Z",
          "fqbn": "esp32:esp32:esp32c3:CDCOnBoot=cdc,PartitionScheme=huge_app",
          "partitionScheme": "huge_app",
          "app": {
            "file": "agentring-0.4.0-app.bin",
            "offset": 65536,
            "size": 1072400,
            "sha256": "f19e591d3796e8bd9e7d90bb93e66c395db6dc79970ab43d1be594f35a1cbe8e"
          },
          "merged": {
            "file": "agentring-0.4.0-merged.bin",
            "offset": 0,
            "size": 4194304,
            "sha256": "2600bef65c04d80f4cd3a0ff254407ebdd414e569143b7145f0f26794e4ed482"
          },
          "notes": "USB."
        }
        """
        let manifest = try JSONDecoder().decode(FirmwareManifest.self, from: Data(json.utf8))
        XCTAssertEqual(manifest.version, "0.4.0")
        XCTAssertEqual(manifest.app.offset, 0x10000)
        XCTAssertEqual(manifest.app.size, 1_072_400)
        XCTAssertEqual(manifest.merged.offset, 0)
    }
}
