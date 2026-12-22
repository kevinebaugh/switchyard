import Foundation
import Testing
@testable import RouterCore

@Suite struct AppLinksTests {
    private func url(_ string: String) -> URL { URL(string: string)! }

    @Test(arguments: [
        ("https://zoom.us/j/1234567890", LinkApp.zoom, "zoomus://zoom.us/join?action=join&confno=1234567890"),
        ("https://acme.zoom.us/j/1234567890?pwd=a%2Bb.1&uname=x#success", .zoom, "zoomus://acme.zoom.us/join?action=join&confno=1234567890&pwd=a%2Bb.1"),
        ("https://www.figma.com/design/KEY/Name?node-id=1-2", .figma, "https://www.figma.com/design/KEY/Name?node-id=1-2"),
        ("https://teams.microsoft.com/l/meetup-join/19%3ameeting_x/0?context=%7b%7d", .teams, "msteams://teams.microsoft.com/l/meetup-join/19%3ameeting_x/0?context=%7b%7d"),
        ("https://linear.app/acme/issue/ENG-123/title", .linear, "linear://linear.app/acme/issue/ENG-123/title"),
        ("https://open.spotify.com/album/4aawyAB9vmqN3uQ7FjRGTy?si=abc", .spotify, "spotify:album:4aawyAB9vmqN3uQ7FjRGTy"),
        ("https://open.spotify.com/intl-de/track/6rqhFgbbKwnb9MLmUQDhG6", .spotify, "spotify:track:6rqhFgbbKwnb9MLmUQDhG6"),
        ("https://music.apple.com/us/album/name/123?i=4", .music, "https://music.apple.com/us/album/name/123?i=4"),
        ("https://podcasts.apple.com/us/podcast/name/id123", .podcasts, "https://podcasts.apple.com/us/podcast/name/id123"),
    ])
    func opensInItsApp(link: String, app: LinkApp, expected: String) {
        #expect(LinkApp.match(url(link)) == LinkApp.Match(app: app, url: url(expected), link: url(link)))
    }

    @Test(arguments: [
        "https://zoom.us/pricing", "https://zoom.us/my/kev", "https://zoom.us/w/123?tk=x", "https://zoom.us/s/123",
        "https://zoom.us/j/123?tk=token", "https://zoom.us/j/abc", "https://zoom.us/j/%D9%A1%D9%A2", "https://zoom.us/j/%C2%B2", "https://notzoom.us/j/123", "https://zoom.us.evil.example/j/123",
        "https://www.figma.com/", "https://www.figma.com/settings", "https://www.figma.com/proto/KEY/Name",
        "https://teams.microsoft.com/v2/", "https://linear.app/pricing", "https://linear.app/acme/settings/account",
        "https://open.spotify.com/", "https://open.spotify.com/user/kev", "https://accounts.spotify.com/album/1",
        "https://music.apple.com/us/new", "ftp://zoom.us/j/123", "mailto:someone@zoom.us",
    ])
    func staysInTheBrowser(link: String) {
        #expect(LinkApp.match(url(link)) == nil)
    }

    @Test(arguments: [
        "https://www.google.com/url?q=https://us06web.zoom.us/j/123?pwd%3Dab.1&sa=D&source=calendar&usg=x",
        "https://www.google.com/url?sa=t&url=https%3A%2F%2Fus06web.zoom.us%2Fj%2F123%3Fpwd%3Dab.1",
        "https://nam02.safelinks.protection.outlook.com/?url=https%3A%2F%2Fus06web.zoom.us%2Fj%2F123%3Fpwd%3Dab.1&data=05",
        "https://slack-redir.net/link?url=https%3A%2F%2Fus06web.zoom.us%2Fj%2F123%3Fpwd%3Dab.1",
    ])
    func looksInsideRedirects(wrapped: String) throws {
        let match = try #require(LinkApp.match(url(wrapped)))
        #expect(match.url == url("zoomus://us06web.zoom.us/join?action=join&confno=123&pwd=ab.1"))
        #expect(match.link == url("https://us06web.zoom.us/j/123?pwd=ab.1"))
        // The app sending back the plain link is still recognised.
        var loop = AppLinkGuard()
        loop.recordHandover(of: match)
        #expect(!loop.allows(try #require(LinkApp.match(match.link)), from: nil))
    }

