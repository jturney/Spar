// spar-sign: signs extension bundles for apps off Apple's platforms, where the host checks a
// Spar bundle signature (docs/extensions.md).
//
//   spar-sign keys <folder>                    makes a key pair, unless there is one; prints the public key
//   spar-sign sign <bundle> <private-key>      writes the bundle's signature.json
//   spar-sign verify <bundle> <public-key>     checks it, as the host does
//
// The private key is base64 in a file, kept out of the repository; the public key is base64 text.

#if !os(WASI)
    import Crypto
    import Foundation
    import SparBundleSigning

    func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("spar-sign: \(message)\n".utf8))
        exit(1)
    }

    func read(_ path: String) -> String {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            fail("\(path) can't be read")
        }
        return text
    }

    let arguments = Array(CommandLine.arguments.dropFirst())
    switch arguments.first {
    case "keys" where arguments.count == 2:
        let folder = URL(fileURLWithPath: arguments[1], isDirectory: true)
        let privateFile = folder.appendingPathComponent("ed25519-private.key")
        let key: Curve25519.Signing.PrivateKey
        if FileManager.default.fileExists(atPath: privateFile.path) {
            do {
                key = try BundleSigning.privateKey(base64: read(privateFile.path))
            } catch {
                fail("\(privateFile.path): \(error)")
            }
        } else {
            key = Curve25519.Signing.PrivateKey()
            do {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true)
                try Data(key.rawRepresentation.base64EncodedString().utf8).write(
                    to: privateFile, options: .atomic)
                #if !os(Windows)
                    // Only its owner reads the private key.
                    try FileManager.default.setAttributes(
                        [.posixPermissions: 0o600], ofItemAtPath: privateFile.path)
                #endif
            } catch {
                fail("couldn't write \(privateFile.path): \(error)")
            }
        }
        print(key.publicKey.rawRepresentation.base64EncodedString())
    case "sign" where arguments.count == 3:
        let bundle = URL(fileURLWithPath: arguments[1], isDirectory: true)
        do {
            let key = try BundleSigning.privateKey(base64: read(arguments[2]))
            let signature = try BundleSigning.sign(bundle, with: key)
            print("signed \(bundle.lastPathComponent): \(signature.files.count) files")
        } catch {
            fail("couldn't sign \(bundle.path): \(error)")
        }
    case "verify" where arguments.count == 3:
        let bundle = URL(fileURLWithPath: arguments[1], isDirectory: true)
        let key: Curve25519.Signing.PublicKey
        do {
            key = try BundleSigning.publicKey(base64: arguments[2])
        } catch {
            fail("the public key: \(error)")
        }
        if let problem = BundleSigning.problem(with: bundle, publicKey: key) {
            fail("\(bundle.lastPathComponent) \(problem)")
        }
        print("\(bundle.lastPathComponent) is signed by this key")
    default:
        fail(
            "usage: spar-sign keys <folder> | sign <bundle> <private-key> | verify <bundle> <public-key>"
        )
    }
#else
    print("spar-sign signs desktop extension bundles; it doesn't run in WebAssembly")
#endif
