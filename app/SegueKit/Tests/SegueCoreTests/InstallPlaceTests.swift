import Testing
@testable import SegueCore

/// Whether Segue offers to move itself into Applications at launch.
@Suite struct InstallPlaceTests {
    let home = "/Users/me"

    func plan(_ origin: InstallPlace.Origin, admin: Bool = true) -> InstallPlace.Plan? {
        InstallPlace.plan(for: origin, home: home, canWriteSystemApplications: admin)
    }

    @Test func notWhenAlreadyInAnApplicationsFolder() {
        #expect(plan(.init(path: "/Applications/Segue.app")) == nil)
        #expect(plan(.init(path: "/Applications/Utilities/Segue.app")) == nil)
        #expect(plan(.init(path: "/Users/me/Applications/Segue.app")) == nil)
    }

    @Test func fromTheDiskImageItCopiesAndEjects() {
        let origin = InstallPlace.Origin(path: "/Volumes/Segue/Segue.app", translocated: true, diskImage: "/Volumes/Segue")
        #expect(plan(origin) == .init(destination: "/Applications/Segue.app", ejects: "/Volumes/Segue", trashes: nil,
                                      offersDontAsk: false))
    }

    @Test func fromDownloadsItMovesTheOriginalToTheTrash() {
        let origin = InstallPlace.Origin(path: "/Users/me/Downloads/Segue.app", translocated: true)
        #expect(plan(origin) == .init(destination: "/Applications/Segue.app", ejects: nil,
                                      trashes: "/Users/me/Downloads/Segue.app", offersDontAsk: false))
    }

    @Test func aTranslocatedCopyWhoseOriginalIsUnknownIsCopiedAndLeftAlone() {
        let origin = InstallPlace.Origin(path: "/private/var/folders/x/AppTranslocation/ABC/d/Segue.app",
                                         translocated: true, pathKnown: false)
        #expect(plan(origin) == .init(destination: "/Applications/Segue.app", ejects: nil, trashes: nil, offersDontAsk: false))
    }

    @Test func anywhereElseItCanStaySoDontAskIsOffered() {
        let origin = InstallPlace.Origin(path: "/Users/me/Tools/Segue.app")
        #expect(plan(origin)?.offersDontAsk == true)
    }

    @Test func withoutAdminItGoesToTheHomeApplicationsFolder() {
        let origin = InstallPlace.Origin(path: "/Volumes/Segue/Segue.app", diskImage: "/Volumes/Segue")
        #expect(plan(origin, admin: false)?.destination == "/Users/me/Applications/Segue.app")
    }

    @Test func aFolderNamedLikeApplicationsIsNotOne() {
        #expect(plan(.init(path: "/ApplicationsOld/Segue.app")) != nil)
        #expect(plan(.init(path: "/Applications")) != nil)
    }

    @Test func keepsTheAppsName() {
        #expect(plan(.init(path: "/Users/me/Desktop/Segue Beta.app"))?.destination == "/Applications/Segue Beta.app")
    }
}
