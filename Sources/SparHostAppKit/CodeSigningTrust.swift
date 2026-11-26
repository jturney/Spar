// Which extensions a macOS app runs: those whose bundles are signed by the app's own team.

#if os(macOS)
    import Foundation
    import Security
    import SparNative
    import SparRuntime

    /// Trusts an extension bundle whose code signature meets a requirement: by default, signed by
    /// the app's own team. An app that isn't signed by a team can't check, so it runs none.
    package struct CodeSigningTrust: ExtensionTrust {
        /// The code requirement every bundle must meet, or `nil` when the app can't check one.
        let requirement: String?
        /// Why bundles can't be checked, when ``requirement`` is `nil`.
        let noRequirementReason: String

        package init(requirement: String?, noRequirementReason: String) {
            self.requirement = requirement
            self.noRequirementReason = noRequirementReason
        }

        /// Why an extension bundle's signature doesn't meet the requirement, or `nil` when it
        /// does. The check covers the helper's code and every file in the bundle.
        package func problem(with bundle: URL, name: String) -> String? {
            guard let requirement else {
                return "\(name) can't be checked: \(noRequirementReason)"
            }
            var code: SecStaticCode?
            var status = SecStaticCodeCreateWithPath(bundle as CFURL, [], &code)
            guard status == errSecSuccess, let code else {
                return "\(name) can't be read (OSStatus \(status))"
            }
            var compiled: SecRequirement?
            status = SecRequirementCreateWithString(requirement as CFString, [], &compiled)
            guard status == errSecSuccess, let compiled else {
                return "this app's signing requirement isn't valid (OSStatus \(status))"
            }
            status = SecStaticCodeCheckValidity(
                code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate),
                compiled)
            switch status {
            case errSecSuccess:
                return nil
            case errSecCSUnsigned:
                return "\(name) isn't signed"
            case errSecCSReqFailed:
                return "\(name) isn't signed by this app's team"
            // Changed code, or a sealed file such as the manifest changed, added or removed.
            case errSecCSSignatureFailed, errSecCSSignatureInvalid, errSecCSBadResource,
                errSecCSResourcesNotSealed, errSecCSResourcesInvalid, errSecCSResourcesNotFound:
                return "\(name) has an invalid signature: it changed after it was signed"
            default:
                return "\(name) failed its signature check (OSStatus \(status))"
            }
        }

        /// The team that signed this process, or `nil` when it isn't signed by one.
        package static func teamOfThisProcess() -> String? {
            var code: SecCode?
            guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
            var staticCode: SecStaticCode?
            guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode
            else { return nil }
            var information: CFDictionary?
            guard
                SecCodeCopySigningInformation(
                    staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
                    == errSecSuccess,
                let values = information as? [String: Any]
            else { return nil }
            return values[kSecCodeInfoTeamIdentifier as String] as? String
        }
    }

    extension DesktopExtensions {
        /// Extensions checked by their code signature against `requirement`.
        package convenience init(
            directories: [URL], requirement: String?, noRequirementReason: String,
            report: @escaping @MainActor (RendererConnection.Level, String) -> Void
        ) {
            self.init(
                directories: directories,
                trust: CodeSigningTrust(
                    requirement: requirement, noRequirementReason: noRequirementReason),
                report: report)
        }

        /// The team that signed this process, or `nil` when it isn't signed by one.
        package static func teamOfThisProcess() -> String? {
            CodeSigningTrust.teamOfThisProcess()
        }
    }
#endif
