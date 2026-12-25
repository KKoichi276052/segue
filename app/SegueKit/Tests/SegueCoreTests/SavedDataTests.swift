import Foundation
import Testing
@testable import SegueCore

/// What Segue writes to disk, by key: SECURITY.md promises no titles, tabs or searches here.
@Suite struct SavedDataTests {
    func keys(_ value: some Encodable) throws -> Set<String> {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        return Set(try #require(object as? [String: Any]).keys)
    }

    @Test func launchHistoryKeepsOnlyACountAndADatePerApp() throws {
        var history = LaunchHistory()
        history.record("com.apple.Safari", at: Date(timeIntervalSince1970: 0))
        #expect(try keys(history) == ["entries"])
        #expect(Array(history.entries.keys) == ["com.apple.Safari"])
        #expect(try keys(#require(history.entries["com.apple.Safari"])) == ["count", "last"])
    }

    @Test func aStashedWindowKeepsOnlyNumbers() throws {
        #expect(try keys(StashedWindow(windowID: 1, pid: 2, shown: true)) == ["windowID", "pid", "shown"])
    }

    @Test func browserTabsCantBeEncoded() {
        #expect(!((RecentTabs.self as Any) is any Encodable.Type))
        #expect(!((BrowserTabs.Tab.self as Any) is any Encodable.Type))
        #expect((LaunchHistory.self as Any) is any Encodable.Type, "the check itself works")
    }
}
