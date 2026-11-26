import Foundation
import Testing

@testable import SparProtocol

/// Checks the shared fixtures in `Tests/ProtocolFixtures/` against the codec.
///
/// Run with `SPAR_REGENERATE_FIXTURES=1` to rewrite them after an intended change, then review
/// the diff: the renderer's tests read the same files.
@Suite struct FixtureTests {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("ProtocolFixtures")

    static let regenerating = ProcessInfo.processInfo.environment["SPAR_REGENERATE_FIXTURES"] == "1"

    func url(_ name: String, _ ext: String) -> URL {
        Self.directory.appendingPathComponent(name).appendingPathExtension(ext)
    }

    @Test(arguments: FixtureCase.all)
    func fixtureMatchesTheCodec(_ fixture: FixtureCase) throws {
        if Self.regenerating {
            try Data(fixture.bytes).write(to: url(fixture.name, "bin"))
            try Data(fixture.json.utf8).write(to: url(fixture.name, "json"))
        }

        let bytes = try [UInt8](Data(contentsOf: url(fixture.name, "bin")))
        let json = try String(decoding: Data(contentsOf: url(fixture.name, "json")), as: UTF8.self)
        #expect(bytes == fixture.bytes, "\(fixture.name).bin is stale")
        #expect(json == fixture.json, "\(fixture.name).json is stale")

        switch fixture.expected {
        case .ops(let ops):
            #expect(try PatchFrame(decoding: bytes).ops == ops)
        case .error(let error):
            #expect(decodingError(bytes) == error)
        }
    }

    @Test func everyErrorCodeHasAFixture() {
        let covered = Set(
            FixtureCase.all.compactMap { fixture -> ProtocolError.Code? in
                if case .error(let error) = fixture.expected { return error.code }
                return nil
            })
        #expect(covered == Set(ProtocolError.Code.allCases))
    }

    @Test func everyOpHasAFixture() {
        let opcodes = Set(
            FixtureCase.valid.flatMap { $0.bytes.dropFirst(8).isEmpty ? [] : opcodes(in: $0) })
        #expect(opcodes == Set((0x01...0x0F).map { UInt8($0) }))
    }

    @Test func directoryHoldsNoStaleFixtures() throws {
        let expected = Set(FixtureCase.all.flatMap { ["\($0.name).bin", "\($0.name).json"] })
        let present = try Set(
            FileManager.default.contentsOfDirectory(atPath: Self.directory.path)
                .filter { $0.hasSuffix(".bin") || $0.hasSuffix(".json") })
        #expect(
            present.subtracting(expected).isEmpty,
            "unexpected files: \(present.subtracting(expected))")
    }

    private func opcodes(in fixture: FixtureCase) -> [UInt8] {
        guard case .ops(let ops) = fixture.expected else { return [] }
        return ops.compactMap { op in
            (try? PatchFrame(ops: [op]).encoded())?.dropFirst(8).first
        }
    }
}
