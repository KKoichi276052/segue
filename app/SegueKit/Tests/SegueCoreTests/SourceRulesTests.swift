import Foundation
import Testing
@testable import SegueCore

/// Rules about the source itself that no type can hold: which module may touch what, what never
/// leaves memory, and where a doc and the code state the same fact. A failure names the file and
/// the line. To allow a new exception, add it to the rule's list and say why in the pull request.
@Suite struct SourceRulesTests {
    struct Source { var path: String, text: String }

    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../../..").standardizedFileURL
    static let app = ["app/Segue", "app/SegueKit/Sources"]

    static func text(_ path: String) throws -> String {
        try String(contentsOf: root.appending(path: path), encoding: .utf8)
    }

    static func files(in folders: [String] = app, ending suffix: String = ".swift") throws -> [Source] {
        let found = try folders.flatMap { folder in
            try FileManager.default.subpathsOfDirectory(atPath: root.appending(path: folder).path)
                .filter { $0.hasSuffix(suffix) }.sorted().map { Source(path: "\(folder)/\($0)", text: try text("\(folder)/\($0)")) }
        }
        try #require(!found.isEmpty, "no \(suffix) files in \(folders): has the layout changed?")
        return found
    }

    /// The lines of code, comments left out, that match `pattern`, as "path:line: text".
    static func lines(matching pattern: String, in sources: [Source], except allowed: [String] = []) throws -> [String] {
        let regex = try Regex(pattern)
        return sources.filter { source in !allowed.contains { source.path.hasSuffix("/" + $0) } }.flatMap { source in
            source.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().compactMap { index, line in
                let code = line.trimmingCharacters(in: .whitespaces)
                guard !code.hasPrefix("//"), code.contains(regex) else { return nil }
                return "\(source.path):\(index + 1): \(code)"
            }
        }
    }

    // MARK: Modules

    @Test func segueCoreImportsNoMacOSFrameworks() throws {
        let core = try Self.files(in: ["app/SegueKit/Sources/SegueCore"])
        #expect(try Self.lines(matching: #"^(@\w+ )*(public )?import (?!(Foundation|CoreGraphics|Darwin)$)"#, in: core) == [])
    }

