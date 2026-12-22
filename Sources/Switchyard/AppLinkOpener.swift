import AppKit
import RouterCore

/// Hands links to the desktop apps they belong to (see `LinkApp`).
@MainActor
enum AppLinkOpener {
    static func applicationURL(for app: LinkApp) -> URL? {
        app.bundleIdentifiers.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
    }

    static var installed: [LinkApp] { LinkApp.allCases.filter { applicationURL(for: $0) != nil } }

    static func icon(for app: LinkApp) -> NSImage? {
        applicationURL(for: app).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    /// Throws when the app is missing or macOS can't open it, so the caller can use a browser.
    static func open(_ match: LinkApp.Match) async throws {
        guard let application = applicationURL(for: match.app) else { throw CocoaError(.fileNoSuchFile) }
        _ = try await NSWorkspace.shared.open([match.url], withApplicationAt: application, configuration: .activating(true))
    }
}
