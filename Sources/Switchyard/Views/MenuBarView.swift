import AppKit
import RouterCore
import SwiftUI

struct MenuBarView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case recent = "Recent"
        case rules = "Rules"
        case profiles = "Profiles"
        case settings = "Settings"

        var id: String { rawValue }
    }

    @EnvironmentObject private var router: Router
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var navigation = MenuNavigation.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(nsImage: MenuBarGlyph.image)
                    .foregroundStyle(.secondary)
                Text("Switchyard")
                    .font(.headline)
                if AppEnvironment.isRehearsal {
                    Text("REHEARSAL")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.orange.opacity(0.2), in: Capsule())
                        .foregroundStyle(.orange)
                }
                Spacer()
                Picker("Switchyard sections", selection: $navigation.tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 300)
            }
            .padding(12)

            Divider()

            if !settings.onboardingCompleted {
                Button {
                    OnboardingWindow.shared.show()
                } label: {
                    HStack {
                        Image(systemName: "sparkles")
                        Text("Finish setting up Switchyard")
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .background(Color.accentColor.opacity(0.08))
                Divider()
            }

            Group {
                switch navigation.tab {
                case .recent: RecentView()
                case .rules: RulesView()
                case .profiles: ProfilesView()
                case .settings: SettingsView()
                }
            }
            .frame(height: 470)

            Divider()

            HStack {
                Text(router.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: 460)
        .onAppear { router.menuOpened() }
    }
}

// MARK: - Shared bits

private struct ProfilesOverrideKey: EnvironmentKey {
    static let defaultValue: [BrowserProfile]? = nil
}

extension EnvironmentValues {
    /// Stand-in profiles (with their colors) for snapshots; nil means Dia's real profiles.
    var profilesOverride: [BrowserProfile]? {
        get { self[ProfilesOverrideKey.self] }
        set { self[ProfilesOverrideKey.self] = newValue }
    }
}

struct ProfileChip: View {
    @EnvironmentObject private var monitor: ProfilesMonitor
    @Environment(\.profilesOverride) private var profilesOverride
    @Environment(\.colorScheme) private var colorScheme
    let name: String

    static let palette: [Color] = [.blue, .orange, .purple, .green, .pink, .teal, .indigo, .brown]

    static func color(_ rgb: ProfileColor.RGB) -> Color {
        Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    /// The browser's profile color (0xAARRGGBB).
    static func color(argb: UInt32) -> Color {
        Color(
            .sRGB,
            red: Double((argb >> 16) & 0xFF) / 255,
            green: Double((argb >> 8) & 0xFF) / 255,
            blue: Double(argb & 0xFF) / 255
        )
    }

    var body: some View {
        let profiles = profilesOverride ?? monitor.profiles
        let index = profiles.firstIndex { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        let argb = index.flatMap { profiles[$0].colorARGB }
        let tint = argb.map(Self.color(argb:)) ?? index.map { Self.palette[$0 % Self.palette.count] } ?? .gray
        // The browser's own color can be a pale pastel (Chrome themes); adjust it for the text.
        let text = argb.map { Self.color(ProfileColor.readableText(argb: $0, dark: colorScheme == .dark)) } ?? tint
        Text(name)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            // In light mode, tint from the (possibly darkened) text color so pale profiles
            // still get a visible pill; it's the same color as before for saturated ones.
            .background(colorScheme == .dark ? tint.opacity(0.28) : text.opacity(0.18), in: Capsule())
            .foregroundStyle(text)
            .opacity(index == nil ? 0.6 : 1)
            .accessibilityLabel("Profile: \(name)")
    }
}

extension RoutingRecord {
    var displayURL: String {
        let host = url.host ?? url.absoluteString
        let path = url.path == "/" ? "" : url.path
        return host + path
    }
}

/// Where a link handed to a desktop app went: its icon and name.
struct AppChip: View {
    let app: LinkApp

    var body: some View {
        HStack(spacing: 4) {
            if let icon = AppLinkOpener.icon(for: app) {
                Image(nsImage: icon).resizable().frame(width: 14, height: 14)
            }
            Text(app.displayName)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(.quaternary, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("App: \(app.displayName)")
    }
}

// MARK: - Recent

struct RecentView: View {
    @EnvironmentObject private var history: HistoryStore
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var profiles: ProfilesMonitor
    @ObservedObject private var support = SupportReminder.shared

    var body: some View {
        if history.records.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "link")
                    .font(.largeTitle)
                    .foregroundStyle(.tertiary)
                Text("No links routed yet")
                    .font(.headline)
                Text("Make Switchyard your default browser in Settings, then click a link anywhere.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if support.isShowingCard {
                        SupportCard()
                        Divider()
                    }
                    if router.jevTrustOffer {
                        SuggestionBanner(
                            symbol: "sparkles",
                            title: "Jev has matched your last \(JevTrust.streakForOffer) picks.",
                            detail: "Let it open links it's confident about without asking? Unsure ones still ask, and you can change this in Settings.",
                            accept: "Let Jev Decide", accepted: { router.setJevDecides(true) },
                            dismissed: router.dismissJevTrustOffer
                        )
                        Divider()
                    }
                    if let suggestion = router.domainSuggestion {
                        SuggestionBanner(
                            symbol: "arrow.triangle.merge",
                            title: "Send all of \(suggestion.domain) to \(profiles.label(for: suggestion.destination))?",
                            detail: "You've sent several of its sites there. One rule can cover the rest, including new ones.",
                            accept: "Always", accepted: router.acceptDomainSuggestion,
                            dismissed: router.dismissDomainSuggestion
                        )
                        Divider()
                    }
                    if let app = router.appLinkSuggestion {
                        SuggestionBanner(
                            symbol: "macwindow",
                            title: "Open \(app.displayName) links in the \(app.displayName) app?",
                            detail: "They'll skip the browser, ahead of any rule. You can change this in Settings.",
                            accept: "Open in App", accepted: { router.setOpensInApp(app, true) },
                            dismissed: { router.setOpensInApp(app, false) }
                        )
                        Divider()
                    }
                    if let suggestion = router.appRuleSuggestion {
                        AppRuleSuggestionBanner(suggestion: suggestion)
                        Divider()
                    }
                    ForEach(history.records) { record in
                        RecentRow(record: record)
                        Divider()
                    }
                }
            }
        }
    }
}

struct RecentRow: View {
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var profiles: ProfilesMonitor
    @EnvironmentObject private var rules: RuleStore
    let record: RoutingRecord

    private var currentProfile: String { record.finalProfileName }

    /// The desktop app it was handed to, if it was.
    private var app: LinkApp? {
        if case let .app(app) = record.decision { app } else { nil }
    }

    /// "Slack · 4 min ago · 0.6 ms"
    private var meta: String {
        let age = record.date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
        return ([record.sourceApp, age, record.latencyLabel] as [String?]).compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(record.displayURL)
                    .lineLimit(1)
                    .truncationMode(.middle)
                let why = RoutingExplanation.explain(record, rule: rules.rule(id:))
                HStack(spacing: 4) {
                    if why.needsAttention {
                        Image(systemName: "exclamationmark.triangle.fill").imageScale(.small)
                    } else if record.isAwaitingCatchUp {
                        Image(systemName: "wifi.slash").imageScale(.small)
                            .accessibilityLabel("Opened without Jev")
                    }
                    Text(why.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.caption)
                .foregroundStyle(why.needsAttention ? Color.orange : Color.secondary)
                Text(meta)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                if let error = record.openError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            if record.correctedTo != nil {
                Text(record.profileName)
                    .font(.caption)
                    .strikethrough()
                    .foregroundStyle(.tertiary)
                Image(systemName: "arrow.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            if record.correctedTo == nil, let suggestion = record.catchUp, suggestion.suggestsMove(from: record.profileName) {
                Button("Move to \(suggestion.profileName)") {
                    Task {
                        await router.correct(recordID: record.id, to: suggestion.profileName,
                                             key: router.suggestedCorrectionKey(for: record))
                    }
                }
                .controlSize(.small)
                .help("Re-open it in \(suggestion.profileName) and remember")
            }
            if let app, record.correctedTo == nil {
                AppChip(app: app)
            } else {
                ProfileChip(name: currentProfile)
            }
            Menu {
                correctionMenu
            } label: {
                Image(systemName: "arrow.uturn.right.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Should have opened somewhere else?")
            .accessibilityLabel("Should have opened somewhere else")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .contextMenu { correctionMenu }
    }

    /// "Always: <scope>" for each rule this link could save, sending it to `profile`.
    private func ruleButtons(_ options: [RuleKey], suggested: RuleKey?, to profile: String) -> some View {
        ForEach(options, id: \.self) { key in
            Button("Always: \(key.label)\(key == suggested ? "  (suggested)" : "")") {
                Task { await router.correct(recordID: record.id, to: profile, key: key) }
            }
        }
    }

    @ViewBuilder private var correctionMenu: some View {
        if let app { appMenu(app) } else { profileMenu }
        Button("Copy URL") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(record.url.absoluteString, forType: .string)
        }
    }

    /// Apps come ahead of rules, so a rule saved here would never apply: offer a one-time
    /// browser open, and the switch itself.
    @ViewBuilder private func appMenu(_ app: LinkApp) -> some View {
        Section("Open in a browser instead…") {
            ForEach(profiles.names, id: \.self) { name in
                Button(name) { Task { await router.correct(recordID: record.id, to: name, key: nil) } }
            }
        }
        if router.opensInApp(app) {
            Button("Stop Opening \(app.displayName) Links in the App") { router.setOpensInApp(app, false) }
        }
        Divider()
        Button("Open again in \(currentProfile)") {
            Task { await router.openAgain(recordID: record.id) }
        }
    }

    @ViewBuilder private var profileMenu: some View {
        let urlOptions = LinkFeatures(url: record.url)?.correctionOptions ?? []
        let options = urlOptions + (record.source.map { [RuleKey.app($0)] } ?? [])
        let suggested = router.suggestedCorrectionKey(for: record)

        Section("Should have opened in…") {
            ForEach(profiles.names.filter { $0 != currentProfile }, id: \.self) { name in
                Menu(name) {
                    ruleButtons(options, suggested: suggested, to: name)
                    Divider()
                    Button("Just this once") {
                        Task { await router.correct(recordID: record.id, to: name, key: nil) }
                    }
                }
            }
        }
        Menu("\(currentProfile) was right: remember") {
            ruleButtons(options, suggested: suggested, to: currentProfile)
        }
        Divider()
        Button("Open again in \(currentProfile)") {
            Task { await router.openAgain(recordID: record.id) }
        }
        Button("Edit What Each Profile Is For…") { MenuNavigation.shared.tab = .profiles }
    }
}

/// A suggestion at the top of Recent: an app rule, a domain rule, or letting Jev decide. Text
/// gets the full width; the buttons sit on their own row, as on the support card.
struct SuggestionBanner: View {
    let symbol: String
    let title: String
    let detail: String
    let accept: String
    let accepted: () -> Void
    let dismissed: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(.yellow)
                .frame(width: 18)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout.weight(.medium))
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Spacer()
                    Button("Not now", action: dismissed)
                        .controlSize(.small)
                    Button(accept, action: accepted)
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.yellow.opacity(0.08))
    }
}

