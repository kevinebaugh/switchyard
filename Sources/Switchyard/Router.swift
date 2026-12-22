import AppKit
import os
import RouterCore

private let log = Logger(subsystem: "com.kevinebaugh.switchyard", category: "router")

/// app → rule → Jev → open → record → learn.
@MainActor
final class Router: ObservableObject {
    static let shared = Router()

    @Published private(set) var status = "Ready"
    /// Links routed since the menu was last opened that still need a look (a fallback or an
    /// unsure pick nobody has confirmed or moved yet). Drives the menu-bar badge, and agrees
    /// with the orange rows in Recent.
    @Published private(set) var attentionCount = 0
    /// Opening the menu counts as having seen everything routed before it.
    private var acknowledgedAt = Date()
    /// "Your last 3 links from Slack opened in Work…" shown at the top of Recent.
    @Published private(set) var appRuleSuggestion: AppRuleSuggestion.Suggestion?

    let jev = JevClient()
    private(set) lazy var connectivity = Connectivity(jev: jev)
    /// One notification per stretch without Jev, on the first link it affects.
    private var outageNotified = false
    private var isCatchingUp = false
    private var appLinkGuard = AppLinkGuard()
    /// The selected browser's adapter (Dia via AppleScript, Chrome & co. via their profile flag).
    var browser: BrowserAdapter { Browsers.adapter(for: settings.browser) }

    private let settings = AppSettings.shared
    private let profiles = ProfilesMonitor.shared
    private let rules = RuleStore.shared
    private let history = HistoryStore.shared
    private let notifier = Notifier.shared

    @Published private var apiKey: String?
    var hasAPIKey: Bool { apiKey != nil }
    /// TypeSafe rejected the saved key (remembered by fingerprint, so a new key starts clean).
    var isAPIKeyRejected: Bool {
        apiKey.map { Notifier.shared.wasRejected(fingerprint: Keychain.fingerprint(of: $0)) } ?? false
    }
    private var lastActivity = Date.distantPast
    private var keepWarmTask: Task<Void, Never>?

    private init() {
        apiKey = Keychain.readAPIKey()
        profiles.onRename = { [weak self] browser, old, new in
            self?.rules.renameProfile(from: old, to: new, browser: browser)
        }
    }

