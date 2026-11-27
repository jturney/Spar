#if !os(WASI)
    import Crypto
    import Foundation
    import Testing

    @testable import SparBundleSigning

    struct BundleSignatureTests {
        /// A bundle with a manifest and a helper in a folder, freshly made.
        private func makeBundle() throws -> URL {
            let bundle = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-bundle-\(UUID().uuidString)", isDirectory: true)
                .appendingPathComponent("stamps.sparextension", isDirectory: true)
            try FileManager.default.createDirectory(
                at: bundle.appendingPathComponent("bin"), withIntermediateDirectories: true)
            try Data(#"{"id":"stamps"}"#.utf8).write(
                to: bundle.appendingPathComponent("manifest.json"))
            try Data([0x7F, 0x45, 0x4C, 0x46]).write(
                to: bundle.appendingPathComponent("bin/Stamps"))
            return bundle
        }

        @Test func aSignedBundleIsTrustedByItsPublishersKey() throws {
            let bundle = try makeBundle()
            defer { try? FileManager.default.removeItem(at: bundle.deletingLastPathComponent()) }
            let key = Curve25519.Signing.PrivateKey()
            let signature = try BundleSigning.sign(bundle, with: key)
            #expect(signature.files.keys.sorted() == ["bin/Stamps", "manifest.json"])
            #expect(BundleSigning.problem(with: bundle, publicKey: key.publicKey) == nil)
        }

        @Test func eachWayABundleCanFailSaysWhy() throws {
            let bundle = try makeBundle()
            defer { try? FileManager.default.removeItem(at: bundle.deletingLastPathComponent()) }
            let key = Curve25519.Signing.PrivateKey()
            #expect(
                BundleSigning.problem(with: bundle, publicKey: key.publicKey)
                    == "isn't signed: it has no signature.json")
            _ = try BundleSigning.sign(bundle, with: key)
            #expect(
                BundleSigning.problem(
                    with: bundle, publicKey: Curve25519.Signing.PrivateKey().publicKey)
                    == "isn't signed by this app's publisher")

            let manifest = bundle.appendingPathComponent("manifest.json")
            try Data(#"{"id":"other"}"#.utf8).write(to: manifest)
            #expect(
                BundleSigning.problem(with: bundle, publicKey: key.publicKey)
                    == "has an invalid signature: manifest.json changed after it was signed")
            _ = try BundleSigning.sign(bundle, with: key)

            try Data("x".utf8).write(to: bundle.appendingPathComponent("bin/extra.dll"))
            #expect(
                BundleSigning.problem(with: bundle, publicKey: key.publicKey)
                    == "has an invalid signature: bin/extra.dll was added after it was signed")
            try FileManager.default.removeItem(at: bundle.appendingPathComponent("bin/extra.dll"))

            try FileManager.default.removeItem(at: bundle.appendingPathComponent("bin/Stamps"))
            #expect(
                BundleSigning.problem(with: bundle, publicKey: key.publicKey)
                    == "has an invalid signature: bin/Stamps was removed after it was signed")
        }

        @Test func aSignatureThatClaimsOtherFilesFailsItsOwnCheck() throws {
            // Editing the list to match a changed file breaks the signature over the list.
            let bundle = try makeBundle()
            defer { try? FileManager.default.removeItem(at: bundle.deletingLastPathComponent()) }
            let key = Curve25519.Signing.PrivateKey()
            var signature = try BundleSigning.sign(bundle, with: key)
            try Data("changed".utf8).write(to: bundle.appendingPathComponent("bin/Stamps"))
            signature.files["bin/Stamps"] = try BundleSigning.hashes(of: bundle)["bin/Stamps"]
            try JSONEncoder().encode(signature).write(
                to: bundle.appendingPathComponent(BundleSignature.fileName))
            #expect(
                BundleSigning.problem(with: bundle, publicKey: key.publicKey)
                    == "isn't signed by this app's publisher")
        }

        #if !os(Windows)
            @Test func aLinkInABundleIsRefused() throws {
                let bundle = try makeBundle()
                defer {
                    try? FileManager.default.removeItem(at: bundle.deletingLastPathComponent())
                }
                try FileManager.default.createSymbolicLink(
                    atPath: bundle.appendingPathComponent("bin/link").path,
                    withDestinationPath: "/etc")
                #expect(throws: BundleSigningError.notARegularFile("bin/link")) {
                    try BundleSigning.hashes(of: bundle)
                }
            }
        #endif

        @Test func keysRoundTripAsBase64Text() throws {
            let key = Curve25519.Signing.PrivateKey()
            let text = key.rawRepresentation.base64EncodedString()
            #expect(
                try BundleSigning.privateKey(base64: text + "\n").rawRepresentation
                    == key.rawRepresentation)
            let publicText = key.publicKey.rawRepresentation.base64EncodedString()
            #expect(
                try BundleSigning.publicKey(base64: publicText).rawRepresentation
                    == key.publicKey.rawRepresentation)
            #expect(throws: BundleSigningError.invalidKey) {
                try BundleSigning.publicKey(base64: "nope")
            }
        }
    }
#endif
