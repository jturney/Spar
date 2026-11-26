// Sparkle update feeds for packaged apps, with Ed25519 keys kept in files rather than the
// keychain. See docs/packaging.md.
//
//   swift scripts/updates.swift keys <directory>
//       Makes a key pair: <directory>/ed25519-private.key (base64), and prints the public key
//       for `package-macos.sh --ed-key`. Keep the private key secret; it signs every update.
//   swift scripts/updates.swift appcast <App.app> <base URL> <private key file> <output dir>
//       Zips the app as <output dir>/<App>-<version>.zip, signs it, and writes
//       <output dir>/appcast.xml offering it, with the archive at <base URL>/<zip name>.
//   swift scripts/updates.swift verify <output dir> <public key>
//       Checks the appcast's signature against its archive, as Sparkle does before installing.

import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("updates: \(message)\n".utf8))
    exit(1)
}

func run(_ tool: String, _ arguments: [String]) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    do {
        try process.run()
    } catch {
        fail("\(tool) didn't run: \(error)")
    }
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { fail("\(tool) failed") }
}

func privateKey(_ path: String) -> Curve25519.Signing.PrivateKey {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8),
        let data = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
        let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data)
    else { fail("\(path) isn't a private key from `updates.swift keys`") }
    return key
}

/// An attribute's value in the appcast's first enclosure.
func attribute(_ name: String, in xml: String) -> String? {
    guard let range = xml.range(of: "\(name)=\"") else { return nil }
    let rest = xml[range.upperBound...]
    return rest.firstIndex(of: "\"").map { String(rest[..<$0]) }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "keys" where arguments.count == 2:
    let directory = URL(fileURLWithPath: arguments[1])
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let file = directory.appendingPathComponent("ed25519-private.key")
    if FileManager.default.fileExists(atPath: file.path) {
        fail("\(file.path) exists; not replacing a key that may have signed updates")
    }
    let key = Curve25519.Signing.PrivateKey()
    try Data(key.rawRepresentation.base64EncodedString().utf8).write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    print(key.publicKey.rawRepresentation.base64EncodedString())

case "appcast" where arguments.count == 5:
    let app = URL(fileURLWithPath: arguments[1])
    let base = arguments[2].hasSuffix("/") ? String(arguments[2].dropLast()) : arguments[2]
    let key = privateKey(arguments[3])
    let output = URL(fileURLWithPath: arguments[4])
    guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
        let name = info["CFBundleName"] as? String,
        let version = info["CFBundleShortVersionString"] as? String,
        let build = info["CFBundleVersion"] as? String
    else { fail("\(app.path) has no Info.plist with a name and version") }
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let product = app.deletingPathExtension().lastPathComponent
    let archive = output.appendingPathComponent("\(product)-\(version).zip")
    try? FileManager.default.removeItem(at: archive)
    // ditto keeps the bundle's signature and symlinks intact, as Sparkle expects.
    run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", app.path, archive.path])
    let bytes = try Data(contentsOf: archive)
    let signature = try key.signature(for: bytes).base64EncodedString()
    let date = Date().formatted(.dateTime.locale(Locale(identifier: "en_US_POSIX")))
    let appcast = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <title>\(name)</title>
            <item>
              <title>\(name) \(version)</title>
              <pubDate>\(date)</pubDate>
              <sparkle:version>\(build)</sparkle:version>
              <sparkle:shortVersionString>\(version)</sparkle:shortVersionString>
              <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
              <enclosure url="\(base)/\(archive.lastPathComponent)" length="\(bytes.count)" type="application/octet-stream" sparkle:edSignature="\(signature)"/>
            </item>
          </channel>
        </rss>

        """
    try Data(appcast.utf8).write(to: output.appendingPathComponent("appcast.xml"))
    print("updates: \(output.path)/appcast.xml offers \(name) \(version) (build \(build))")

case "verify" where arguments.count == 3:
    let output = URL(fileURLWithPath: arguments[1])
    guard
        let xml = try? String(
            contentsOf: output.appendingPathComponent("appcast.xml"), encoding: .utf8),
        let url = attribute("url", in: xml),
        let signatureText = attribute("sparkle:edSignature", in: xml),
        let length = attribute("length", in: xml).flatMap(Int.init),
        let signature = Data(base64Encoded: signatureText),
        let publicData = Data(base64Encoded: arguments[2]),
        let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: publicData)
    else {
        fail("no appcast with a signed enclosure in \(output.path), or the public key isn't valid")
    }
    let archive = output.appendingPathComponent(URL(string: url)?.lastPathComponent ?? "")
    guard let bytes = try? Data(contentsOf: archive), bytes.count == length else {
        fail("the archive \(archive.lastPathComponent) is missing or isn't \(length) bytes")
    }
    guard publicKey.isValidSignature(signature, for: bytes) else {
        fail("the archive's signature doesn't match the public key")
    }
    print("updates: \(archive.lastPathComponent) is signed by the key")

default:
    fail(
        "usage: updates.swift keys <dir> | appcast <App.app> <base URL> <key file> <dir> | verify <dir> <public key>"
    )
}