    func start() {
        settleJevTrust()
        adapters.forEach { $0.prepare() }
        // Dia's profile order can wait; don't queue it ahead of the link that launched us.
        Task {
            try? await Task.sleep(for: .seconds(3))
            for adapter in adapters { await profiles.refreshVisibleOrder(using: adapter) }
        }
        // Rules Recent points to but the rule set lacks (lost to a moved sync folder) come back
        // when the history pins them down. Deleted rules keep their tombstones, so they stay deleted.
        // Runs after any earlier rules folders are merged in, so it only rebuilds what's still missing.
        let restoreFromHistory = { [weak self] in
            guard let self else { return }
            // History names destinations by label; rules store browser and profile.
            let records = history.records.map { record -> RoutingRecord in
                var copy = record
                if let destination = profiles.destination(named: record.profileName) {
                    copy.profileName = destination.profile
                    copy.browser = destination.browser
                }
                return copy
            }
            rules.restore(RuleRecovery.rebuild(
                from: records,
                existing: Set(rules.ruleSet.rules.map(\.id)),
                browser: settings.browser
            ))
        }
        if rules.legacyImportFinished { restoreFromHistory() } else { rules.onLegacyImport = restoreFromHistory }
        SupportReminder.shared.syncWithOtherMacs()
        connectivity.onUnreachable = { [weak self] in self?.outageNotified = false }
        connectivity.onRecovered = { [weak self] in
            Task { await self?.catchUp() }
        }
        connectivity.start()
        notifier.setUp(profiles: profiles.names)
        if settings.onboardingCompleted, settings.notificationsEnabled {
            notifier.requestAuthorization()
        }
        touchActivity()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { Router.shared.touchActivity() }
        }
    }

    /// Switch to one browser (setup's browser step): profiles, rules and notification actions follow.
    func selectBrowser(_ kind: BrowserKind) {
        guard settings.browsers != [kind] else { return }
        setBrowsers([kind])
    }

    /// The browsers links can open in (Switchyard 2). The first is the original one.
    func setBrowsers(_ kinds: [BrowserKind]) {
        guard !kinds.isEmpty, kinds != settings.browsers else { return }
        settings.browsers = kinds
        profiles.setBrowsers(kinds)
        rules.browserChanged()
        notifier.registerCategories(for: profiles.names)
        adapters.forEach { $0.prepare() }
    }

    /// Every enabled browser's adapter.
    var adapters: [BrowserAdapter] { settings.browsers.map(Browsers.adapter(for:)) }

    func setAPIKey(_ key: String) {
        Keychain.saveAPIKey(key)
        apiKey = Keychain.readAPIKey()
        touchActivity()
    }

    func menuOpened() {
        acknowledgedAt = Date()
        SupportReminder.shared.syncWithOtherMacs()
        refreshAttention()
        profiles.refresh()
        Task { for adapter in adapters { await profiles.refreshVisibleOrder(using: adapter) } }
        rules.reloadIfChangedOnDisk()
        refreshSuggestion()
        touchActivity()
    }

    var fallbackProfileName: String {
        profiles.profileName(matching: settings.fallbackProfileName) ?? profiles.names.first ?? settings.fallbackProfileName
    }

    // MARK: Routing

    /// Entry point for every link macOS hands us.
    func handleIncoming(_ incoming: URL, source: SourceApp?) {
        if incoming.scheme?.lowercased() == "switchyard" {
            // From the thank-you page the checkout redirects to (docs/thanks), carrying the
            // Stripe Checkout Session ID.
            if incoming.host?.lowercased() == "supported" {
                let session = URLComponents(url: incoming, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "session" })?.value ?? ""
                // Test-mode (sandbox) checkouts count only in a rehearsal, whose settings are thrown away.
                guard SupportNudge.isCheckoutSessionID(session, allowTest: AppEnvironment.isRehearsal) else {
                    status = "Ignored switchyard://supported without a checkout session"
                    return
                }
                SupportReminder.shared.markSupported(checkoutSession: session)
                notifier.notifyThanks()
                status = "Thank you for supporting Switchyard ♥"
                return
            }
            guard let components = URLComponents(url: incoming, resolvingAgainstBaseURL: false),
                  let value = components.queryItems?.first(where: { $0.name == "url" })?.value,
                  let url = URL(string: value) else {
                status = "Ignored malformed switchyard:// link"
                return
            }
            let profile = components.queryItems?.first(where: { $0.name == "profile" })?.value
            Task { await route(url, source: source, forcedProfile: profile) }
            return
        }
        Task { await route(incoming, source: source) }
    }

    func route(_ url: URL, source: SourceApp?, forcedProfile: String? = nil) async {
        let clock = ContinuousClock()
        let started = clock.now
        touchActivity()

        if forcedProfile == nil, let match = appMatch(for: url),
           appLinkGuard.allows(match, link: url, from: source?.bundleID),
           await openInApp(match, link: url, source: source, started: started) {
            return
        }

        var verdict: Verdict
        let features = LinkFeatures(url: url)
        let scopes = (features?.correctionOptions ?? []) + (source.map { [RuleKey.app($0)] } ?? [])
        var pickedRuleID: UUID?
        var asked = false
        var milliseconds: Double

        if let forcedProfile, let name = profiles.profileName(matching: forcedProfile) {
            verdict = Verdict(profileName: name, decision: .explicit, learn: nil)
            milliseconds = started.duration(to: clock.now).milliseconds
        } else if let ruleVerdict = matchRule(url, source: source) {
            verdict = ruleVerdict
            milliseconds = started.duration(to: clock.now).milliseconds
        } else if apiKey != nil, !jevDecides, profiles.names.count > 1, url.scheme.map({ ["http", "https"].contains($0.lowercased()) }) ?? false {
            // Picker first: Jev hasn't earned deciding on its own yet. Ask now; Jev is asked in
            // parallel and its guess fills in when it arrives.
            milliseconds = started.duration(to: clock.now).milliseconds
            let jev = Task { await self.decide(url, source: source) }
            let laterGuess = Task { () -> ProfilePicker.Guess? in
                let jevVerdict = await jev.value
                switch jevVerdict.decision {
                case let .jev(confidence, scope):
                    return .init(profile: jevVerdict.profileName, confidence: confidence, scope: scope.flatMap { features?.ruleKey(for: $0) })
                case let .lowConfidence(confidence):
                    return .init(profile: jevVerdict.profileName, confidence: confidence, scope: jevVerdict.learnScope.flatMap { features?.ruleKey(for: $0) })
                default:
                    return nil
                }
            }
            let answer = await ProfilePicker.shared.ask(question(for: url, defaultProfile: fallbackProfileName, scopes: scopes), laterGuess: laterGuess)
            asked = true
            if let answer {
                if let key = answer.remember {
                    pickedRuleID = rules.upsert(key: key, profileName: answer.profileName, origin: .corrected).id
                }
                verdict = Verdict(profileName: answer.profileName, decision: .asked(remembered: answer.remember != nil), learn: nil)
                // The link doesn't wait for Jev; whether you agreed with a confident guess is
                // tallied once Jev has answered.
                Task { [weak self] in
                    let jevVerdict = await jev.value
                    if case .jev = jevVerdict.decision {
                        self?.recordJevPick(guess: jevVerdict.profileName, picked: answer.profileName)
                    }
                }
            } else {
                // Esc: Jev's guess when it had one (nothing learned), otherwise the fallback.
                let jevVerdict = await jev.value
                verdict = Verdict(profileName: jevVerdict.profileName, decision: jevVerdict.decision, learn: nil)
            }
        } else {
            verdict = await decide(url, source: source)
            // Decision time only; time spent answering the picker isn't Switchyard's.
            milliseconds = started.duration(to: clock.now).milliseconds
        }

        // No key, or Jev unsure: ask, and remember the answer if you like.
        var question: ProfilePicker.Question?
        if !asked, profiles.names.count > 1 {
            switch verdict.decision {
            case .fallback(.noAPIKey):
                question = self.question(for: url, defaultProfile: verdict.profileName, scopes: scopes)
            case let .lowConfidence(confidence) where settings.askWhenUnsure:
                var unsure = self.question(for: url, defaultProfile: verdict.profileName, scopes: scopes)
                unsure.jevGuess = (verdict.profileName, confidence)
                unsure.preferredScope = verdict.learnScope.flatMap { features?.ruleKey(for: $0) }
                question = unsure
            default:
                break
            }
        }
        if let question {
            if let answer = await ProfilePicker.shared.ask(question) {
                if let key = answer.remember {
                    pickedRuleID = rules.upsert(key: key, profileName: answer.profileName, origin: .corrected).id
                }
                verdict = Verdict(profileName: answer.profileName,
                                  decision: .asked(remembered: answer.remember != nil), learn: nil)
            }
        }

        var record = RoutingRecord(
            url: url,
            profileName: verdict.profileName,
            decision: verdict.decision,
            latencyMilliseconds: milliseconds,
            sourceApp: source
        )
        status = "\(url.displayHost) → \(verdict.profileName) (\(verdict.decision.badge), \(record.latencyLabel))"
        log.info("\(url.host ?? "?", privacy: .public) → \(verdict.profileName, privacy: .public) [\(verdict.decision.badge, privacy: .public)] in \(record.latencyLabel, privacy: .public)")

        record.learnedRuleID = pickedRuleID
        record.browser = profiles.destination(named: verdict.profileName)?.browser
        if let error = await open(url, in: verdict.profileName) {
            record.openError = error
        }

        if case let .rule(id, _) = verdict.decision {
            RuleUsageStore.shared.recordUse(of: id)
        }

        if let learn = verdict.learn {
            record.learnedRuleID = rules.upsert(key: learn, profileName: verdict.profileName, origin: .learned).id
        }
        history.add(record)
        refreshSuggestion()
        refreshAttention()

        if case let .fallback(reason) = record.decision, reason.isNetworkFailure {
            status = "\(reason == .offline ? "Offline" : "Can't reach Jev") · links without a rule open in \(verdict.profileName)"
            if !outageNotified {
                outageNotified = true
                notifier.notifyOutage(reason, fallbackProfile: verdict.profileName)
            }
        } else if case .fallback(.unauthorized) = record.decision {
            if let apiKey, notifier.notifyRejectedKey(fingerprint: Keychain.fingerprint(of: apiKey), fallbackProfile: verdict.profileName) {
                objectWillChange.send()
            }
        } else if record.decision.needsAttention {
            notifier.notify(about: record)
        }
        SupportReminder.shared.linkRouted()
    }

    // MARK: Desktop apps

    /// The desktop app this link opens in, when that app is turned on and installed.
    func appMatch(for url: URL) -> LinkApp.Match? {
        guard !settings.openInApps.isEmpty, let match = LinkApp.match(url),
              settings.openInApps.contains(match.app), AppLinkOpener.applicationURL(for: match.app) != nil else { return nil }
        return match
    }

    /// Hands the link to its app and records it. False when that failed: the link is then routed
    /// to a browser as usual, so it's never lost.
    private func openInApp(_ match: LinkApp.Match, link url: URL, source: SourceApp?, started: ContinuousClock.Instant) async -> Bool {
        let milliseconds = started.duration(to: ContinuousClock.now).milliseconds
        // Before opening: the app can send the link back before the open returns.
        appLinkGuard.recordHandover(of: url)
        do {
            try await AppLinkOpener.open(match)
        } catch {
            log.error("Couldn't open \(match.app.displayName, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
        let record = RoutingRecord(url: url, profileName: match.app.displayName, decision: .app(match.app),
                                   latencyMilliseconds: milliseconds, sourceApp: source)
        status = "\(url.displayHost) → \(record.profileName) (\(record.decision.badge), \(record.latencyLabel))"
        history.add(record)
        refreshSuggestion()
        SupportReminder.shared.linkRouted()
        return true
    }

    /// "Open Zoom links in the Zoom app?", at the top of Recent.
    @Published private(set) var appLinkSuggestion: LinkApp?

    private var dismissedAppLinks: Set<String> {
        get { Set(AppEnvironment.defaults.stringArray(forKey: SettingsKey.dismissedAppLinkSuggestions.rawValue) ?? []) }
        set { AppEnvironment.defaults.set(newValue.sorted(), forKey: SettingsKey.dismissedAppLinkSuggestions.rawValue) }
    }

    func opensInApp(_ app: LinkApp) -> Bool { settings.openInApps.contains(app) }

    /// Turning one off also means not offering it again.
    func setOpensInApp(_ app: LinkApp, _ enabled: Bool) {
        if enabled {
            settings.openInApps.insert(app)
        } else {
            settings.openInApps.remove(app)
            dismissedAppLinks.insert(app.rawValue)
        }
        refreshSuggestion()
    }

    /// A rule's verdict for this link, if any rule covers it.
    private func matchRule(_ url: URL, source: SourceApp?) -> Verdict? {
        profiles.refresh()
        rules.reloadIfChangedOnDisk()
        guard let rule = rules.index.match(url, from: source?.bundleID, availableDestinations: profiles.availableDestinationIDs) else { return nil }
        return Verdict(profileName: profiles.label(for: rule.destination), decision: .rule(id: rule.id, label: rule.key.label), learn: nil)
    }

    /// The picker's question for a link: every destination, grouped by browser when there are several.
    private func question(for url: URL, defaultProfile: String, scopes: [RuleKey]) -> ProfilePicker.Question {
        var question = ProfilePicker.Question(url: url, profiles: profiles.names, defaultProfile: defaultProfile, scopes: scopes)
        if profiles.isMultiBrowser {
            question.sections = Dictionary(uniqueKeysWithValues: profiles.destinations.map {
                (profiles.label(for: $0), (browser: $0.browser.displayName, name: $0.profile))
            })
        }
        return question
    }

    // MARK: Jev's trust

    /// Whether Jev decides confident links itself, or only suggests in the picker.
    var jevDecides: Bool { settings.jevTrust?.decidesConfidentLinks ?? true }

    /// "Jev has matched your last 10 picks…": shown at the top of Recent.
    @Published private(set) var jevTrustOffer = false

    /// Picker-first is for new installs. Someone upgrading from 1.x with a working key keeps Jev
    /// deciding, so nothing changes under them.
    private func settleJevTrust() {
        guard settings.jevTrust == nil else { return }
        settings.jevTrust = JevTrust(decidesConfidentLinks: hasAPIKey && settings.onboardingCompleted)
    }

    private func recordJevPick(guess: String, picked: String) {
        var trust = settings.jevTrust ?? JevTrust(decidesConfidentLinks: false)
        if trust.recordPick(jevGuess: guess, picked: picked) { jevTrustOffer = true }
        settings.jevTrust = trust
    }

    func setJevDecides(_ decides: Bool) {
        var trust = settings.jevTrust ?? JevTrust(decidesConfidentLinks: decides)
        trust.decidesConfidentLinks = decides
        settings.jevTrust = trust
        jevTrustOffer = false
    }

    func dismissJevTrustOffer() {
        jevTrustOffer = false
    }

    /// The routing decision without side effects (other than calling Jev). Also used by "Test URL".
    func decide(_ url: URL, source: SourceApp?) async -> Verdict {
        profiles.refresh()
        rules.reloadIfChangedOnDisk()

        if let rule = rules.index.match(url, from: source?.bundleID, availableDestinations: profiles.availableDestinationIDs) {
            return Verdict(profileName: profiles.label(for: rule.destination), decision: .rule(id: rule.id, label: rule.key.label), learn: nil)
        }

        let fallback = fallbackProfileName
        guard let features = LinkFeatures(url: url), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            return DecisionPolicy.fallback(.invalidResponse, fallbackProfile: fallback)
        }
        guard let apiKey else {
            return DecisionPolicy.fallback(.noAPIKey, fallbackProfile: fallback)
        }

        // Skip Jev while it can't be reached; the link opens at rule speed.
        if let reason = connectivity.skipReason() {
            return DecisionPolicy.fallback(reason, fallbackProfile: fallback)
        }

        // Jev and a cold Dia launch overlap.
        browser.warmUp()

        switch await askJev(url, features: features, sourceName: source?.name, apiKey: apiKey) {
        case let .success(outcome):
            return DecisionPolicy.verdict(
                for: outcome,
                features: features,
                knownProfiles: profiles.names,
                fallbackProfile: fallback,
                profileThreshold: settings.profileThreshold
            )
        case let .failure(failure):
            return DecisionPolicy.fallback(failure.reason, fallbackProfile: fallback)
        }
    }

    /// One Jev request, keeping `connectivity` informed: any answer from the server (even an
    /// error status) means the network gets through; a network failure starts the backoff.
    private func askJev(_ url: URL, features: LinkFeatures, sourceName: String?, apiKey: String,
                        deadline: Duration = JevClient.deadline) async -> Result<JevOutcome, JevFailure> {
        let request = Jev.makeRequest(
            features: features,
            scheme: url.scheme?.lowercased() ?? "https",
            profiles: settings.jevProfiles(for: profiles.names),
            openedFromApp: sourceName
        )
        do {
            let response = try await jev.ask(request, apiKey: apiKey, deadline: deadline)
            connectivity.requestSucceeded()
            guard let outcome = JevOutcome(response: response) else { return .failure(JevFailure(reason: .invalidResponse)) }
            return .success(outcome)
        } catch let failure as JevFailure {
            if failure.reason.isNetworkFailure { connectivity.requestFailed() } else { connectivity.requestSucceeded() }
            return .failure(failure)
        } catch {
            return .failure(JevFailure(reason: .invalidResponse))
        }
    }

    // MARK: Catching up

    /// Nobody waits on catch-up requests, and a just-rejoined network can be slow for a moment.
    private static let catchUpDeadline: Duration = .seconds(4)

    /// Jev can be reached again: ask about the links that fell back while it couldn't be.
    /// Nothing re-opens. Confident answers learn rules, as they would have live, and links Jev
    /// says belonged elsewhere are flagged with a one-click move.
    func catchUp() async {
        guard !isCatchingUp, let apiKey else { return }
        let items = OfflineCatchUp.items(from: history.records, now: Date())
        guard !items.isEmpty else { return }
        isCatchingUp = true
        defer { isCatchingUp = false }

        var checked = 0
        var misplaced = 0
        for item in items {
            guard connectivity.state.skipReason == nil else { break }
            let record = item.representative
            guard let features = LinkFeatures(url: record.url) else { continue }
            guard case let .success(outcome) = await askJev(record.url, features: features, sourceName: record.sourceApp,
                                                             apiKey: apiKey, deadline: Self.catchUpDeadline) else {
                continue
            }
            let verdict = DecisionPolicy.verdict(
                for: outcome,
                features: features,
                knownProfiles: profiles.names,
                fallbackProfile: fallbackProfileName,
                profileThreshold: settings.profileThreshold
            )
            let isConfident: Bool
            switch verdict.decision {
            case .jev: isConfident = true
            case .lowConfidence: isConfident = false
            default: continue   // e.g. a profile that no longer exists
            }
            let answer = RoutingRecord.CatchUp(profileName: verdict.profileName, confidence: outcome.profileConfidence,
                                               isConfident: isConfident, scope: outcome.scope)
            // Learn, unless a rule has covered this link since.
            var learnedID: UUID?
            if let learn = verdict.learn,
               rules.index.match(record.url, from: record.sourceBundleID, availableDestinations: profiles.availableDestinationIDs) == nil {
                learnedID = rules.upsert(key: learn, profileName: verdict.profileName, origin: .learned).id
            }
            for id in item.recordIDs {
                history.update(id: id) {
                    $0.catchUp = answer
                    if let learnedID { $0.learnedRuleID = learnedID }
                }
            }
            checked += 1
            if answer.suggestsMove(from: record.profileName) { misplaced += item.recordIDs.count }
        }
        refreshAttention()
        guard checked > 0 else { return }
        status = misplaced > 0
            ? "Back online · Jev thinks \(misplaced) link\(misplaced == 1 ? "" : "s") belonged elsewhere"
            : "Back online · Jev checked \(checked) link\(checked == 1 ? "" : "s") opened without it"
    }

    /// Returns an error message if the link couldn't be opened in the requested destination
    /// (named by its label).
    private func open(_ url: URL, in profileName: String) async -> String? {
        let adapter = profiles.destination(named: profileName).map { Browsers.adapter(for: $0.browser) } ?? browser
        do {
            guard let target = profiles.target(named: profileName) else {
                throw BrowserLaunchError.profileNotFound(profileName, adapter.kind)
            }
            try await adapter.open(url, in: target.profile)
            return nil
        } catch {
            let message = error.localizedDescription
            log.error("Open failed: \(message, privacy: .public)")
            notifier.notifySetupProblem(message)
            // Never lose the link: fall back to whatever profile the browser has focused.
            try? await adapter.openInCurrentProfile(url)
            return message
        }
    }

    // MARK: Corrections

    /// The rule a one-click correction should save for this record.
    func suggestedCorrectionKey(for record: RoutingRecord) -> RuleKey? {
        guard let features = LinkFeatures(url: record.url) else { return nil }
        switch record.decision {
        case .fallback where record.catchUp != nil:
            if let id = record.learnedRuleID, let rule = rules.rule(id: id) { return rule.key }
            if let scope = record.catchUp?.scope, let key = features.ruleKey(for: scope) { return key }
        case let .rule(id, _):
            if let rule = rules.rule(id: id) { return rule.key }
        case let .jev(_, scope):
            if let scope, let key = features.ruleKey(for: scope) { return key }
        default:
            break
        }
        return RuleKey(host: features.host, hostMatch: .exact)
    }

    /// "This should have opened in `profileName`." Re-opens the link there (unless it's
    /// already there) and, with a key, saves that rule, replacing any rule with the same key.
    func correct(recordID: UUID, to profileName: String, key: RuleKey?) async {
        guard let record = history.record(id: recordID) else { return }
        let alreadyThere = record.finalProfileName == profileName

        if !alreadyThere, let error = await open(record.url, in: profileName) {
            history.update(id: recordID) { $0.openError = error }
        }
        var savedRuleID: UUID?
        if let key {
            savedRuleID = rules.upsert(key: key, profileName: profileName, origin: .corrected).id
        }
        history.update(id: recordID) {
            if !alreadyThere {
                $0.correctedTo = profileName
                $0.correctedBrowser = self.profiles.destination(named: profileName)?.browser
            }
            if let savedRuleID { $0.learnedRuleID = savedRuleID }
        }
        refreshSuggestion()
        refreshAttention()
        if key != nil, let reason = rules.readOnlyReason {
            status = "Not saved: \(reason)"
        } else {
            status = key.map { "Saved: \($0.label) → \(profileName)" } ?? "Opened in \(profileName)"
        }
    }

    func correct(recordID: UUID, to profileName: String) async {
        guard let record = history.record(id: recordID) else { return }
        await correct(recordID: recordID, to: profileName, key: suggestedCorrectionKey(for: record))
    }

    func openAgain(recordID: UUID) async {
        guard let record = history.record(id: recordID) else { return }
        if case .app = record.decision, record.correctedTo == nil {
            if let match = LinkApp.match(record.url) {
                appLinkGuard.recordHandover(of: record.url)
                if (try? await AppLinkOpener.open(match)) != nil { return }
            }
            _ = await open(record.url, in: fallbackProfileName)
            return
        }
        _ = await open(record.url, in: record.finalProfileName)
    }

    private func refreshAttention() {
        let count = history.records.filter { record in
            let isNew = record.date > acknowledgedAt || (record.catchUp?.date ?? .distantPast) > acknowledgedAt
            return isNew && RoutingExplanation.explain(record, rule: rules.rule(id:)).badges
        }.count
        if count != attentionCount { attentionCount = count }
    }

    // MARK: App-rule suggestions

    private static let dismissedSuggestionsKey = SettingsKey.dismissedAppRuleSuggestions.rawValue

    private var dismissedSuggestions: Set<String> {
        get { Set(AppEnvironment.defaults.stringArray(forKey: Self.dismissedSuggestionsKey) ?? []) }
        set { AppEnvironment.defaults.set(Array(newValue).sorted(), forKey: Self.dismissedSuggestionsKey) }
    }

    func refreshSuggestion() {
        let index = rules.index
        let suggestion = AppRuleSuggestion.suggest(
            records: history.records,
            hasAppRule: { index.appRule(for: $0) != nil },
            dismissed: dismissedSuggestions
        )
        if suggestion != appRuleSuggestion { appRuleSuggestion = suggestion }

        let dismissedDomains = Set(AppEnvironment.defaults.stringArray(forKey: SettingsKey.dismissedDomainSuggestions.rawValue) ?? [])
        let domain = DomainRuleSuggestion.suggest(rules: rules.browserRules, dismissed: dismissedDomains)
        if domain != domainSuggestion { domainSuggestion = domain }

        let dismissedApps = dismissedAppLinks
        let candidates = AppLinkOpener.installed.filter { !settings.openInApps.contains($0) && !dismissedApps.contains($0.rawValue) }
        let appLink = AppLinkSuggestion.suggest(records: history.records, candidates: Set(candidates))
        if appLink != appLinkSuggestion { appLinkSuggestion = appLink }
    }

    // MARK: Domain suggestions

    /// "Send all of acme.com to Work?": three or more single-host rules agreeing on one domain.
    @Published private(set) var domainSuggestion: DomainRuleSuggestion.Suggestion?

    func acceptDomainSuggestion() {
        guard let suggestion = domainSuggestion else { return }
        let label = profiles.label(for: suggestion.destination)
        rules.upsert(key: suggestion.key, profileName: label, origin: .manual)
        status = "Saved: all of \(suggestion.domain) → \(label)"
        refreshSuggestion()
    }

    func dismissDomainSuggestion() {
        guard let suggestion = domainSuggestion else { return }
        let key = SettingsKey.dismissedDomainSuggestions.rawValue
        let dismissed = Set(AppEnvironment.defaults.stringArray(forKey: key) ?? []).union([suggestion.dismissalKey])
        AppEnvironment.defaults.set(Array(dismissed).sorted(), forKey: key)
        refreshSuggestion()
    }

    func acceptSuggestion() {
        guard let suggestion = appRuleSuggestion else { return }
        rules.upsert(key: .app(suggestion.source), profileName: suggestion.profileName, origin: .manual)
        status = "Saved: links from \(suggestion.source.name) → \(suggestion.profileName)"
        refreshSuggestion()
    }

    func dismissSuggestion() {
        guard let suggestion = appRuleSuggestion else { return }
        dismissedSuggestions.insert(suggestion.dismissalKey)
        refreshSuggestion()
    }

    // MARK: Keeping the Jev connection warm

    /// Pre-warm now, and keep the TLS connection alive for 15 minutes after the last activity,
    /// since link clicks tend to come in bursts.
    func touchActivity() {
        lastActivity = Date()
        guard hasAPIKey, keepWarmTask == nil else { return }
        keepWarmTask = Task { [weak self] in
            while let self, Date().timeIntervalSince(self.lastActivity) < 15 * 60 {
                if self.connectivity.state.isReachable {
                    self.connectivity.keepWarmFinished(reachedJev: await self.jev.prewarm())
                }
                try? await Task.sleep(for: .seconds(50))
            }
            self?.keepWarmTask = nil
        }
    }
}

