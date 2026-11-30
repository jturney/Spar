import SparProtocol
import Testing

@Suite struct FrameHeaderTests {
    @Test func headerConstantsMatchTheSpec() {
        #expect(FrameHeader.magic == [0x55, 0x49])
        #expect(FrameHeader.protocolVersion == 4)
        #expect(FrameHeader.supportedVersions == 2...4)
        #expect(FrameHeader.byteCount == 8)
    }
}