    /// A macOS update can break these, so they're resolved, checked at launch and given a
    /// fallback in one place. AppMover looks up Security's app translocation calls.
    @Test func privateCallsAreLookedUpInPrivateAPIOnly() throws {
        #expect(try Self.lines(matching: #"\bdlopen\(|\bdlsym\(|@_silgen_name|"_?(SLS|SLPS|CGS[A-Z]\w+\(|AXUIElement)"#,
                               in: Self.files(), except: ["PrivateAPI.swift", "AppMover.swift"]) == [])
    }

    /// Snapping and moving windows never changes a saved workspace; only saving does.
    @Test func movingWindowsNeverTouchesSavedWorkspaces() throws {
        let movers = try Self.files().filter { $0.path.contains(#/(WindowSnapper|WindowMover|DisplayMover)\.swift$/#) }
        #expect(movers.count == 3)
        #expect(try Self.lines(matching: "WorkspaceStore", in: movers) == [])
    }

    // MARK: Privacy

    /// Sparkle's update check is the only time Segue goes online (README, SECURITY.md).
    @Test func nothingUsesTheNetwork() throws {
        #expect(try Self.lines(matching: #"URLSession|URLRequest|NSURLConnection|NWConnection|CFSocket|CFStream|^import (Network|WebKit|CFNetwork)|/curl\b"#,
                               in: Self.files()) == [])
        #expect(try !Self.text("app/project.yml").contains(#/SUEnableSystemProfiling|SUSendProfileInfo/#))
    }

    @Test func windowImagesAreNeverWrittenToDisk() throws {
        #expect(try Self.lines(matching: "CGImageDestination|NSBitmapImageRep|tiffRepresentation|pngData|jpegData",
                               in: Self.files(), except: ["CommandLineTools.swift"]) == [])
    }

    /// Workspaces, drawers and the launcher's history are the only files: see SavedDataTests for
    /// what's in them, and SECURITY.md before adding one.
    @Test func onlyTheStoresWriteFiles() throws {
        #expect(try Self.lines(matching: #"\.write\(to:|\.write\(toFile:|createFile\(|FileHandle\(forWriting"#, in: Self.files(),
                               except: ["Workspaces.swift", "Stash.swift", "LauncherSearchCatalog.swift"]) == [])
    }

    /// Opening the launcher never shows a permission dialog; Settings › Allow… does.
    @Test func browsersAreAskedForPermissionInOnePlace() throws {
        #expect(try Self.lines(matching: #"permission\(.*ask: true"#, in: Self.files()).count == 1)
    }

    // MARK: Cost and focus

    /// Nothing polls while Segue is hidden: these run only while their own window is open.
    @Test func repeatingTimersBelongToAWindow() throws {
        #expect(try Self.lines(matching: "repeats: true", in: Self.files(),
                               except: ["TourController.swift", "PermissionsWindowController.swift", "GuidedGrant.swift"]) == [])
    }

    /// System Settings stays in front while its switch is found.
    @Test func thePermissionHelperNeverActivatesSegue() throws {
        let helper = try Self.files().filter { $0.path.contains(#/(PermissionHelperPanel|GuidedGrant)\.swift$/#) }
        #expect(helper.count == 2)
        #expect(try Self.lines(matching: #"NSApp\.activate|makeKeyAndOrderFront|\.activate\(ignoringOtherApps|\.makeKey\("#, in: helper) == [])
    }

    // MARK: Text people read

    /// A bare literal in SwiftUI looks in the app's bundle and shows English: use `L("…")`.
    @Test func userFacingTextGoesThroughL() throws {
        #expect(try Self.lines(matching: #"\b(Text|Button|Toggle|Picker|Section|Label|LabeledContent|Menu|TextField|SecureField)\("(\\\([^)]*\)|[^"\\A-Za-z])*[A-Za-z]"#,
                               in: Self.files(), except: ["CommandLineTools.swift"]) == [])
    }

    @Test func everyStringHasJapaneseAndSaysDrawerNotStash() throws {
        struct Catalog: Decodable {
            struct Entry: Decodable { var shouldTranslate: Bool?, localizations: [String: Localization]? }
            struct Localization: Decodable {}
            var strings: [String: Entry]
        }
        for catalog in try Self.files(ending: ".xcstrings") {
            let strings = try JSONDecoder().decode(Catalog.self, from: Data(catalog.text.utf8)).strings
            let missing = strings.filter { $0.value.shouldTranslate != false && $0.value.localizations?["ja"] == nil }.keys.sorted()
            #expect(missing == [], "\(catalog.path) has no Japanese for these")
            #expect(!catalog.text.contains(#/(?i)stash|ストッシュ/#), "\(catalog.path): people see “drawer”; “stash” is for code")
        }
    }

    /// `L("…")` written on the command line isn't added to a catalog, so it would ship in English only.
    @Test func everyPlainLStringIsInItsCatalog() throws {
        for folder in ["app/Segue", "app/SegueKit/Sources/SegueCore", "app/SegueKit/Sources/SegueSystem", "app/SegueKit/Sources/SegueUI"] {
            let catalog = try JSONSerialization.jsonObject(with: Data(Self.text("\(folder)/Localizable.xcstrings").utf8)) as? [String: Any]
            let known = try #require(catalog?["strings"] as? [String: Any]).keys
            for source in try Self.files(in: [folder]) where !source.path.hasSuffix("L10n.swift") {
                for match in source.text.matches(of: #/\bL\("((?:[^"\\]|\\n|\\")*)"\)/#) {
                    let key = match.1.replacing("\\n", with: "\n").replacing("\\\"", with: "\"")
                    #expect(known.contains(String(key)), "\(source.path): L(\"\(match.1)\") isn't in \(folder)/Localizable.xcstrings")
                }
            }
        }
    }

    // MARK: The same fact in two places

    @Test func everySettingIsDocumentedAndEveryDocumentedSettingExists() throws {
        let code = try Self.files().map(\.text).joined()
        var keys = Set(code.matches(of: #/(?:forKey: |disabled\(|Key = )"([A-Z]\w+)"/#).map { String($0.1) })
        keys.subtract(["AppleSymbolicHotKeys"])  // macOS's own
        for part in SnapAction.allCases.map(\.rawValue) { keys.insert("Snap\(part.prefix(1).uppercased() + part.dropFirst())Hotkey") }
        for part in StashEdge.allCases.map(\.rawValue) { keys.insert("Stash\(part.prefix(1).uppercased() + part.dropFirst())Hotkey") }
        keys.formUnion(["DisplayNextHotkey", "DisplayPreviousHotkey", "SUEnableAutomaticChecks"])

        var documented: Set<String> = []
        for doc in ["docs/GUIDE.md", "app/README.md"] {
            for row in try Self.text(doc).split(separator: "\n") where row.hasPrefix("| `") {
                let cell = row.dropFirst().prefix { $0 != "|" }
                documented.formUnion(cell.matches(of: #/`([A-Z]\w+)`/#).map { String($0.1) })
            }
        }
        #expect(keys.subtracting(documented).sorted() == [], "in the code, not in docs/GUIDE.md or app/README.md")
        #expect(documented.subtracting(keys).sorted() == [], "documented, not in the code")
    }

    /// The hands-on checklist quotes what a tester should see; a copy change has to reach it.
    /// A quote is a string from a catalog with its values filled in, a sentence of one, or its start and "…".
    @Test func theChecklistQuotesTextTheAppShows() throws {
        let shown = try Self.files(ending: "Localizable.xcstrings").flatMap { catalog in
            let object = try JSONSerialization.jsonObject(with: Data(catalog.text.utf8)) as? [String: Any]
            return try #require(object?["strings"] as? [String: Any]).keys
        }
        let patterns = try shown.map { key in
            let parts = key.split(separator: #/%(\d+\$)?(@|l*d)/#, omittingEmptySubsequences: false)
            return try Regex(parts.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: ".+"))
        }
        for quote in try Self.text("app/TOUR-CHECKLIST.md").matches(of: #/"([^"\n]{12,})"/#).map({ String($0.1) }) where quote.contains(" ") {
            let sentence = quote.hasSuffix("…") ? String(quote.dropLast()) : quote
            let found = patterns.contains { quote.wholeMatch(of: $0) != nil || "\(quote).".wholeMatch(of: $0) != nil }
                || shown.contains { $0.contains(sentence) }
            #expect(found, "app/TOUR-CHECKLIST.md quotes “\(quote)”, which isn't in a string catalog")
        }
    }

    @Test func docsUseTheAppsBundleID() throws {
        let id = try #require(Self.text("app/project.yml").firstMatch(of: #/PRODUCT_BUNDLE_IDENTIFIER: (\S+)/#)).1
        for doc in ["README.md", "CONTRIBUTING.md", "app/README.md", "docs/GUIDE.md", "docs/RELEASING.md", "app/TOUR-CHECKLIST.md"] {
            for match in try Self.text(doc).matches(of: #/io\.github\.[\w-]+\.[\w-]+/#) {
                #expect(match.0 == id, "\(doc)")
            }
        }
    }

    @Test func everyDocThatIsLinkedOrCitedExists() throws {
        let docs = try Self.files(in: [".github", "app/Segue", "app/scripts", "docs"], ending: ".md")
            + ["README.md", "CONTRIBUTING.md", "SECURITY.md", "app/README.md", "app/TOUR-CHECKLIST.md"].map { Source(path: $0, text: try Self.text($0)) }
        for doc in docs {
            let folder = Self.root.appending(path: doc.path).deletingLastPathComponent()
            for link in doc.text.matches(of: #/\]\((?!https?:|#|mailto:)([^)#\s]+)/#) {
                #expect(FileManager.default.fileExists(atPath: folder.appending(path: String(link.1)).path), "\(doc.path) links to \(link.1)")
            }
        }
        for source in try Self.files() + Self.files(in: ["app/scripts"], ending: ".sh") + Self.files(in: [".github"], ending: ".yml") {
            for cited in source.text.matches(of: #/\b(docs|app)/[\w/-]+\.md\b/#) {
                #expect(FileManager.default.fileExists(atPath: Self.root.appending(path: String(cited.0)).path), "\(source.path) cites \(cited.0)")
            }
        }
    }

    /// The DMG's arrow is drawn between the icons that dmg-settings.py places.
    @Test func theDMGBackgroundMatchesItsIconPlaces() throws {
        let drawn = try #require(Self.text("app/scripts/dmg-background.swift")
            .firstMatch(of: #/appX: CGFloat = (\d+), applicationsX: CGFloat = (\d+), iconY: CGFloat = (\d+)/#))
        let placed = try #require(Self.text("app/scripts/dmg-settings.py")
            .firstMatch(of: #/app_name: \((\d+), (\d+)\), "Applications": \((\d+), (\d+)\)/#))
        #expect([drawn.1, drawn.3, drawn.2, drawn.3] == [placed.1, placed.2, placed.3, placed.4])
    }
}
