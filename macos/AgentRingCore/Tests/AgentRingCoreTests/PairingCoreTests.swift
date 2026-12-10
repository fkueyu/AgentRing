import XCTest
@testable import AgentRingCore

final class PairingCoreTests: XCTestCase {
    // MARK: - StreamHello

    func testLegacyHelloLine() {
        let hello = StreamHello(line: "AGENTRING hello 1 pixels=24 shape=ring")
        XCTAssertEqual(hello?.version, 1)
        XCTAssertEqual(hello?.state, .legacy)
        XCTAssertEqual(hello?.isLegacy, true)
        XCTAssertEqual(hello?.geometry.pixels, 24)
        XCTAssertEqual(hello?.ringID, nil)

        let bare = StreamHello(line: "AGENTRING hello 1")
        XCTAssertEqual(bare?.state, .legacy)
        XCTAssertEqual(bare?.pixels, DeviceGeometry.fallback.pixels)
    }

    func testV2PairedHelloLine() {
        let secret = String(repeating: "ab", count: 16)
        let line = "AGENTRING hello 2 id=65123456 pixels=60 shape=strip fw=0.10.0 state=paired secret=\(secret)"
        let hello = StreamHello(line: line)
        XCTAssertEqual(hello?.version, 2)
        XCTAssertEqual(hello?.state, .paired)
        XCTAssertEqual(hello?.ringID, "65123456")
        XCTAssertEqual(hello?.secret, secret)
        XCTAssertEqual(hello?.pixels, 60)
        XCTAssertEqual(hello?.topology, .strip)
        XCTAssertEqual(hello?.firmware, "0.10.0")
        XCTAssertEqual(hello?.isLegacy, false)
        XCTAssertEqual(hello?.line(), line + "\n")
    }

    func testV2UnpairedAndProbe() {
        let unpaired = StreamHello(line: "AGENTRING hello 2 id=65123456 pixels=24 shape=ring state=unpaired")
        XCTAssertEqual(unpaired?.state, .unpaired)
        XCTAssertNil(unpaired?.secret)

        let probe = StreamHello(line: "AGENTRING hello 2 id=65123456 pixels=24 shape=ring state=probe")
        XCTAssertEqual(probe?.state, .probe)
    }

    func testV2RejectsMalformedHellos() {
        XCTAssertNil(StreamHello(line: "AGENTRING hello 2 pixels=24 shape=ring state=paired secret=\(String(repeating: "ab", count: 16))"))
        XCTAssertNil(StreamHello(line: "AGENTRING hello 2 id=65123456 pixels=24 state=paired"))
        XCTAssertNil(StreamHello(line: "AGENTRING hello 2 id=65123456 pixels=24 state=paired secret=short"))
        XCTAssertNil(StreamHello(line: "AGENTRING hello 2 id=not-a-ring pixels=24 state=unpaired"))
        XCTAssertNil(StreamHello(line: "AGENTRING hello 2 id=65123456 pixels=24 state=unknown"))
        XCTAssertNil(StreamHello(line: "AGENTRING nope"))
        XCTAssertNil(StreamHello(line: "hello"))
    }

    func testHelloRoundTripForUnpairedRing() {
        let hello = StreamHello(version: 2, ringID: "A1B2C3D4", pixels: 60, topology: .strip, state: .unpaired, firmware: "0.10.0")
        XCTAssertEqual(hello.ringID, "a1b2c3d4")
        let reparsed = StreamHello(line: hello.line())
        XCTAssertEqual(reparsed, hello)
    }

    // MARK: - StreamLine / secret

    func testCommandParsing() {
        XCTAssertEqual(StreamLine.parse("AGENTRING ok"), .ok)
        XCTAssertEqual(StreamLine.parse("AGENTRING wait\n"), .wait)
        XCTAssertEqual(StreamLine.parse("AGENTRING reject"), .reject)
        XCTAssertEqual(StreamLine.parse("AGENTRING revoke"), .revoke)
        XCTAssertEqual(StreamLine.parse("AGENTRING paired"), .paired)

        let secret = PairingSecret.make()
        let pair = StreamLine.pair(host: "9F1C-2B7E", secret: secret)
        XCTAssertEqual(StreamLine.parse(pair), .pair(host: "9f1c-2b7e", secret: secret))
        XCTAssertEqual(StreamLine.parse("AGENTRING pair host=x secret=bad"), .unknown("AGENTRING pair host=x secret=bad"))
    }

    func testSecretShape() {
        let secret = PairingSecret.make()
        XCTAssertEqual(secret.count, 32)
        XCTAssertTrue(secret.allSatisfy(\.isHexDigit))
        XCTAssertTrue(PairingSecret.isValid(secret))
        XCTAssertFalse(PairingSecret.isValid(String(secret.dropLast())))
        XCTAssertNotEqual(secret, PairingSecret.make())
    }

    func testHostTXTTruncation() {
        XCTAssertEqual(HostTXT.name(""), "Mac")
        XCTAssertEqual(HostTXT.name("pengyu 的 MacBook Pro"), "pengyu 的 MacBook Pro")
        let long = String(repeating: "环", count: 50)
        XCTAssertLessThanOrEqual(HostTXT.name(long).utf8.count, 60)
        XCTAssertEqual(HostTXT.name("a\nb"), "a b")
    }

    // MARK: - PairingStore

    private func temporaryStore() -> (PairingStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("agentring-pairing-\(UUID().uuidString)", isDirectory: true)
        let url = directory.appendingPathComponent("rings.json")
        return (PairingStore(fileURL: url), directory)
    }

