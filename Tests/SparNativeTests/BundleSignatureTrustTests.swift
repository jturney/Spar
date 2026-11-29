import Crypto
import Foundation
import SparBundleSigning
import Testing

@testable import SparNative

/// For finding the products folder the tests were built into.
private final class Marker {}

/// Off Apple's platforms, an extension bundle is flat and sealed with the publisher's key; here
/// with the real Stamps helper, which `swift build` builds beside the tests.
@MainActor
@Suite(.serialized)
struct BundleSignatureTrustTests {
    private static var products: URL {
        #if canImport(Darwin)
            Bundle(for: Marker.self).bundleURL.deletingLastPathComponent()
        #else
            URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        #endif
    }

    #if os(Windows)
        private static let helperName = "Stamps.exe"
    #else
        private static let helperName = "Stamps"
    #endif

    /// A folder holding a flat, signed copy of the Stamps extension.
    private func install(signedWith key: Curve25519.Signing.PrivateKey) throws -> (URL, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("spar-flat-extensions-\(UUID().uuidString)", isDirectory: true)
        let bundle = directory.appendingPathComponent("stamps.sparextension", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let helper = Self.products.appendingPathComponent(Self.helperName)
        try #require(
            FileManager.default.fileExists(atPath: helper.path),
            "Stamps isn't built next to the tests: swift build")
        try FileManager.default.copyItem(
            at: helper, to: bundle.appendingPathComponent(Self.helperName))
        try Data(
            #"{"id":"stamps","protocol":[3,3],"elements":["card"],"executable":"\#(Self.helperName)"}"#
                .utf8
        ).write(to: bundle.appendingPathComponent("manifest.json"))
        _ = try BundleSigning.sign(bundle, with: key)
        return (directory, bundle)
    }

    private func extensions(_ directory: URL, trusting key: Curve25519.Signing.PublicKey) throws
        -> DesktopExtensions
    {
        let publicKey = try BundlePublicKey(base64: key.rawRepresentation.base64EncodedString())
        return DesktopExtensions(
            directories: [directory], trust: BundleSignatureTrust(key: publicKey), layout: .flat,
            report: { _, _ in })
    }

    @Test func aBundleSealedWithThePublishersKeyLaunches() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let (directory, _) = try install(signedWith: key)
        defer { try? FileManager.default.removeItem(at: directory) }
        let extensions = try extensions(directory, trusting: key.publicKey)
        let result = await extensions.start("stamps")
        guard case .success(let info) = result else {
            Issue.record("Stamps didn't start: \(result)")
            return
        }
        #expect(info.contains(#""id":"stamps""#))
        #expect(extensions.launchCount == 1)
        #expect(extensions.helperProcessID("stamps") != nil, "the helper is running")
    }

    @Test func anotherPublishersOrAChangedBundleIsRefusedBeforeItRuns() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let (directory, bundle) = try install(signedWith: key)
        defer { try? FileManager.default.removeItem(at: directory) }

        let other = try extensions(directory, trusting: Curve25519.Signing.PrivateKey().publicKey)
        #expect(
            await other.start("stamps")
                == .failure(.refused(#"extension "stamps" isn't signed by this app's publisher"#)))
        #expect(other.launchCount == 0)

        let handle = try FileHandle(forWritingTo: bundle.appendingPathComponent(Self.helperName))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([0]))
        try handle.close()
        let changed = try extensions(directory, trusting: key.publicKey)
        #expect(
            await changed.start("stamps")
                == .failure(
                    .refused(
                        #"extension "stamps" has an invalid signature: \#(Self.helperName) changed after it was signed"#
                    )))
        #expect(changed.launchCount == 0)
    }

    @Test func anAppFindsItsExtensionsAndKeyBesideItAndInTheUsersData() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("spar-app-\(UUID().uuidString)", isDirectory: true)
        let bin = folder.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let executable = bin.appendingPathComponent("Atlas")

        let keyless = DesktopExtensions.forThisApp(
            named: "Atlas", executable: executable,
            environment: ["HOME": "/home/ada", "LOCALAPPDATA": "C:\\Users\\Ada\\AppData\\Local"],
            report: { _, _ in })
        #expect(
            keyless.trust.problem(with: folder, name: "extension \"stamps\"")
                == "extension \"stamps\" can't be checked: this app has no publisher key beside it (extensions.pub), so it can't check extensions"
        )
        #if os(Windows)
            #expect(keyless.directories.map(\.lastPathComponent) == ["Extensions", "Extensions"])
        #else
            #expect(
                keyless.directories.map(\.path) == [
                    folder.appendingPathComponent("lib/Atlas/extensions").path,
                    "/home/ada/.local/share/Atlas/extensions",
                ])
        #endif

        let key = Curve25519.Signing.PrivateKey()
        try Data(key.publicKey.rawRepresentation.base64EncodedString().utf8).write(
            to: bin.appendingPathComponent(DesktopExtensions.publicKeyFile))
        let keyed = DesktopExtensions.forThisApp(
            named: "Atlas", executable: executable, environment: [:], report: { _, _ in })
        #expect(keyed.trust is BundleSignatureTrust)
    }
}
