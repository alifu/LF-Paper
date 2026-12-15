//
//  HTMLPreviewPage.swift
//  LF-Paper
//

import Foundation

/// What is put around a user's HTML so previewing it can't run code or reach the network.
/// Two layers: a Content-Security-Policy inside the page, and WebKit rules that block web traffic before
/// the page can ask for it. Scripts are also switched off in the web view itself.
nonisolated enum HTMLPreviewPage {
    /// Only images and styles from the workspace folder (through the app's own scheme) or inline in the page.
    /// No scripts, frames, fonts, forms, `<base>` or web addresses of any kind.
    static let contentSecurityPolicy = [
        "default-src 'none'",
        "img-src \(PreviewAssets.scheme): data:",
        "style-src \(PreviewAssets.scheme): 'unsafe-inline'",
        "font-src \(PreviewAssets.scheme): data:",
        "frame-src 'none'",
        "form-action 'none'",
        "base-uri 'none'",
    ].joined(separator: "; ")

    /// WebKit content rules (JSON) that block every request to the network. One rule per scheme: WebKit's
    /// rule compiler has no `|` in its patterns.
    static let networkBlockRules: String = {
        let rules = ["http", "https", "ws", "wss", "ftp"].map {
            #"{"trigger": {"url-filter": "^\#($0)://"}, "action": {"type": "block"}}"#
        }
        return "[" + rules.joined(separator: ",") + "]"
    }()

    private static let leadingDoctype = #"^[\s\u{FEFF}]*<!doctype[^>]*>"#

    /// `html` with the policy first, after its doctype if it has one (a doctype that isn't first puts the
    /// page in quirks mode). The page's own policy, if any, comes after ours and can only narrow it.
    static func secured(_ html: String) -> String {
        let meta = "<meta http-equiv=\"Content-Security-Policy\" content=\"\(contentSecurityPolicy)\">"
        guard let doctype = html.range(of: leadingDoctype, options: [.regularExpression, .caseInsensitive]) else {
            return meta + html
        }
        var secured = html
        secured.insert(contentsOf: meta, at: doctype.upperBound)
        return secured
    }
}