struct AppRuleSuggestionBanner: View {
    @EnvironmentObject private var router: Router
    let suggestion: AppRuleSuggestion.Suggestion

    var body: some View {
        SuggestionBanner(
            symbol: "lightbulb",
            title: "Your last \(AppRuleSuggestion.streak) links from \(suggestion.source.name) opened in \(suggestion.profileName).",
            detail: "Always open links from \(suggestion.source.name) there? Rules you've made or corrected still win.",
            accept: "Always", accepted: router.acceptSuggestion, dismissed: router.dismissSuggestion
        )
    }
}

/// The occasional, one-time support reminder (see `SupportReminder`).
struct SupportCard: View {
    @ObservedObject private var support = SupportReminder.shared

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "heart.fill")
                .foregroundStyle(.pink)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(support.routedSummary)
                        .font(.callout.weight(.medium))
                    Text("It's free and open source. If it saves you from wrong-profile tabs, support it once, pay what you want, and these reminders stop.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Label {
                    Text(SupportReminder.climateNote).foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "leaf.fill").foregroundStyle(.green)
                }
                .font(.caption2)
                HStack(spacing: 8) {
                    Link("Paid but still seeing this?", destination: SupportReminder.paidButStillSeeingURL)
                        .font(.caption)
                    Spacer()
                    Button("Not now") { support.notNow() }
                        .controlSize(.small)
                    Button("Support…") { support.openCheckout() }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.accentColor.opacity(0.06))
    }
}

