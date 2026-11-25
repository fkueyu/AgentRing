import XCTest
@testable import AgentRingCore

final class ESPFlashProtocolTests: XCTestCase {
    func testSlipRoundTripEscapesSpecialBytes() {
        let payload = Data([0x00, 0xC0, 0xDB, 0xDC, 0xDD, 0x7F])
        let encoded = ESPFlashProtocol.slipEncode(payload)
        XCTAssertEqual(encoded.first, 0xC0)
        XCTAssertEqual(encoded.last, 0xC0)
        XCTAssertEqual(ESPFlashProtocol.slipDecodeFrames(encoded), [payload])
    }

    func testChecksumStartsAtEf() {
        XCTAssertEqual(ESPFlashProtocol.checksum(Data([0x01])), 0xEE)
        XCTAssertEqual(ESPFlashProtocol.checksum(Data([0xEF])), 0x00)
    }

    func testSyncPacket() {
        let packet = ESPFlashProtocol.slipDecodeFrames(ESPFlashProtocol.syncRequest())
        XCTAssertEqual(packet.count, 1)
        let frame = packet[0]
        XCTAssertEqual(Array(frame[0..<2]), [0x00, 0x08])
        XCTAssertEqual(Array(frame[2..<4]), [0x24, 0x00])
        XCTAssertEqual(Array(frame[4..<8]), [0x00, 0x00, 0x00, 0x00])
        XCTAssertEqual(Array(frame[8..<12]), [0x07, 0x07, 0x12, 0x20])
        XCTAssertEqual(frame.count, 8 + 36)
    }

    func testSpiSetupPackets() {
        let attach = ESPFlashProtocol.slipDecodeFrames(ESPFlashProtocol.spiAttach())[0]
        XCTAssertEqual(attach[1], 0x0D)
        XCTAssertEqual(Array(attach[8..<16]), Array(repeating: 0, count: 8))

        let params = ESPFlashProtocol.slipDecodeFrames(ESPFlashProtocol.spiSetParams())[0]
        XCTAssertEqual(params[1], 0x0B)
        XCTAssertEqual(params.count, 8 + 24)
        XCTAssertEqual(Array(params[8..<12]), [0, 0, 0, 0])
        XCTAssertEqual(Array(params[12..<16]), [0x00, 0x00, 0x40, 0x00])
    }

    func testFlashBeginAndDataPackets() {
        let begin = ESPFlashProtocol.slipDecodeFrames(
            ESPFlashProtocol.flashBegin(offset: 0x10000, size: 2_048, blockSize: 1_024)
        )[0]
        XCTAssertEqual(begin[1], 0x02)
        XCTAssertEqual(Array(begin[8..<28]), [
            0x00, 0x08, 0x00, 0x00, // size
            0x02, 0x00, 0x00, 0x00, // blocks
            0x00, 0x04, 0x00, 0x00, // block size
            0x00, 0x00, 0x01, 0x00, // offset
            0x00, 0x00, 0x00, 0x00, // encrypted flag
        ])

        let block = Data(repeating: 0xAA, count: 4)
        let data = ESPFlashProtocol.slipDecodeFrames(
            ESPFlashProtocol.flashData(sequence: 7, block: block)
        )[0]
        XCTAssertEqual(data[1], 0x03)
        XCTAssertEqual(Array(data[8..<12]), [0x04, 0x00, 0x00, 0x00])
        XCTAssertEqual(Array(data[12..<16]), [0x07, 0x00, 0x00, 0x00])
        XCTAssertEqual(Array(data[24..<28]), [0xAA, 0xAA, 0xAA, 0xAA])
    }

    func testResponseParsesValueAndData() {
        var frame = Data([0x01, 0x08, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00])
        frame.append(contentsOf: [0x00, 0x00, 0x00, 0x00])
        let response = ESPFlashProtocol.response(from: frame)
        XCTAssertEqual(response?.command, 0x08)
        XCTAssertEqual(response?.value, 0)
        XCTAssertEqual(response?.data, Data([0, 0, 0, 0]))
    }
}

final class ESP32HardwareProbeTests: XCTestCase {
    func testProbeConnectedDeviceWhenRequested() throws {
        guard ProcessInfo.processInfo.environment["AGENTRING_USB_PROBE"] == "1" else {
            throw XCTSkip("set AGENTRING_USB_PROBE=1 to talk to a connected ESP32")
        }
        let ports = ESP32Flasher.listPorts()
        XCTAssertFalse(ports.isEmpty, "no /dev/cu.usb* port")
        let reset = ProcessInfo.processInfo.environment["AGENTRING_USB_PROBE_NO_RESET"] != "1"
        var lastError: Error?
        for port in ports {
            do {
                let result = try ESP32Flasher.probe(port: port.path, reset: reset)
                print("ESP32 probe \(port.path): \(result)")
                return
            } catch {
                lastError = error
                print("ESP32 probe \(port.path) failed: \(error.localizedDescription)")
            }
        }
        throw lastError ?? ESPFlashError.noPort
    }
}

final class ESP32HardwareFlashTests: XCTestCase {
    func testFlashConnectedDeviceWhenRequested() throws {
        guard let imagePath = ProcessInfo.processInfo.environment["AGENTRING_USB_FLASH_IMAGE"] else {
            throw XCTSkip("set AGENTRING_USB_FLASH_IMAGE to flash a real ESP32")
        }
        let image = try Data(contentsOf: URL(fileURLWithPath: imagePath))
        let ports = ESP32Flasher.listPorts()
        XCTAssertFalse(ports.isEmpty)
        var lastError: Error?
        for port in ports {
            do {
                try ESP32Flasher.flash(
                    image: image,
                    offset: 0x10000,
                    port: port.path
                ) { percent in
                    if Int(percent * 100) % 10 == 0 {
                        print(String(format: "flash %.0f%%", percent * 100))
                    }
                }
                print("flash ok on \(port.path)")
                return
            } catch {
                lastError = error
                print("flash \(port.path) failed: \(error.localizedDescription)")
            }
        }
        throw lastError ?? ESPFlashError.noPort
    }
}

final class ESP32HardwareResetTests: XCTestCase {
    func testResetToApplicationWhenRequested() throws {
        guard ProcessInfo.processInfo.environment["AGENTRING_USB_RESET"] == "1" else {
            throw XCTSkip("set AGENTRING_USB_RESET=1 to reset a connected ESP32")
        }
        let ports = ESP32Flasher.listPorts()
        XCTAssertFalse(ports.isEmpty)
        try ESP32Flasher.resetToApplication(port: ports[0].path)
        print("reset \(ports[0].path)")
    }
}
