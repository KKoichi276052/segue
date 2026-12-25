import Testing
@testable import SegueCore

/// Which app-folder changes the app catalog reads the folders again for.
@Suite struct AppFoldersTests {
    let roots = ["/Applications", "/Users/me/Applications"]

    func affects(_ directory: String) -> Bool { AppFolders.affectsCatalog(directory, roots: roots) }

    @Test func anAppAddedOrRemovedInAWatchedFolder() {
        // FSEvents names the folder that changed, with a trailing slash.
        #expect(affects("/Applications/"))
        #expect(affects("/Users/me/Applications/"))
    }

    @Test func anAppInAFolderOfApps() {
        #expect(affects("/Applications/Utilities/"))
        #expect(affects("/Users/me/Applications/Chrome Apps.localized/"))
    }

    @Test func anAppsInfoPlistAsItIsCopiedIn() {
        #expect(affects("/Applications/Rex Beta.app/"))
        #expect(affects("/Applications/Rex Beta.app/Contents/"))
        #expect(affects("/Users/me/Applications/Chrome Apps.localized/YouTube Music.app/Contents/"))
    }

    @Test func notChangesDeeperInABundle() {
        #expect(!affects("/Applications/Google Chrome.app/Contents/Frameworks/"))
        #expect(!affects("/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/"))
        #expect(!affects("/Applications/Utilities/Some.app/Contents/Resources/"))
    }

    @Test func notFoldersTwoLevelsDownOrElsewhere() {
        #expect(!affects("/Applications/Vendor/Plugins/"))
        #expect(!affects("/Users/me/Documents/"))
        #expect(!affects("/ApplicationsOld/"))
    }
}