// MARK: - Rules

struct RulesView: View {
    @EnvironmentObject private var rules: RuleStore
    @EnvironmentObject private var usage: RuleUsageStore
    @EnvironmentObject private var profiles: ProfilesMonitor
    @EnvironmentObject private var settings: AppSettings

    @State private var query = ""
    @State private var profileFilter: String?
    @State private var newProfile = ""

    var body: some View {
        let live = rules.browserRules
        let rows = RuleListing.arrange(rules: live, usage: usage.usage, query: query, profile: profileFilter,
                                       destinationName: { profiles.label(for: $0.destination) })
        let addCandidate = RuleListing.addCandidate(for: query, existing: live)
        let counts = Dictionary(grouping: live, by: { profiles.label(for: $0.destination).lowercased() }).mapValues(\.count)

        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search, or type a site to add a rule", text: $query)
                        .textFieldStyle(.plain)
                        .onSubmit { if let addCandidate { add(addCandidate) } }
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .accessibilityLabel("Clear search")
                            .buttonStyle(.borderless)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        filterChip(nil, label: "All", count: live.count)
                        ForEach(profiles.names, id: \.self) { name in
                            filterChip(name, label: name, count: counts[name.lowercased()] ?? 0)
                        }
                    }
                }
            }
            .padding(10)
            .onAppear { if newProfile.isEmpty { newProfile = profileFilter ?? profiles.names.first ?? "" } }

            Divider()

            if let reason = rules.readOnlyReason {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "lock.fill").foregroundStyle(.orange)
                    Text(reason).font(.caption).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.1))
                Divider()
            }

            if let candidate = addCandidate {
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle.fill").foregroundStyle(Color.accentColor)
                    Text(candidate.label)
                        .font(.system(.callout, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                    Picker("", selection: $newProfile) {
                        ForEach(profiles.names, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Spacer()
                    Button("Add") { add(candidate) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(rules.isReadOnly)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.accentColor.opacity(0.06))
                Divider()
            }

            if rows.isEmpty {
                Text(emptyMessage(hasCandidate: addCandidate != nil))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(32)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { row in
                            RuleRow(row: row)
                            Divider().padding(.leading, 12)
                        }
                    }
                }
            }

            Divider()
            HStack {
                Text(footer(shown: rows.count, total: live.count))
                if let error = rules.lastError {
                    Text(error).foregroundStyle(.red).lineLimit(1)
                }
                Spacer()
                Button("Show File") {
                    NSWorkspace.shared.activateFileViewerSelecting([rules.fileURL])
                }
                .controlSize(.small)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    private func footer(shown: Int, total count: Int) -> String {
        let total = "\(count) \(count == 1 ? "rule" : "rules")"
        let prefix = shown == count ? total : "\(shown) of \(total)"
        return "\(prefix) · synced with \(settings.rulesLocation.label)"
    }

    private func emptyMessage(hasCandidate: Bool) -> String {
        if rules.browserRules.isEmpty {
            return "No rules yet. Jev creates them as you click links, and corrections from Recent save them too."
        }
        if hasCandidate { return "No rule for that yet. Add it above." }
        return query.isEmpty ? "No rules for \(profileFilter ?? "this profile") yet." : "No rules match “\(query)”."
    }

    private func filterChip(_ profile: String?, label: String, count: Int) -> some View {
        let selected = profileFilter == profile
        return Button {
            profileFilter = profile
            if let profile { newProfile = profile }
        } label: {
            HStack(spacing: 4) {
                Text(label)
                Text("\(count)").foregroundStyle(.secondary)
            }
            .font(.caption.weight(selected ? .semibold : .regular))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(selected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func add(_ key: RuleKey) {
        guard !newProfile.isEmpty else { return }
        rules.upsert(key: key, profileName: newProfile, origin: .manual)
        query = ""
    }
}

struct RuleRow: View {
    @EnvironmentObject private var rules: RuleStore
    @EnvironmentObject private var profiles: ProfilesMonitor
    let row: RuleListing.Row

    private var rule: Rule { row.rule }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.key.label)
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer()
            Picker("", selection: Binding(
                get: { profiles.label(for: rule.destination) },
                set: { newValue in
                    var updated = rule
                    let destination = profiles.destination(named: newValue) ?? rule.destination
                    updated.profileName = destination.profile
                    updated.browser = destination.browser
                    updated.origin = .manual
                    rules.update(updated)
                }
            )) {
                ForEach(profiles.names, id: \.self) { Text($0).tag($0) }
                if !profiles.names.contains(profiles.label(for: rule.destination)) {
                    Text(profiles.label(for: rule.destination)).tag(profiles.label(for: rule.destination))
                }
            }
            .labelsHidden()
            .frame(width: 100)
            .disabled(rules.isReadOnly)
            .accessibilityLabel("Profile for \(rule.key.label)")
            Button {
                rules.delete(id: rule.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete rule")
            .accessibilityLabel("Delete rule for \(rule.key.label)")
            .disabled(rules.isReadOnly)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .opacity(row.isStale ? 0.55 : 1)
        .help(row.isStale ? "Not used in 90 days" : "")
        .accessibilityHint(row.isStale ? "Not used in 90 days" : "")
    }

    /// "Jev · used 2 hr. ago · 14×" / "yours · never used"
    private var detail: String {
        let whose = rule.origin == .learned ? "Jev" : "yours"
        guard let usage = row.usage else { return "\(whose) · never used" }
        let age = usage.lastUsed.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
        return "\(whose) · used \(age) · \(usage.count)×"
    }
}