    /// Links come from anywhere, so odd ones must never crash.
    @Test(arguments: ["https://zoom.us/j/123?pwd=%zz", "https://zoom.us/j/123?pwd=%", "https://zoom.us/j/123?pwd=a%20b%26c&pwd",
                      "https://zoom.us/j/123?pwd=%F0%9F%98%80", "https://www.google.com/url?q=https://zoom.us/j/123?pwd%3D%25%F0%9F",
                      "https://www.google.com/url?q=", "https://www.google.com/url?q=%00", "https://teams.microsoft.com/l/%2F%00/x",
                      "https://open.spotify.com/album/%D9%A1", "https://linear.app/a%20b/issue/%25", "https://zoom.us//j//123"])
    func oddLinksDontCrash(link: String) {
        if let url = URL(string: link) { _ = LinkApp.match(url) }
    }

    @Test(arguments: ["https://www.google.com/url?q=https://example.com", "https://www.google.com/search?q=https://zoom.us/j/1",
                      "https://example.com/url?q=https://zoom.us/j/1", "https://www.google.com/url"])
    func otherRedirectsStayInTheBrowser(link: String) {
        #expect(LinkApp.match(url(link)) == nil)
    }

    @Test func anAppsOwnLinksGoToTheBrowser() throws {
        let link = url("https://zoom.us/j/123")
        let match = try #require(LinkApp.match(link))
        let loop = AppLinkGuard()
        #expect(!loop.allows(match, from: "us.zoom.xos"))
        #expect(loop.allows(match, from: "com.tinyspeck.slackmacgap"))
        #expect(loop.allows(match, from: nil))
    }

    @Test func aLinkThatComesStraightBackGoesToTheBrowser() throws {
        let link = url("https://zoom.us/j/123")
        let match = try #require(LinkApp.match(link))
        let other = try #require(LinkApp.match(url("https://zoom.us/j/456")))
        let now = Date()
        var loop = AppLinkGuard()
        loop.recordHandover(of: match, now: now)
        #expect(!loop.allows(match, from: nil, now: now.addingTimeInterval(2)))
        #expect(loop.allows(other, from: nil, now: now.addingTimeInterval(2)))
        #expect(loop.allows(match, from: nil, now: now.addingTimeInterval(AppLinkGuard.window)))
    }

    private func record(_ link: String, _ decision: Decision, to name: String = "Work") -> RoutingRecord {
        RoutingRecord(url: url(link), profileName: name, decision: decision, latencyMilliseconds: 1,
                      sourceApp: SourceApp(bundleID: "com.tinyspeck.slackmacgap", name: "Slack"))
    }

    @Test func offersOnlyCandidates() {
        let records = [record("https://example.com", .asked(remembered: true)), record("https://zoom.us/j/1", .asked(remembered: true))]
        #expect(AppLinkSuggestion.suggest(records: records, candidates: [.zoom, .spotify]) == .zoom)
        #expect(AppLinkSuggestion.suggest(records: records, candidates: [.spotify]) == nil)
        #expect(AppLinkSuggestion.suggest(records: records, candidates: []) == nil)
    }

    @Test func handoversExplainThemselvesAndSuggestNoRule() throws {
        let handover = record("https://zoom.us/j/1", .app(.zoom), to: "Zoom")
        let line = RoutingExplanation.explain(handover) { _ in nil }
        #expect(line.text == "Opened in the app")
        #expect(!line.needsAttention && !line.badges && !handover.decision.needsAttention)
        #expect(AppRuleSuggestion.suggest(records: [handover, handover, handover], hasAppRule: { _ in false }, dismissed: []) == nil)
        let copy = try JSONDecoder().decode(RoutingRecord.self, from: JSONEncoder().encode(handover))
        #expect(copy.decision == .app(.zoom))
    }
}
