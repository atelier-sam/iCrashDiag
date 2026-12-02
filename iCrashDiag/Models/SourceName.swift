import Foundation

/// A source of the reference table, as the technician reads it: a site's name and its link.
///
/// The table writes a source as a URL, sometimes followed by a note in parentheses
/// ("https://… (unplug test: …)"), sometimes through the Wayback Machine. The name is the site
/// the page belongs to, never "web.archive.org".
struct SourceName: Equatable, Sendable {
    let name: String
    let url: URL

    static func parse(_ source: String) -> SourceName? {
        guard let token = source.split(whereSeparator: \.isWhitespace).first,
              let url = URL(string: String(token)), let host = url.host?.lowercased(),
              url.scheme == "https" || url.scheme == "http" else { return nil }
        return SourceName(name: name(forHost: host, path: url.path), url: url)
    }

    /// "web.archive.org/web/2025…/https://repair.wiki/…" names repair.wiki.
    static func name(forHost host: String, path: String) -> String {
        if host == "web.archive.org",
           let range = path.range(of: #"https?:/{1,2}[^/]+"#, options: .regularExpression) {
            let inner = path[range].replacingOccurrences(of: #"^https?:/{1,2}"#, with: "", options: .regularExpression)
            return name(forHost: inner.lowercased(), path: "")
        }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        switch bare {
        case "ifixit.com", "ts.ifixit.com": return "iFixit"
        case "ipadrehab.com": return "iPad Rehab"
        case "discussions.apple.com", "communities.apple.com": return "Apple Community"
        case "support.apple.com": return "Apple"
        // The subreddit says what kind of thread it is (r/mobilerepair = shops, r/iphone = owners).
        case "reddit.com", "old.reddit.com":
            let parts = path.split(separator: "/")
            if parts.count >= 2, parts[0] == "r" { return "Reddit r/\(parts[1])" }
            return "Reddit"
        default: return bare
        }
    }
}
