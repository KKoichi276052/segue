import AppKit
import SwiftUI

/// Settings › About: the version, with a copy for bug reports, and where
/// Segue and its developer are. Links open in the browser; nothing is fetched.
struct AboutView: View {
    var version: String
    @State private var copied = false

    enum Link {
        static let repository = URL(string: "https://github.com/KKoichi276052/segue")!
        static let releases = URL(string: "https://github.com/KKoichi276052/segue/releases")!
        static let newIssue = URL(string: "https://github.com/KKoichi276052/segue/issues/new/choose")!
        static let license = URL(string: "https://github.com/KKoichi276052/segue/blob/main/LICENSE")!
        static let developer = URL(string: "https://x.com/katakatadev")!
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 6) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 72, height: 72)
                        .accessibilityHidden(true)
                    Text(verbatim: "Segue").font(.title2.weight(.semibold))
                    Text(L("A keyboard-driven window manager for macOS."))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Text(L("Version \(version)")).monospacedDigit().textSelection(.enabled)
                        Button(copied ? L("Copied") : L("Copy")) { copy() }
                            .controlSize(.small)
                            .help(L("Copies the version, macOS version and Mac model, for a bug report."))
                    }
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            Section {
                row(L("Source code"), L("GitHub"), Link.repository)
                row(L("Version history"), L("Release Notes"), Link.releases)
                row(L("Bug reports and feature requests"), L("GitHub Issues"), Link.newIssue)
                row(L("Made by"), L("@katakatadev on X"), Link.developer)
            }
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("© 2026 KKoichi276052. Segue is free software under the GNU General Public License v3, and comes with no warranty."))
                        .foregroundStyle(.secondary)
                    SwiftUI.Link(L("License"), destination: Link.license)
                }
                .font(.callout)
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ label: String, _ title: String, _ url: URL) -> some View {
        LabeledContent(label) {
            SwiftUI.Link(destination: url) {
                Label(title, systemImage: "arrow.up.right").labelStyle(TrailingIcon())
            }
            .help(url.absoluteString)
        }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.report(version: version), forType: .string)
        copied = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }

    /// What Copy puts on the clipboard, the three things a bug report asks for:
    /// "Segue 0.1.0 (1) · macOS 26.2 (25C56) · Mac16,1". Not localized, since it goes into an issue.
    static func report(version: String) -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var osText = "macOS \(os.majorVersion).\(os.minorVersion)"
        if os.patchVersion > 0 { osText += ".\(os.patchVersion)" }
        if let build = sysctl("kern.osversion") { osText += " (\(build))" }
        return ["Segue \(version)", osText, sysctl("hw.model")].compactMap(\.self).joined(separator: " · ")
    }

    private static func sysctl(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
    }
}

/// The title, then the icon: a link that leaves Segue, as macOS draws them.
private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.title
            configuration.icon.imageScale(.small)
        }
    }
}
