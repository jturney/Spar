import SparProtocol
import Testing

@Suite struct FrameHeaderTests {
    @Test func headerConstantsMatchTheSpec() {
        #expect(FrameHeader.magic == [0x55, 0x49])
        #expect(FrameHeader.protocolVersion == 9)
        #expect(FrameHeader.supportedVersions == 2...9)
        #expect(FrameHeader.byteCount == 8)
    }
}
