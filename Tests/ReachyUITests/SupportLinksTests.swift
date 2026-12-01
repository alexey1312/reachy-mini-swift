import Foundation
@testable import ReachyUI
import Testing

@Suite("Help and support links")
struct SupportLinksTests {
    @Test("every link is an https address with a host")
    func everyLinkIsHTTPS() {
        for url in SupportLinks.all {
            #expect(url.scheme == "https", "\(url)")
            #expect(url.host()?.isEmpty == false, "\(url)")
        }
    }

    @Test("no link is listed twice")
    func linksAreDistinct() {
        #expect(Set(SupportLinks.all).count == SupportLinks.all.count)
    }

    @Test("the app's own pages are this site, and the robot's are Pollen's")
    func ownersStayApart() {
        let own = [SupportLinks.supportPage, SupportLinks.privacy]
        #expect(own.allSatisfy { $0.host() == "alexey1312.github.io" })
        #expect(SupportLinks.issues.host() == "github.com")
        #expect(SupportLinks.issues.path().hasPrefix("/alexey1312/reachy-mini-swift"))
        let pollen = [SupportLinks.troubleshooting, SupportLinks.documentation]
        #expect(pollen.allSatisfy { $0.host() == "huggingface.co" })
    }

    @Test("the support and privacy pages are pages the site builds")
    func sitePagesExist() {
        let docs = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "docs")
        for url in [SupportLinks.supportPage, SupportLinks.privacy] {
            let page = url.deletingPathExtension().lastPathComponent
            let source = docs.appending(path: "\(page).md")
            #expect(FileManager.default.fileExists(atPath: source.path()), "\(source.path())")
        }
    }
}
