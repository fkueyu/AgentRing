import Darwin
import Foundation

public struct SerialPortInfo: Identifiable, Sendable, Hashable {
    public let id: String
    public let name: String
    public let path: String

    public init(id: String, name: String, path: String) {
        self.id = id
        self.name = name
        self.path = path
    }
}

public enum ESPFlashError: LocalizedError {
    case noPort
    case openFailed(String)
    case configureFailed(String)
    case syncFailed
    case commandFailed(String)
    case imageTooLarge
    case timeout

    public var errorDescription: String? {
        switch self {
        case .noPort: "No ESP32 serial port found"
        case .openFailed(let path): "Cannot open \(path)"
        case .configureFailed(let message): "Cannot configure serial port: \(message)"
        case .syncFailed: "ESP32 did not answer the bootloader sync"
        case .commandFailed(let message): "ESP32 rejected the command: \(message)"
        case .imageTooLarge: "Firmware image is larger than the flash area"
        case .timeout: "ESP32 response timed out"
        }
    }
}

/// Native ROM-loader flashing over the ESP32 USB-Serial/JTAG or USB-UART port.
///
/// This intentionally uses the ROM loader only (no stub upload): it is slower
/// but much smaller than porting esptool, and the app image is ~1 MB.
public enum ESP32Flasher {
    public static let blockSize: UInt32 = 1_024

    public static func listPorts() -> [SerialPortInfo] {
        let prefixes = [
            "cu.usbmodem", "cu.usbserial", "cu.wchusbserial",
            "cu.SLAB_USBtoUART", "cu.usbmodem",
        ]
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: "/dev") else {
            return []
        }
        return names
            .filter { name in prefixes.contains { name.hasPrefix($0) } }
            .sorted()
            .map { name in
                SerialPortInfo(
                    id: "/dev/\(name)",
                    name: name.replacingOccurrences(of: "cu.", with: ""),
                    path: "/dev/\(name)"
                )
            }
    }

    /// Enter the ROM bootloader and perform the sync handshake. This is safe:
    /// it does not erase or write flash.
    @discardableResult
    public static func probe(port: String, reset: Bool = true) throws -> String {
        let serial = try ESPSerialConnection(path: port)
        if reset { try serial.resetIntoBootloader() }
        let response = try serial.sync()
        return "ESP32 bootloader \(response)"
    }

    /// Hard reset out of the ROM loader and let the application boot.
    public static func resetToApplication(port: String) throws {
        let serial = try ESPSerialConnection(path: port)
        serial.resetToApplication()
    }

    public static func flash(
        image: Data,
        offset: UInt32,
        port: String,
        progress: @Sendable @escaping (Double) -> Void
    ) throws {
        guard !image.isEmpty else { throw ESPFlashError.imageTooLarge }
        let serial = try ESPSerialConnection(path: port)
        try serial.resetIntoBootloader()
        _ = try serial.sync()

        try serial.expect(command: 0x0D, after: ESPFlashProtocol.spiAttach(), timeout: 3)
        try serial.expect(command: 0x0B, after: ESPFlashProtocol.spiSetParams(), timeout: 3)

        let imageSize = UInt32(image.count)
        let blocks = (imageSize + blockSize - 1) / blockSize
        try serial.expect(
            command: 0x02,
            after: ESPFlashProtocol.flashBegin(
                offset: offset,
                size: imageSize,
                blockSize: blockSize
            ),
            timeout: 120
        )

        var block = Data(count: Int(blockSize))
        for sequence in 0..<blocks {
            let start = Int(sequence) * Int(blockSize)
            let end = min(start + Int(blockSize), image.count)
            if start < image.count {
                block = image.subdata(in: start..<end)
                if block.count < Int(blockSize) {
                    block.append(Data(repeating: 0xFF, count: Int(blockSize) - block.count))
                }
            } else {
                block = Data(repeating: 0xFF, count: Int(blockSize))
            }

            try serial.expect(
                command: 0x03,
                after: ESPFlashProtocol.flashData(sequence: sequence, block: block),
                timeout: 4
            )
            progress(Double(sequence + 1) / Double(blocks))
        }

        // The C3 ROM does not answer FLASH_END; esptool leaves bootloader
        // mode with an RTS hard reset instead. The image was already checked
        // against the downloaded SHA-256 before this call.
        serial.resetToApplication()
        progress(1)
    }
}

/// Small termios wrapper. Not Sendable: use it from one task at a time.
final class ESPSerialConnection {
    private var fd: Int32 = -1
    private let path: String

    init(path: String) throws {
        self.path = path
        try openPort()
    }

    deinit {
        closePort()
    }

    private func openPort() throws {
        fd = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else { throw ESPFlashError.openFailed(path) }
        do {
            try configure()
        } catch {
            closePort()
            throw error
        }
    }