    func testUpsertVerifyRenameRemoveAndReload() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let secret = PairingSecret.make()
        let record = RingRecord(id: "65123456", name: "我的灯环", secret: secret)
        try store.upsert(record)

        XCTAssertTrue(store.verify(id: "65123456", secret: secret))
        XCTAssertTrue(store.verify(id: "65123456", secret: secret.uppercased()))
        XCTAssertFalse(store.verify(id: "65123456", secret: PairingSecret.make()))
        XCTAssertNil(store.ring(id: "deadbeef"))

        try store.rename(id: "65123456", name: "书桌")
        XCTAssertEqual(store.ring(id: "65123456")?.name, "书桌")

        let reloaded = PairingStore(fileURL: store.url)
        XCTAssertEqual(reloaded.allRings().count, 1)
        XCTAssertEqual(reloaded.ring(id: "65123456")?.secret, secret)
        XCTAssertTrue(reloaded.verify(id: "65123456", secret: secret))

        try store.remove(id: "65123456")
        XCTAssertFalse(store.hasRing(id: "65123456"))
        XCTAssertEqual(PairingStore(fileURL: store.url).allRings().count, 0)
    }

    func testMarkSeenUpdatesGeometryAndAddress() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let record = RingRecord(id: "65123456", name: "灯环", secret: PairingSecret.make())
        try store.upsert(record)

        store.markSeen(id: "65123456", ip: "192.168.20.229", pixels: 60, shape: "strip")
        let reloaded = PairingStore(fileURL: store.url)
        let updated = reloaded.ring(id: "65123456")
        XCTAssertEqual(updated?.pixels, 60)
        XCTAssertEqual(updated?.shape, "strip")
        XCTAssertEqual(updated?.lastIp, "192.168.20.229")
        XCTAssertNotNil(updated?.lastSeen)
    }

    func testRevokedLifecycle() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date()
        try store.addRevoked(id: "A1B2C3D4", now: now, retention: 3600)
        XCTAssertTrue(store.isRevoked(id: "a1b2c3d4", now: now))
        XCTAssertFalse(store.isRevoked(id: "a1b2c3d4", now: now.addingTimeInterval(3601)))
        XCTAssertFalse(store.isRevoked(id: "deadbeef", now: now))

        try store.purgeExpiredRevoked(now: now.addingTimeInterval(3601))
        XCTAssertFalse(store.isRevoked(id: "a1b2c3d4", now: now))
    }

    func testPairingClearsRevokedEntry() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try store.addRevoked(id: "65123456")
        XCTAssertTrue(store.isRevoked(id: "65123456"))
        try store.upsert(RingRecord(id: "65123456", name: "灯环", secret: PairingSecret.make()))
        XCTAssertFalse(store.isRevoked(id: "65123456"))
    }

    func testSecretLookupFindsRecordUnderAnotherID() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let home = PairingSecret.make()
        let office = PairingSecret.make()
        try store.upsert(RingRecord(id: "8ec13de8", name: "家里", secret: home))
        try store.upsert(RingRecord(id: "11223344", name: "办公室", secret: office))

        XCTAssertEqual(store.ring(matchingSecret: home)?.name, "家里")
        XCTAssertEqual(store.ring(matchingSecret: home.uppercased())?.id, "8ec13de8")
        XCTAssertNil(store.ring(matchingSecret: PairingSecret.make()))
    }

    func testRekeyKeepsNameAndPairedAt() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let secret = PairingSecret.make()
        try store.upsert(RingRecord(id: "8ec13de8", name: "书桌灯环", secret: secret))
        let before = try XCTUnwrap(store.ring(id: "8ec13de8"))

        let moved = try store.rekey(id: "8EC13DE8", to: "C18E1234")
        XCTAssertEqual(moved?.id, "c18e1234")
        XCTAssertEqual(moved?.name, "书桌灯环")
        XCTAssertEqual(moved?.pairedAt, before.pairedAt)
        XCTAssertNil(store.ring(id: "8ec13de8"))

        let reloaded = PairingStore(fileURL: store.url)
        XCTAssertEqual(reloaded.allRings().count, 1)
        XCTAssertEqual(reloaded.ring(id: "c18e1234")?.secret, secret)
    }

    func testRekeyReplacesExistingIDAndClearsRevoked() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let secret = PairingSecret.make()
        try store.upsert(RingRecord(id: "8ec13de8", name: "我给它起的名字", secret: secret))
        try store.addRevoked(id: "c18e1234")

        let moved = try store.rekey(id: "8ec13de8", to: "c18e1234")
        XCTAssertEqual(moved?.name, "我给它起的名字")
        XCTAssertEqual(store.allRings().count, 1)
        XCTAssertFalse(store.isRevoked(id: "c18e1234"))
    }

    func testRekeyUnknownReturnsNil() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertNil(try store.rekey(id: "deadbeef", to: "c18e1234"))
        XCTAssertNil(try store.rekey(id: "8ec13de8", to: "8ec13de8"))
    }

    func testHostIdentityPersists() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("agentring-identity-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent(HostIdentity.fileName)

        let first = try HostIdentity.loadOrCreate(at: url)
        let second = try HostIdentity.loadOrCreate(at: url)
        XCTAssertEqual(first, second)
        XCTAssertNotNil(UUID(uuidString: first))
        XCTAssertEqual(first, first.lowercased())
    }
}
