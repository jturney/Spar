import SparProtocol
import Testing

@Suite struct FrameHeaderTests {
    @Test func headerConstantsMatchTheSpec() {
        #expect(FrameHeader.magic == [0x55, 0x49])
        #expect(FrameHeader.protocolVersion == 6)
        #expect(FrameHeader.supportedVersions == 2...6)
        #expect(FrameHeader.byteCount == 8)
    }
}
