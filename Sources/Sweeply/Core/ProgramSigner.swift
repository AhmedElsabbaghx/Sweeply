// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Security

/// Who vouches for a program that starts by itself. It reads the signature and nothing else:
/// a known developer is not a promise that the program is safe, and an unknown one is not proof of harm.
enum ProgramSigner: Equatable, Sendable {
    case apple
    case developer(String)
    case unknown
    /// A shell or a script file. Apple signs the shell, which says nothing about the commands it is given.
    case script

    var title: String {
        switch self {
        case .apple: AppLanguage.text("موقّع من Apple", "Signed by Apple")
        case .developer(let name): AppLanguage.text("موقّع من \(AppLanguage.isolated(name))", "Signed by \(name)")
        case .unknown: AppLanguage.text("مطوّره غير معروف", "Unknown developer")
        case .script: AppLanguage.text("بيشغّل أوامر مكتوبة", "Runs a script")
        }
    }

    /// Nil when the file cannot be read, which is different from an unknown developer.
    static func read(_ path: String) -> ProgramSigner? {
        guard path.hasPrefix("/"), let file = FileHandle(forReadingAtPath: path) else { return nil }
        let start = try? file.read(upToCount: 2)
        try? file.close()
        if start == Data("#!".utf8) || interpreters.contains((path as NSString).lastPathComponent.lowercased()) { return .script }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return .unknown }
        if satisfies(code, "anchor apple") { return .apple }
        // A certificate can carry any name, so the name counts only when Apple issued it for distribution.
        let distributed = "anchor apple generic and (certificate leaf[field.1.2.840.113635.100.6.1.13] exists or certificate leaf[field.1.2.840.113635.100.6.1.9] exists)"
        guard satisfies(code, distributed) else { return .unknown }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let certificate = ((info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first,
              let summary = SecCertificateCopySubjectSummary(certificate) as String? else { return .unknown }
        return .developer(name(from: summary))
    }

    /// "Developer ID Application: Google LLC (EQHXZ8M8AV)" is the certificate; "Google LLC" is the developer.
    static func name(from summary: String) -> String {
        guard let prefix = summary.range(of: ": ") else {
            return summary == "Apple Mac OS Application Signing" ? "App Store" : summary
        }
        var name = String(summary[prefix.upperBound...])
        if name.hasSuffix(")"), let team = name.range(of: " (", options: .backwards) { name = String(name[..<team.lowerBound]) }
        return name
    }

    private static let interpreters: Set<String> = ["sh", "bash", "zsh", "dash", "ksh", "csh", "tcsh", "fish", "env", "osascript",
                                                    "python", "python3", "perl", "ruby", "node", "php", "java"]

    /// The bundle's resources are skipped: hashing a whole app would make a list of names slow.
    private static func satisfies(_ code: SecStaticCode, _ text: String) -> Bool {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSDoNotValidateResources), requirement) == errSecSuccess
    }
}