    private func closePort() {
        if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
    }

    private func configure() throws {
        var options = termios()
        guard tcgetattr(fd, &options) == 0 else {
            throw ESPFlashError.configureFailed("tcgetattr")
        }
        cfmakeraw(&options)
        cfsetspeed(&options, speed_t(B115200))
        options.c_cflag |= tcflag_t(CS8 | CREAD | CLOCAL)
        options.c_cflag &= ~tcflag_t(CRTSCTS)
        options.c_cc.16 = 0 // VMIN
        options.c_cc.17 = 1 // VTIME
        guard tcsetattr(fd, TCSANOW, &options) == 0 else {
            throw ESPFlashError.configureFailed("tcsetattr")
        }
        tcflush(fd, TCIOFLUSH)
    }

    /// USB-JTAG-Serial reset sequence from esptool. The USB device
    /// re-enumerates, so close and reopen the tty afterwards.
    func resetIntoBootloader() throws {
        setRTS(false)
        setDTR(false)
        usleep(100_000)
        setDTR(true)
        setRTS(false)
        usleep(100_000)
        setRTS(true)
        setDTR(false)
        setRTS(true)
        usleep(100_000)
        setDTR(false)
        setRTS(false)

        closePort()
        // Wait for the USB-JTAG interface to come back.
        var lastError: Error?
        for _ in 0..<25 {
            usleep(120_000)
            do {
                try openPort()
                usleep(300_000)
                tcflush(fd, TCIOFLUSH)
                return
            } catch {
                lastError = error
            }
        }
        throw lastError ?? ESPFlashError.openFailed(path)
    }

    /// RTS pulse used by esptool's USB-JTAG hard reset. The USB device
    /// re-enumerates, so close the tty after releasing reset.
    func resetToApplication() {
        setRTS(true)
        usleep(200_000)
        setRTS(false)
        usleep(200_000)
        closePort()
    }

    private func setDTR(_ on: Bool) {
        var bits = Int32(TIOCM_DTR)
        _ = ioctl(fd, on ? TIOCMBIS : TIOCMBIC, &bits)
    }

    private func setRTS(_ on: Bool) {
        var bits = Int32(TIOCM_RTS)
        _ = ioctl(fd, on ? TIOCMBIS : TIOCMBIC, &bits)
    }

    @discardableResult
    func sync() throws -> String {
        for _ in 0..<10 {
            try write(ESPFlashProtocol.syncRequest())
            if let response = try receive(command: 0x08, timeout: 0.35) {
                // The ROM answers one SYNC with eight responses. Drain the
                // remaining seven before the next command, exactly like
                // esptool; otherwise FLASH_BEGIN can be lost.
                for _ in 0..<7 {
                    _ = try? receive(command: 0x08, timeout: 0.2)
                }
                tcflush(fd, TCIFLUSH)
                return "v\(response.value)"
            }
        }
        throw ESPFlashError.syncFailed
    }

    func expect(command: UInt8, after packet: Data, timeout: TimeInterval) throws {
        try write(packet)
        guard let response = try receive(command: command, timeout: timeout) else {
            throw ESPFlashError.commandFailed(String(format: "0x%02x timeout", command))
        }
        // ROM status is the first byte of the response payload; the second
        // byte is an error reason. FLASH_DATA's response also starts with 0.
        if let status = response.data.first, status != 0 {
            let reason = response.data.dropFirst().first.map(String.init) ?? "0"
            throw ESPFlashError.commandFailed("status \(status) reason \(reason)")
        }
    }

    private func receive(command: UInt8, timeout: TimeInterval) throws -> ESPFlashProtocol.Response? {
        let deadline = Date().addingTimeInterval(timeout)
        var buffer = Data()
        while Date() < deadline {
            var chunk = [UInt8](repeating: 0, count: 4096)
            let count = Darwin.read(fd, &chunk, chunk.count)
            if count > 0 {
                buffer.append(contentsOf: chunk.prefix(count))
                for frame in ESPFlashProtocol.slipDecodeFrames(buffer) {
                    if let response = ESPFlashProtocol.response(from: frame),
                       response.command == command {
                        return response
                    }
                }
            } else if count < 0, errno != EAGAIN, errno != EWOULDBLOCK {
                throw ESPFlashError.commandFailed("read errno \(errno)")
            }
            usleep(1_000)
        }
        return nil
    }

    private func write(_ data: Data) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < data.count {
                let count = Darwin.write(fd, base.advanced(by: offset), data.count - offset)
                if count > 0 {
                    offset += count
                } else if count < 0, errno != EAGAIN, errno != EWOULDBLOCK {
                    throw ESPFlashError.commandFailed("write errno \(errno)")
                } else {
                    usleep(1_000)
                }
            }
        }
    }
}
