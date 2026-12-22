import Foundation

/// A desktop app that can open its own service's links ("Zoom meetings in Zoom"). Turned on per
/// app in Settings; off, the links are routed to a browser like any other.
///
/// This is a fixed list, separate from rules: which links an app understands, and in what form,
/// is a fact about the app. Patterns are deliberately narrow. Anything an app might not open
/// (settings pages, sign-ins, webinars) stays in the browser.
public enum LinkApp: String, CaseIterable, Codable, Sendable, Identifiable {
    case zoom
    case figma
    case teams
    case linear
    case spotify
    case music
    case podcasts

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .zoom: "Zoom"
        case .figma: "Figma"
        case .teams: "Microsoft Teams"
        case .linear: "Linear"
        case .spotify: "Spotify"
        case .music: "Apple Music"
        case .podcasts: "Apple Podcasts"
        }
    }

    /// Newest first: Teams has had two.
    public var bundleIdentifiers: [String] {
        switch self {
        case .zoom: ["us.zoom.xos"]
        case .figma: ["com.figma.Desktop"]
        case .teams: ["com.microsoft.teams2", "com.microsoft.teams"]
        case .linear: ["com.linear"]
        case .spotify: ["com.spotify.client"]
        case .music: ["com.apple.Music"]
        case .podcasts: ["com.apple.podcasts"]
        }
    }

    public struct Match: Equatable, Sendable {
        public let app: LinkApp
        /// What to hand the app: its own link format, or the web link when it takes those.
        public let url: URL
        /// The web link itself, out of any redirect it came wrapped in.
        public let link: URL
    }

    /// The app a web link belongs to, if any (whether or not it's installed or turned on).
    public static func match(_ url: URL) -> Match? {
        let link = unwrapped(url)
        for app in allCases {
            if let appURL = app.appURL(for: link) { return Match(app: app, url: appURL, link: link) }
        }
        return nil
    }

    /// The link inside a redirect: Google's (links copied from Calendar or Gmail), Outlook's Safe
    /// Links, and Slack's. Anything else is returned as it is.
    static func unwrapped(_ url: URL) -> URL {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased() else { return url }
        let names: [String]
        if ["google.com", "www.google.com"].contains(host), components.path == "/url" {
            names = ["q", "url"]
        } else if host.hasSuffix(".safelinks.protection.outlook.com") || (host == "slack-redir.net" && components.path == "/link") {
            names = ["url"]
        } else {
            return url
        }
        let target = names.lazy.compactMap { name in components.queryItems?.first { $0.name == name }?.value }.first
        return target.flatMap(URL.init(string:)) ?? url
    }

    /// The link in the form this app opens, or nil if it isn't one of its links.
    func appURL(for url: URL) -> URL? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased() else { return nil }
        let path = components.path.split(separator: "/").map(String.init)

        switch self {
        case .zoom:
            // acme.zoom.us/j/123?pwd=… → zoomus://acme.zoom.us/join?action=join&confno=123&pwd=…,
            // which is what Zoom's own join page sends on a Mac (zoommtg:// is its Windows form).
            guard host == "zoom.us" || host.hasSuffix(".zoom.us"),
                  path.count == 2, path[0] == "j", path[1].allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            let query = components.percentEncodedQueryItems ?? []
            // A registrant's personal link carries a token only the web page knows how to use.
            guard !query.contains(where: { $0.name == "tk" }) else { return nil }
            var items = [URLQueryItem(name: "action", value: "join"), URLQueryItem(name: "confno", value: path[1])]
            if let password = query.first(where: { $0.name == "pwd" }) { items.append(password) }
            components.scheme = "zoomus"
            components.path = "/join"
            components.percentEncodedQueryItems = items
            components.fragment = nil
            return components.url

        case .figma:
            guard host == "figma.com" || host == "www.figma.com", path.count >= 2,
                  ["file", "design", "board", "slides"].contains(path[0]) else { return nil }
            return url

        case .teams:
            // Microsoft documents msteams:// for exactly these.
            guard host == "teams.microsoft.com", path.count >= 2, path[0] == "l" else { return nil }
            components.scheme = "msteams"
            return components.url

        case .linear:
            // linear.app/acme/issue/ENG-1, not linear.app/pricing.
            guard host == "linear.app", path.count >= 3,
                  ["issue", "project", "initiative", "document", "view", "team"].contains(path[1]) else { return nil }
            components.scheme = "linear"
            return components.url

        case .spotify:
            // open.spotify.com/intl-de/album/ID?si=… → spotify:album:ID
            guard host == "open.spotify.com" else { return nil }
            let parts = path.first?.hasPrefix("intl-") == true ? Array(path.dropFirst()) : path
            guard parts.count == 2, ["track", "album", "artist", "playlist", "episode", "show"].contains(parts[0]),
                  parts[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
            return URL(string: "spotify:\(parts[0]):\(parts[1])")

        case .music:
            // music.apple.com/us/album/name/123
            guard host == "music.apple.com", path.count >= 3,
                  ["album", "artist", "playlist", "song", "music-video", "station"].contains(path[1]) else { return nil }
            return url

        case .podcasts:
            guard host == "podcasts.apple.com", path.count >= 3, path[1] == "podcast" else { return nil }
            return url
        }
    }
}

/// Keeps a link from bouncing between Switchyard and an app. Switchyard is the default browser,
/// so an app's own "open in browser" comes straight back here; that one belongs in a browser.
public struct AppLinkGuard: Sendable {
    public static let window: TimeInterval = 10
    private var handedOver: [URL: Date] = [:]

    public init() {}

    /// False when the link came from the app itself, or was handed over moments ago (the sender
    /// isn't always known).
    public func allows(_ match: LinkApp.Match, from sourceBundleID: String?, now: Date = Date()) -> Bool {
        if let sourceBundleID, match.app.bundleIdentifiers.contains(where: { $0.caseInsensitiveCompare(sourceBundleID) == .orderedSame }) {
            return false
        }
        return handedOver[match.link].map { now.timeIntervalSince($0) >= Self.window } ?? true
    }

    public mutating func recordHandover(of match: LinkApp.Match, now: Date = Date()) {
        handedOver = handedOver.filter { now.timeIntervalSince($0.value) < Self.window }
        handedOver[match.link] = now
    }
}

/// "Open Zoom links in the Zoom app?": offered once per app, after one of its links was routed to
/// a browser while the app is installed.
public enum AppLinkSuggestion {
    /// - Parameter candidates: installed apps that aren't turned on and haven't been declined.
    public static func suggest(records: [RoutingRecord], candidates: Set<LinkApp>) -> LinkApp? {
        guard !candidates.isEmpty else { return nil }
        return records.lazy
            .compactMap { LinkApp.match($0.url)?.app }
            .first(where: candidates.contains)
    }
}
