//
//  HTMLPreviewPageTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

/// What is put around a user's HTML so previewing it can't run code or reach the network.
struct HTMLPreviewPageTests {
    private var meta: String { "<meta http-equiv=\"Content-Security-Policy\" content=\"\(HTMLPreviewPage.contentSecurityPolicy)\">" }

    @Test func thePolicyAllowsNothingButLocalImagesAndStyles() {
        let policy = HTMLPreviewPage.contentSecurityPolicy

        #expect(policy.contains("default-src 'none'"))
        #expect(policy.contains("img-src \(PreviewAssets.scheme): data:"))
        #expect(policy.contains("style-src \(PreviewAssets.scheme): 'unsafe-inline'"))
        #expect(policy.contains("base-uri 'none'"))
        #expect(policy.contains("form-action 'none'"))
        #expect(policy.contains("frame-src 'none'"))
        #expect(!policy.contains("http"), "no web address is allowed anywhere")
        #expect(!policy.contains("script-src"), "scripts fall under default-src 'none'")
    }

    @Test func thePolicyComesFirstWhenThereIsNoDoctype() {
        #expect(HTMLPreviewPage.secured("<p>hi</p>") == meta + "<p>hi</p>")
    }

    @Test(arguments: ["<!doctype html>", "<!DOCTYPE html>", "  \n<!DocType HTML PUBLIC \"-//W3C//DTD HTML 4.01//EN\">", "\u{FEFF}<!doctype html>"])
    func theDoctypeStaysFirstSoThePageIsNotRenderedInQuirksMode(doctype: String) {
        #expect(HTMLPreviewPage.secured(doctype + "<html><body>x</body></html>") == doctype + meta + "<html><body>x</body></html>")
    }

    @Test func aDoctypeLaterInTheTextIsNotTreatedAsTheStart() {
        let html = "<p>a</p><!doctype html><p>b</p>"

        #expect(HTMLPreviewPage.secured(html) == meta + html)
    }

    @Test func theUsersOwnPolicyCanOnlyMakeItStricter() {
        // Two policies both apply; the page's own comes after ours and is added to it, never replacing it.
        let html = "<head><meta http-equiv=\"Content-Security-Policy\" content=\"default-src *\"></head>"

        let secured = HTMLPreviewPage.secured(html)

        #expect(secured.hasPrefix(meta))
        #expect(secured.hasSuffix(html))
    }

    @Test func theRulesBlockEveryWayOfReachingTheNetwork() throws {
        let data = try #require(HTMLPreviewPage.networkBlockRules.data(using: .utf8))
        let rules = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])

        #expect(rules.allSatisfy { ($0["action"] as? [String: String])?["type"] == "block" })
        let filters = rules.compactMap { ($0["trigger"] as? [String: Any])?["url-filter"] as? String }
        for address in ["http://example.com/a.png", "https://example.com/a.css", "ws://example.com/", "wss://example.com/", "ftp://example.com/f"] {
            #expect(filters.contains { address.range(of: $0, options: .regularExpression) != nil }, "\(address) is blocked")
        }
        for local in ["\(PreviewAssets.scheme)://local/folder/a.png", "data:image/png;base64,AAAA"] {
            #expect(!filters.contains { local.range(of: $0, options: .regularExpression) != nil }, "\(local) is not")
        }
    }
}
