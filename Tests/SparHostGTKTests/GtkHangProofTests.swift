#if os(Linux)
    import CGtk
    import Foundation
    import Testing

    @MainActor
    struct GtkHangProofTests {
        @Test func hangProof() {
            gtk_init()
            sleep(1000)
        }
    }
#endif
