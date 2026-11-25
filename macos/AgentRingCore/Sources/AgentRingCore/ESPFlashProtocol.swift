import Foundation

/// Pure wire-format helpers for the ESP32 ROM serial loader.
///
/// This is intentionally independent of IOKit/termios so the packet format,
/// checksum and SLIP escaping can be tested without a device. The app's serial
/// connection owns the actual port.
public enum ESPFlashProtocol {
    public static let syncData = Data([0x07, 0x07, 0x12, 0x20] + Array(repeating: 0x55, count: 32))
    public static let slipEnd: UInt8 = 0xC0
    public static let slipEscape: UInt8 = 0xDB
    public static let slipEscapedEnd: UInt8 = 0xDC
    public static let slipEscapedEscape: UInt8 = 0xDD

    public struct Response: Sendable, Equatable {
        public let command: UInt8
        public let value: UInt32
        public let data: Data

        public init(command: UInt8, value: UInt32, data: Data) {
            self.command = command
            self.value = value
            self.data = data
        }
    }

    /// ESP serial packets are `direction, op, size, value, data`, wrapped in
    /// SLIP. The 32-bit `value` field carries the XOR checksum for write
    /// commands.
    public static func command(_ op: UInt8, data: Data = Data(), checksum: UInt32 = 0) -> Data {
        var payload = Data()
        payload.append(0x00)
        payload.append(op)
        payload.appendUInt16(UInt16(data.count))
        payload.appendUInt32(checksum)
        payload.append(data)
        return slipEncode(payload)
    }

    public static func syncRequest() -> Data {
        command(0x08, data: syncData)
    }

    public static func spiAttach() -> Data {
        // ESP32-C3: hspi_arg = 0, 0
        command(0x0D, data: Data(repeating: 0, count: 8))
    }

    /// ESP32-C3 embedded 4 MB flash: total size, block, sector, page and
    /// status mask. Matches the values esptool sends in `--no-stub` mode.
    public static func spiSetParams(
        flashSize: UInt32 = 0x0040_0000,
        blockSize: UInt32 = 0x0001_0000,
        sectorSize: UInt32 = 0x0000_1000,
        pageSize: UInt32 = 0x0000_0100,
        statusMask: UInt32 = 0x0000_FFFF
    ) -> Data {
        var data = Data()
        data.appendUInt32(0)
        data.appendUInt32(flashSize)
        data.appendUInt32(blockSize)
        data.appendUInt32(sectorSize)
        data.appendUInt32(pageSize)
        data.appendUInt32(statusMask)
        return command(0x0B, data: data)
    }

    public static func flashBegin(offset: UInt32, size: UInt32, blockSize: UInt32) -> Data {
        let blocks = (size + blockSize - 1) / blockSize
        var data = Data()
        data.appendUInt32(size)
        data.appendUInt32(blocks)
        data.appendUInt32(blockSize)
        data.appendUInt32(offset)
        // ESP32-C3 (and other non-ESP32/ESP8266 ROMs) expect the extra
        // encrypted-write flag; esptool appends it for C3.
        data.appendUInt32(0)
        return command(0x02, data: data)
    }

    public static func flashData(sequence: UInt32, block: Data) -> Data {
        var data = Data()
        data.appendUInt32(UInt32(block.count))
        data.appendUInt32(sequence)
        data.appendUInt32(0)
        data.appendUInt32(0)
        data.append(block)
        return command(0x03, data: data, checksum: checksum(block))
    }

    public static func flashEnd(reboot: Bool) -> Data {
        var data = Data()
        // The ROM's FLASH_END flag is inverted: 0 means reboot.
        data.appendUInt32(reboot ? 0 : 1)
        return command(0x04, data: data)
    }

    public static func checksum(_ data: Data) -> UInt32 {
        var value: UInt8 = 0xEF
        for byte in data { value ^= byte }
        return UInt32(value)
    }

    public static func slipEncode(_ data: Data) -> Data {
        var out = Data([slipEnd])
        for byte in data {
            switch byte {
            case slipEnd:
                out.append(slipEscape); out.append(slipEscapedEnd)
            case slipEscape:
                out.append(slipEscape); out.append(slipEscapedEscape)
            default:
                out.append(byte)
            }
        }
        out.append(slipEnd)
        return out
    }

    /// Decode complete SLIP frames in a receive buffer. Incomplete trailing
    /// data is ignored; the caller keeps reading and calls this again.
    public static func slipDecodeFrames(_ data: Data) -> [Data] {
        var frames: [Data] = []
        var current = Data()
        var inFrame = false
        var escaped = false

        for byte in data {
            if byte == slipEnd {
                if inFrame, !current.isEmpty { frames.append(current) }
                current.removeAll(keepingCapacity: true)
                inFrame = true
                escaped = false
                continue
            }
            guard inFrame else { continue }
            if escaped {
                switch byte {
                case slipEscapedEnd: current.append(slipEnd)
                case slipEscapedEscape: current.append(slipEscape)
                default: current.append(byte)
                }
                escaped = false
            } else if byte == slipEscape {
                escaped = true
            } else {
                current.append(byte)
            }
        }
        return frames
    }

    public static func response(from frame: Data) -> Response? {
        guard frame.count >= 8, frame[0] == 0x01 else { return nil }
        let command = frame[1]
        let size = Int(readUInt16(frame, at: 2))
        let value = readUInt32(frame, at: 4)
        guard frame.count >= 8 + size else { return nil }
        let body = frame.subdata(in: 8..<(8 + size))
        return Response(command: command, value: value, data: body)
    }

    private static func readUInt16(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}

private extension Data {
    mutating func appendUInt16(_ value: UInt16) {
        append(UInt8(value & 0xff))
        append(UInt8((value >> 8) & 0xff))
    }

    mutating func appendUInt32(_ value: UInt32) {
        append(UInt8(value & 0xff))
        append(UInt8((value >> 8) & 0xff))
        append(UInt8((value >> 16) & 0xff))
        append(UInt8((value >> 24) & 0xff))
    }
}
