import SparProtocol
import Testing

@Suite struct FrameHeaderTests {
    @Test func headerConstantsMatchTheSpec() {
        #expect(FrameHeader.magic == [0x55, 0x49])
        #expect(FrameHeader.protocolVersion == 5)
        #expect(FrameHeader.supportedVersions == 2...5)
        #expect(FrameHeader.byteCount == 8)
    }
}
