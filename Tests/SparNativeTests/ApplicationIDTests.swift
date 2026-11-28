#if !os(WASI)
    import Testing

    @testable import SparNative

    /// The identifier a Linux desktop matches an app's windows to its desktop entry and icon by.
    @Suite struct ApplicationIDTests {
        @Test func aFlatpakIsKnownByTheIdentifierItWasPackagedWith() {
            let environment = ["FLATPAK_ID": "dev.spar.examples.Workspace"]
            #expect(
                ApplicationID.forApp(named: "Workspace", environment: environment)
                    == "dev.spar.examples.Workspace")
            #expect(ApplicationID.isPackaged(environment: environment))
        }

        @Test func anAppRunFromItsBuildIsKnownByOneMadeFromItsName() {
            #expect(
                ApplicationID.forApp(named: "Field Stations", environment: [:])
                    == "dev.spar.app.FieldStations")
            #expect(
                ApplicationID.forApp(named: "Atlas", environment: ["FLATPAK_ID": ""])
                    == "dev.spar.app.Atlas")
            #expect(!ApplicationID.isPackaged(environment: [:]))
        }
    }
#endif
