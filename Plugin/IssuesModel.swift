import AppKit
import Combine
import SwiftUI

/// Everything the panel shows: which font and repository are current, the
/// repository's issues, the user's filters and the selected issue.
@MainActor
final class IssuesModel: ObservableObject {

    enum Phase: Equatable {
        case noFont
        case unsavedFont
        case noRepository
        case needsSignIn(String)
        case loading
        case failed(String)
        case ready
    }

    enum StateFilter: Hashable {
        case open, closed
    }

    /// The orders GitHub's issue list offers.
    enum SortOrder: String, CaseIterable {
        case newest, oldest, recentlyUpdated, leastRecentlyUpdated, mostCommented, leastCommented

        var title: String {
            switch self {
            case .newest: return "Newest"
            case .oldest: return "Oldest"
            case .recentlyUpdated: return "Recently Updated"
            case .leastRecentlyUpdated: return "Least Recently Updated"
            case .mostCommented: return "Most Commented"
            case .leastCommented: return "Least Commented"
            }
        }
    }

    enum AssigneeFilter: Hashable {
        case anyone, me, nobody
        case user(String)
    }

    enum MilestoneFilter: Hashable {
        case any, none
        /// By the milestone's number.
        case milestone(Int)
    }

    /// What of an issue is being changed. One change at a time per issue,
    /// so none is lost.
    enum Aspect {
        case labels, assignees, milestone
    }

    // MARK: Context

    @Published private(set) var phase: Phase = .noFont
    @Published private(set) var fontURL: URL?
    @Published private(set) var repo: GitHubRepo?
    @Published private(set) var repoIsOverride = false
    @Published private(set) var branch: String?
    @Published private(set) var currentGlyph: String?
    /// Every selected glyph, for mentioning them in a comment or issue.
    @Published private(set) var selectedGlyphs: [String] = []
    /// Bumped when the master changes, so glyph outlines redraw.
    @Published private(set) var masterID: String?
    /// The font's masters, which `@Bold/a` names.
    @Published private(set) var masters: [FontMaster] = []

    // MARK: Data

    @Published private(set) var issues: [GitHubIssue] = []
    @Published private(set) var lastSync: Date?
    @Published private(set) var isRefreshing = false
    /// A refresh that failed while older issues are still shown.
    @Published private(set) var refreshError: String?
    /// Comments and events per issue, in time order.
    @Published private(set) var activity: [Int: [ActivityItem]] = [:]
    @Published private(set) var loadingActivity: Set<Int> = []
    /// The text of every comment, per issue, oldest first: loaded for the
    /// whole repository so glyphs mentioned in comments count as the issue's.
    @Published private(set) var commentBodies: [Int: [String]] = [:]
    private var commentBodiesLoadedAt: Date?
    /// When each issue's thread was last loaded or changed here: the newer
    /// of it and `commentBodies` has the issue's comments as they are.
    private var activityChangedAt: [Int: Date] = [:]
    /// First lines of referenced commits' messages, by SHA.
    @Published private(set) var commitMessages: [String: String] = [:]
    /// Collapsed runs of events the user expanded.
    @Published var expandedRuns: Set<String> = []
    /// All (comments and events) or comments only.
    @Published var activityShowsEvents = Defaults.activityShowsEvents {
        didSet { Defaults.activityShowsEvents = activityShowsEvents }
    }
    @Published private(set) var tokenSource: TokenStore.Source?
    /// Issues being commented on, closed or reopened right now.
    @Published private(set) var updatingIssues: Set<Int> = []
    /// The last comment, close or reopen that failed, shown in that issue's detail.
    @Published var actionError: ActionError?
    /// Unsent comments, per issue.
    @Published var commentDrafts: [Int: String] = [:]
    /// Images uploading now, by the placeholder that stands in for each in its draft.
    @Published private(set) var imageUploads: [String: DraftTarget] = [:]

    /// A text being written: a comment on an issue, the new issue's body,
    /// a comment being edited (by its GitHub id), or the description of an
    /// issue being edited (by its number).
    enum DraftTarget: Hashable {
        case comment(Int)
        case newIssue
        case edit(Int)
        case issueEdit(Int)
    }

    /// A text whose task list can be checked off: an issue's description
    /// (by its number) or a comment (by its GitHub id).
    enum TaskTarget: Hashable {
        case issue(Int)
        case comment(Int)
    }

    /// A box clicked: checked or not, and the task's text, to make sure it
    /// is still the same task when it is saved.
    struct TaskChange: Equatable {
        let checked: Bool
        let text: String
    }

    /// The comment being edited in place, with its text so far.
    @Published var editingComment: CommentEdit?
    @Published private(set) var isSavingComment = false
    @Published private(set) var deletingComments: Set<Int> = []
    /// The issue whose title and description are being edited in place.
    @Published var editingIssue: IssueEdit?
    @Published private(set) var isSavingIssue = false
    /// Issues whose labels, assignees or milestone are being changed, and
    /// issues being deleted.
    @Published private(set) var changingIssues: [Int: Aspect] = [:]
    @Published private(set) var deletingIssues: Set<Int> = []
    /// Task list boxes clicked and not yet saved, by text and task number.
    /// They show as clicked while they are saved.
    @Published private(set) var taskChanges: [TaskTarget: [Int: TaskChange]] = [:]
    private var savingTasks: Set<TaskTarget> = []
    /// The signed-in account's login, and what it may do in the repository:
    /// together they say whose issues and comments it may edit and delete,
    /// and whether it may label and delete issues.
    @Published private(set) var viewerLogin: String?
    @Published private(set) var canWriteRepository = false
    @Published private(set) var canTriageRepository = false
    @Published private(set) var canAdministerRepository = false
    /// Every label of the repository, including those no issue has yet; the
    /// people issues can be assigned to; the milestones, open and closed.
    @Published private(set) var repositoryLabels: [GitHubLabel] = []
    @Published private(set) var assignableUsers: [GitHubUser] = []
    @Published private(set) var milestones: [GitHubMilestone] = []

    struct CommentEdit: Equatable {
        let issue: Int
        let commentID: Int
        var text: String
    }

    struct IssueEdit: Equatable {
        let number: Int
        var title: String
        var body: String
    }

    // MARK: New issue

    /// The new-issue form is showing (in place of the list or the detail).
    @Published private(set) var isComposingIssue = false
    @Published var newIssueTitle = ""
    @Published var newIssueBody = ""
    @Published var newIssueLabels: Set<String> = []
    @Published private(set) var isCreatingIssue = false
    @Published var newIssueError: String?

    struct ActionError: Equatable {
        let number: Int
        let message: String
    }

    // MARK: Filters & selection

    @Published var stateFilter: StateFilter = .open
    @Published var currentGlyphOnly = Defaults.currentGlyphOnly {
        didSet { Defaults.currentGlyphOnly = currentGlyphOnly }
    }
    /// The glyph button names the current master too: `@Bold/a`.
    @Published var mentionsLayer = Defaults.mentionsLayer {
        didSet { Defaults.mentionsLayer = mentionsLayer }
    }
    @Published var selectedLabels: Set<String> = []
    @Published var assigneeFilter: AssigneeFilter = .anyone
    @Published var milestoneFilter: MilestoneFilter = .any
    @Published var sortOrder = Defaults.sortOrder.flatMap(SortOrder.init(rawValue:)) ?? .newest {
        didSet { Defaults.sortOrder = sortOrder.rawValue }
    }
    @Published var searchText = ""
    /// The issue ↑ and ↓ have reached in the compact list; Return opens it.
    @Published private(set) var highlightedIssueNumber: Int?
    /// Where keyboard focus is (Tab moves it); nil is the list, where ↑, ↓
    /// and Return act. Text fields report their own focus here, and take it
    /// when it is set to them; buttons draw a focus ring.
    @Published var focusedField: Field?
    /// The menu Return or Space asked a focused menu button to open.
    @Published var menuRequest: Field?

    enum Field: Hashable {
        // Above the list, in Tab order.
        case stateFilter, glyphFilter, filters, search, newIssue, refresh, repository
        // An open issue.
        case issueTitle, issueBody, editComment, comment, insertGlyphs, postComment
        // The new-issue form.
        case newIssueTitle, newIssueBody, createIssue

        /// Fields that take typing; Return and Space press the others.
        var takesText: Bool {
            switch self {
            case .search, .issueTitle, .issueBody, .editComment, .comment, .newIssueTitle, .newIssueBody: return true
            default: return false
            }
        }

        static let issueFields: Set<Field> = [.issueTitle, .issueBody, .editComment, .comment, .insertGlyphs, .postComment]
        /// The fields of an issue or comment being edited, which go away
        /// with the issue.
        static let editFields: Set<Field> = [.issueTitle, .issueBody, .editComment]
        static let formFields: Set<Field> = [.newIssueTitle, .newIssueBody, .createIssue]
    }

    @Published var selectedIssueNumber: Int? {
        didSet {
            guard let number = selectedIssueNumber, number != oldValue else { return }
            markSeen(number)
            loadActivity(for: number)
        }
    }

    weak var window: NSWindow?

    private let client = GitHubClient()
    private var tokenResolved = false
    private var gitRepository: GitRepository?
    private var contextTimer: Timer?
    private var refreshTimer: Timer?
    private var activationObserver: NSObjectProtocol?
    private var reloadTask: Task<Void, Never>?
    private var seen: [String: Date] = [:]
    private var baseline: Date?
    private var mentionCache: [Int: (updatedAt: Date, comments: [String], glyphs: [MentionedGlyph])] = [:]
    private var taskProgressCache: [Int: (body: String?, progress: (done: Int, total: Int))] = [:]
    private var componentCache: [String: [String]] = [:]
    /// The issue's `updated_at` when its activity was last loaded.
    private var activityLoadedAt: [Int: Date] = [:]
    private var requestedCommits = Set<String>()

    // MARK: - Lifecycle

    /// Called when the panel is shown.
    func activate() {
        updateContext()
        contextTimer?.invalidate()
        // Glyphs posts no notification for selection changes that a plugin can
        // rely on, so the current glyph and master are polled while visible.
        contextTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateContext() }
        }
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
        // What the user changed on GitHub meanwhile (a task checked off in
        // the browser, say) shows as soon as Glyphs is back in front,
        // however recent the last sync. Unchanged responses come back as
        // 304s, which cost no rate limit.
        if activationObserver == nil {
            activationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.reload() }
            }
        }
    }

    /// Called when the panel is closed.
    func deactivate() {
        contextTimer?.invalidate()
        contextTimer = nil
        refreshTimer?.invalidate()
        refreshTimer = nil
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
            self.activationObserver = nil
        }
    }

    /// Called when the panel becomes key: refresh if the data is getting old.
    func panelBecameKey() {
        if let lastSync, Date().timeIntervalSince(lastSync) > 60 { reload() }
    }

    // MARK: - Context

    private var currentFont: GSFont? {
        GlyphsContext.font(of: GlyphsContext.currentDocument())
    }

    func updateContext() {
        let document = GlyphsContext.currentDocument()
        let font = GlyphsContext.font(of: document)
        let url = document?.fileURL?.standardizedFileURL

        var glyph = GlyphsContext.currentGlyphName(in: document)
        var selection = GlyphsContext.selectedGlyphNames(in: document)
        // The Font view stops reporting its selection while the panel is key;
        // keep the last glyph so the filter doesn't drop out while the user
        // works in the panel.
        if window?.isKeyWindow == true, url == fontURL {
            if glyph == nil { glyph = currentGlyph }
            if selection.isEmpty { selection = selectedGlyphs }
        }
        if glyph != currentGlyph {
            currentGlyph = glyph
            componentCache.removeAll()
        }
        if selection != selectedGlyphs {
            selectedGlyphs = selection
        }
        let master = GlyphsContext.currentMaster(in: document)?.id
        if master != masterID {
            masterID = master
            componentCache.removeAll()
        }
        let fontMasters = font.map(GlyphsContext.masters) ?? []
        if fontMasters != masters {
            masters = fontMasters
            mentionCache.removeAll()
        }

        if url != fontURL || (font == nil) != (phase == .noFont) {
            fontURL = url
            mentionCache.removeAll()
            componentCache.removeAll()
            resolveRepository(font: font)
        }
    }

    private func resolveRepository(font: GSFont?) {
        guard font != nil else {
            setRepository(nil)
            phase = .noFont
            return
        }
        guard let fontURL else {
            setRepository(nil)
            phase = .unsavedFont
            return
        }
        gitRepository = GitRepository.locate(containing: fontURL)
        branch = gitRepository?.branch
        if let override = Defaults.repositoryOverride(for: fontURL) {
            repoIsOverride = true
            setRepository(override)
        } else if let detected = gitRepository?.gitHubRemote?.repo {
            repoIsOverride = false
            setRepository(detected)
        } else {
            repoIsOverride = false
            setRepository(nil)
            phase = .noRepository
        }
    }

    private func setRepository(_ newRepo: GitHubRepo?) {
        guard newRepo != repo else {
            if newRepo != nil, phase != .ready { reload() }
            return
        }
        reloadTask?.cancel()
        repo = newRepo
        issues = []
        activity = [:]
        activityLoadedAt = [:]
        commentBodies = [:]
        commentBodiesLoadedAt = nil
        activityChangedAt = [:]
        expandedRuns = []
        selectedIssueNumber = nil
        selectedLabels = []
        assigneeFilter = .anyone
        milestoneFilter = .any
        refreshError = nil
        lastSync = nil
        updatingIssues = []
        actionError = nil
        commentDrafts = [:]
        imageUploads = [:]
        editingComment = nil
        editingIssue = nil
        changingIssues = [:]
        deletingIssues = []
        taskChanges = [:]
        savingTasks = []
        taskProgressCache = [:]
        canWriteRepository = false
        canTriageRepository = false
        canAdministerRepository = false
        repositoryLabels = []
        assignableUsers = []
        milestones = []
        isComposingIssue = false
        newIssueLabels = []
        newIssueError = nil
        mentionCache.removeAll()
        if let newRepo {
            seen = Defaults.seenActivity(for: newRepo)
            baseline = Defaults.activityBaseline(for: newRepo)
            phase = .loading
            reload()
        }
    }

    // MARK: - Loading

    func reload() {
        guard let repo else { return }
        reloadTask?.cancel()
        branch = gitRepository?.currentBranch() ?? branch
        isRefreshing = true
        reloadTask = Task { [weak self] in
            guard let self else { return }
            await self.resolveTokenIfNeeded()
            do {
                let loaded = try await self.client.issues(for: repo)
                guard !Task.isCancelled, repo == self.repo else { return }
                // A box checked here while the list was on its way is in
                // the issue GitHub sent back for it, not yet in the list.
                self.issues = GitHubIssue.merging(loaded, keepingNewerFrom: self.issues)
                self.lastSync = Date()
                self.refreshError = nil
                self.phase = .ready
                self.establishBaselineIfNeeded(repo)
                self.loadAccount(for: repo)
                self.loadRepositoryDetails(for: repo)
                self.loadCommentBodies(for: repo)
                if let number = self.selectedIssueNumber { self.loadActivity(for: number) }
            } catch {
                guard !Task.isCancelled, repo == self.repo else { return }
                self.handle(error, repo: repo)
            }
            self.isRefreshing = false
        }
    }

    private func handle(_ error: Error, repo: GitHubRepo) {
        let gitHubError = error as? GitHubError
        switch gitHubError {
        case .unauthorized:
            phase = .needsSignIn("GitHub rejected the saved token. Sign in again to see the issues of \(repo).")
        case .notFound:
            if client.token == nil {
                phase = .needsSignIn("\(repo) is private or doesn’t exist. Sign in to see its issues.")
            } else {
                phase = .needsSignIn("\(repo) wasn’t found, or your token has no access to it.")
            }
        default:
            let message = error.localizedDescription
            if issues.isEmpty {
                phase = .failed(message)
            } else {
                refreshError = message
            }
        }
    }

    private func resolveTokenIfNeeded() async {
        guard !tokenResolved else { return }
        let resolved = await TokenStore.resolveToken()
        client.token = resolved?.token
        tokenSource = resolved?.source
        tokenResolved = true
    }

    /// Loads the issue's comments and events, unless they are already loaded
    /// for its current `updated_at`. The responses are ETag-cached, so a
    /// forced reload that finds nothing new is cheap.
    func loadActivity(for number: Int, force: Bool = false) {
        guard let repo, let issue = issues.first(where: { $0.number == number }) else { return }
        if !force, activity[number] != nil, activityLoadedAt[number] == issue.updatedAt { return }
        guard !loadingActivity.contains(number) else { return }
        loadingActivity.insert(number)
        let client = self.client
        Task { [weak self] in
            let entries = try? await client.timeline(for: repo, issue: number)
            guard let self, repo == self.repo else { return }
            if let entries {
                let items = ActivityBuilder.items(from: entries)
                self.activity[number] = items
                self.activityChangedAt[number] = Date()
                self.activityLoadedAt[number] = issue.updatedAt
                self.loadCommitMessages(for: items, in: repo)
            }
            self.loadingActivity.remove(number)
        }
    }

    /// Loads the text of every comment in the repository, for the glyphs
    /// they mention. Pages that haven't changed come from the ETag cache.
    private func loadCommentBodies(for repo: GitHubRepo) {
        let client = self.client
        Task { [weak self] in
            guard let comments = try? await client.issueComments(for: repo) else { return }
            guard let self, repo == self.repo else { return }
            var bodies: [Int: [String]] = [:]
            for comment in comments {
                guard let number = comment.issueNumber, let body = comment.body else { continue }
                bodies[number, default: []].append(body)
            }
            self.commentBodiesLoadedAt = Date()
            if bodies != self.commentBodies { self.commentBodies = bodies }
        }
    }

    private func loadCommitMessages(for items: [ActivityItem], in repo: GitHubRepo) {
        let commits = items.compactMap { item -> CommitRef? in
            guard case .event(let event) = item else { return nil }
            switch event.kind {
            case .referenced(let commit): return commit
            case .closed(_, let commit?): return commit
            default: return nil
            }
        }
        let client = self.client
        for commit in commits where requestedCommits.insert(commit.sha).inserted {
            guard let url = commit.apiURL else { continue }
            Task { [weak self] in
                guard let message = try? await client.commitMessage(at: url) else { return }
                self?.commitMessages[commit.sha] = message
            }
        }
    }

    // MARK: - Auth

    var gitHubCLIAvailable: Bool { TokenStore.gitHubCLIPath() != nil }

    func useGitHubCLI() {
        Defaults.useGitHubCLI = true
        Task {
            guard let token = await TokenStore.gitHubCLIToken() else {
                showAlert(
                    "No gh login found",
                    "Run “gh auth login” in Terminal, then try again."
                )
                return
            }
            TokenStore.deleteKeychainToken()
            client.token = token
            tokenSource = .gitHubCLI
            tokenResolved = true
            phase = .loading
            reload()
        }
    }

    func pasteToken() {
        let alert = NSAlert()
        alert.messageText = "Paste a GitHub token"
        alert.informativeText = "Use a fine-grained token with read access to Issues for your font repositories, or a classic token with the “repo” scope. It is stored in your Keychain."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "github_pat_…"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        present(alert) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            let token = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { return }
            TokenStore.saveKeychainToken(token)
            self.client.token = token
            self.tokenSource = .keychain
            self.tokenResolved = true
            self.phase = .loading
            self.reload()
        }
    }

    func openTokenPage() {
        NSWorkspace.shared.open(TokenStore.createTokenURL)
    }

    func signOut() {
        TokenStore.deleteKeychainToken()
        Defaults.useGitHubCLI = false
        client.token = nil
        tokenSource = nil
        tokenResolved = true
        reload()
    }

    // MARK: - Repository

    func chooseRepository() {
        guard let fontURL else { return }
        let alert = NSAlert()
        alert.messageText = "Choose a GitHub repository"
        alert.informativeText = "Enter owner/repository or a GitHub URL. It is remembered for \(fontURL.lastPathComponent)."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "owner/repository"
        field.stringValue = repo?.description ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "Use Repository")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        present(alert) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            guard let chosen = GitHubRepo(string: field.stringValue) else {
                self.showAlert("That isn’t a GitHub repository", "Enter it as owner/repository, e.g. googlefonts/glyphsLib.")
                return
            }
            Defaults.setRepositoryOverride(chosen, for: fontURL)
            self.resolveRepository(font: self.currentFont)
        }
    }

    func useDetectedRepository() {
        guard let fontURL else { return }
        Defaults.setRepositoryOverride(nil, for: fontURL)
        resolveRepository(font: currentFont)
    }

    func openRepositoryOnGitHub() {
        if let repo { NSWorkspace.shared.open(repo.issuesURL) }
    }

    // MARK: - Issues

    var selectedIssue: GitHubIssue? {
        selectedIssueNumber.flatMap { number in issues.first { $0.number == number } }
    }

    /// Issues matching every filter except the open/closed state.
    private var issuesMatchingFilters: [GitHubIssue] {
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        return issues.filter { issue in
            if !selectedLabels.isEmpty, !issue.labels.contains(where: { selectedLabels.contains($0.name) }) { return false }
            if !matches(issue, assignee: assigneeFilter) || !matches(issue, milestone: milestoneFilter) { return false }
            if currentGlyphOnly, currentGlyph != nil, relatedMentions(of: issue).isEmpty { return false }
            if !query.isEmpty, !matches(issue, query: query) { return false }
            return true
        }
    }

    var filteredIssues: [GitHubIssue] {
        sorted(issuesMatchingFilters.filter { stateFilter == .open ? $0.isOpen : !$0.isOpen })
    }

    /// In `sortOrder`; ties go to the higher number, the newer issue.
    private func sorted(_ list: [GitHubIssue]) -> [GitHubIssue] {
        func by<T: Comparable>(_ key: (GitHubIssue) -> T, descending: Bool) -> [GitHubIssue] {
            list.sorted { a, b in
                let (x, y) = (key(a), key(b))
                if x != y { return descending ? x > y : x < y }
                return a.number > b.number
            }
        }
        switch sortOrder {
        case .newest: return by(\.createdAt, descending: true)
        case .oldest: return by(\.createdAt, descending: false)
        case .recentlyUpdated: return by(\.updatedAt, descending: true)
        case .leastRecentlyUpdated: return by(\.updatedAt, descending: false)
        case .mostCommented: return by(\.comments, descending: true)
        case .leastCommented: return by(\.comments, descending: false)
        }
    }

    /// Labels, assignee or milestone are filtered by (not search, state or
    /// the current glyph, which show elsewhere).
    var hasFilters: Bool {
        !selectedLabels.isEmpty || assigneeFilter != .anyone || milestoneFilter != .any
    }

    func clearFilters() {
        selectedLabels = []
        assigneeFilter = .anyone
        milestoneFilter = .any
    }

    private func matches(_ issue: GitHubIssue, assignee filter: AssigneeFilter) -> Bool {
        switch filter {
        case .anyone: return true
        case .nobody: return issue.assignees.isEmpty
        case .me: return viewerLogin.map { isAssigned($0, to: issue) } ?? false
        case .user(let login): return isAssigned(login, to: issue)
        }
    }

    private func matches(_ issue: GitHubIssue, milestone filter: MilestoneFilter) -> Bool {
        switch filter {
        case .any: return true
        case .none: return issue.milestone == nil
        case .milestone(let number): return issue.milestone?.number == number
        }
    }

    func isAssigned(_ login: String, to issue: GitHubIssue) -> Bool {
        issue.assignees.contains { $0.login.caseInsensitiveCompare(login) == .orderedSame }
    }

    /// All issues in the selected state, ignoring the other filters.
    var stateTotal: Int {
        issues.filter { stateFilter == .open ? $0.isOpen : !$0.isOpen }.count
    }

    var counts: (open: Int, closed: Int) {
        let matching = issuesMatchingFilters
        let open = matching.filter(\.isOpen).count
        return (open, matching.count - open)
    }

    /// The repository's labels, and any an issue has that weren't loaded.
    var allLabels: [GitHubLabel] {
        var byName: [String: GitHubLabel] = [:]
        for label in repositoryLabels + issues.flatMap(\.labels) where byName[label.name] == nil { byName[label.name] = label }
        return byName.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// People to assign or filter by: those who can be assigned, and anyone
    /// assigned now.
    var allAssignees: [GitHubUser] {
        var byLogin: [String: GitHubUser] = [:]
        for user in assignableUsers + issues.flatMap(\.assignees) where byLogin[user.login.lowercased()] == nil {
            byLogin[user.login.lowercased()] = user
        }
        return byLogin.values.sorted { $0.login.localizedCaseInsensitiveCompare($1.login) == .orderedAscending }
    }

    /// The milestones, and any an issue is in that weren't loaded: open ones
    /// first, soonest due first (those without a date after them).
    var allMilestones: [GitHubMilestone] {
        var byNumber: [Int: GitHubMilestone] = [:]
        for milestone in milestones + issues.compactMap(\.milestone) where byNumber[milestone.number] == nil {
            byNumber[milestone.number] = milestone
        }
        return byNumber.values.sorted { a, b in
            if a.isOpen != b.isOpen { return a.isOpen }
            switch (a.dueOn, b.dueOn) {
            case let (x?, y?) where x != y: return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.title.localizedStandardCompare(b.title) == .orderedAscending
            }
        }
    }

    private func matches(_ issue: GitHubIssue, query: String) -> Bool {
        if query.hasPrefix("/") {
            let name = String(query.dropFirst())
            if GlyphMentions.isPattern(name) {
                return mentions(of: issue).contains { GlyphMentions.name($0.name.lowercased(), matches: name + "*") }
            }
            return mentions(of: issue).contains { $0.name.lowercased().hasPrefix(name) }
        }
        let number = query.hasPrefix("#") ? String(query.dropFirst()) : query
        if let n = Int(number), issue.number == n { return true }
        if issue.title.lowercased().contains(query) { return true }
        if issue.body?.lowercased().contains(query) == true { return true }
        return issue.labels.contains { $0.name.lowercased().contains(query) }
    }

    func toggleLabel(_ name: String) {
        if selectedLabels.contains(name) { selectedLabels.remove(name) } else { selectedLabels.insert(name) }
    }

    func select(_ number: Int?) {
        isComposingIssue = false
        // Back in the list, the highlight is on the issue just left.
        if let highlight = number ?? selectedIssueNumber { highlightedIssueNumber = highlight }
        // Focus on something that goes away returns to the list. Going from
        // issue to issue, it stays in the comment box (or on its buttons).
        if let field = focusedField {
            let stays = number == nil
                ? !Field.issueFields.contains(field) && !Field.formFields.contains(field)
                : (Field.issueFields.contains(field) && !Field.editFields.contains(field)) || field == .search
            if !stays { focusedField = nil }
        }
        if number != selectedIssueNumber {
            editingComment = nil
            editingIssue = nil
        }
        selectedIssueNumber = number
    }

    /// The issue with the next lower (`step` < 0) or higher number, whatever
    /// its state or the filters. Pull requests share the numbering and are
    /// skipped.
    func adjacentIssue(to number: Int, step: Int) -> GitHubIssue? {
        if step < 0 {
            return issues.filter { $0.number < number }.max { $0.number < $1.number }
        }
        return issues.filter { $0.number > number }.min { $0.number < $1.number }
    }

    // MARK: - Commenting, closing and reopening

    /// Writing needs a token; GitHub decides whether it may write issues.
    var canChangeIssues: Bool { tokenSource != nil }

    private enum StateChange {
        case close(CloseReason)
        case reopen
    }

    func draft(for issue: GitHubIssue) -> String {
        commentDrafts[issue.number] ?? ""
    }

    func hasDraft(for issue: GitHubIssue) -> Bool {
        !draft(for: issue).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func postComment(on issue: GitHubIssue) {
        guard hasDraft(for: issue), !isUploadingImages(into: .comment(issue.number)) else { return }
        submit(issue, comment: draft(for: issue), change: nil)
    }

    /// Closes the issue; with `postingDraft`, the unsent comment goes first
    /// (GitHub's “Close with comment”).
    func close(_ issue: GitHubIssue, reason: CloseReason, postingDraft: Bool = false) {
        submit(issue, comment: postingDraft && hasDraft(for: issue) ? draft(for: issue) : nil, change: .close(reason))
    }

    func reopen(_ issue: GitHubIssue, postingDraft: Bool = false) {
        submit(issue, comment: postingDraft && hasDraft(for: issue) ? draft(for: issue) : nil, change: .reopen)
    }

    private func submit(_ issue: GitHubIssue, comment: String?, change: StateChange?) {
        guard let repo, !updatingIssues.contains(issue.number) else { return }
        // A comment would go out with “![Uploading …]()” in it.
        if comment != nil, isUploadingImages(into: .comment(issue.number)) { return }
        let number = issue.number
        updatingIssues.insert(number)
        actionError = nil
        let client = self.client
        Task { [weak self] in
            do {
                if let comment {
                    try await client.addComment(comment, toIssue: number, in: repo)
                    self?.commentDrafts[number] = nil
                    // The Comment button is disabled again; back to the box.
                    if self?.focusedField == .postComment, self?.selectedIssueNumber == number {
                        self?.focusedField = .comment
                    }
                }
                let updated: GitHubIssue
                switch change {
                case .close(let reason)?: updated = try await client.close(issue: number, in: repo, reason: reason)
                case .reopen?: updated = try await client.reopen(issue: number, in: repo)
                case nil: updated = try await client.issue(number, in: repo)
                }
                guard let self, repo == self.repo else { return }
                if let index = self.issues.firstIndex(where: { $0.number == number }) {
                    self.issues[index] = updated
                }
                // Our own change isn't new activity.
                self.markSeen(number)
                self.loadActivity(for: number, force: true)
            } catch {
                guard let self, repo == self.repo else { return }
                self.actionError = ActionError(number: number, message: self.describeChangeError(error, repo: repo))
                // A comment may have gone through before the close failed.
                self.loadActivity(for: number, force: true)
            }
            self?.updatingIssues.remove(number)
        }
    }

    /// Puts the selected glyphs' names in the draft at its caret, which
    /// then follows them, in the current master (`@Bold/a`) when
    /// `mentionsLayer` is on; with `focusing`, the draft takes the
    /// keyboard. A draft not on screen gets them at its end.
    func insertSelectedGlyphs(into target: DraftTarget, focusing: Bool) {
        guard !selectedGlyphs.isEmpty else { return }
        let master = mentionsLayer ? currentMaster?.written : nil
        if let textView = ComposerTextView.textView(for: target) {
            textView.insertMention(of: selectedGlyphs, master: master, focusing: focusing)
        } else {
            let text = text(of: target)
            let end = NSRange(location: (text as NSString).length, length: 0)
            setText(text + GlyphMentions.insertion(of: selectedGlyphs, master: master, replacing: end, in: text), of: target)
        }
    }

    /// The master shown in Glyphs, which the glyph button names with
    /// `mentionsLayer`.
    var currentMaster: FontMaster? {
        masters.first { $0.id == masterID }
    }

    static func slashed(_ names: [String]) -> String {
        names.map { "/" + $0 }.joined()
    }

    // MARK: - New issue

    func startNewIssue() {
        newIssueError = nil
        isComposingIssue = true
        focusedField = newIssueTitle.isEmpty ? .newIssueTitle : .newIssueBody
    }

    /// Leaves the form; what was typed is kept for next time.
    func cancelNewIssue() {
        isComposingIssue = false
        if let field = focusedField, Field.formFields.contains(field) || field == .insertGlyphs { focus(nil) }
    }

    var canCreateIssue: Bool {
        !newIssueTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isCreatingIssue
            && !isUploadingImages(into: .newIssue)
    }

    func toggleNewIssueLabel(_ name: String) {
        if newIssueLabels.contains(name) { newIssueLabels.remove(name) } else { newIssueLabels.insert(name) }
    }

    func createIssue() {
        guard let repo, canCreateIssue else { return }
        let title = newIssueTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = newIssueBody
        let labels = newIssueLabels.sorted()
        isCreatingIssue = true
        newIssueError = nil
        let client = self.client
        Task { [weak self] in
            do {
                let created = try await client.createIssue(title: title, body: body, labels: labels, in: repo)
                guard let self, repo == self.repo else { return }
                self.issues.removeAll { $0.number == created.number }
                let index = self.issues.firstIndex { $0.number < created.number } ?? self.issues.endIndex
                self.issues.insert(created, at: index)
                self.newIssueTitle = ""
                self.newIssueBody = ""
                self.newIssueLabels = []
                self.stateFilter = .open
                self.select(created.number)
            } catch {
                guard let self, repo == self.repo else { return }
                self.newIssueError = self.describeChangeError(error, repo: repo)
            }
            self?.isCreatingIssue = false
        }
    }

    // MARK: - Keyboard

    /// Acts on a key the panel passed on (IssuesPanel); false leaves it to
    /// the focused view or Glyphs.
    func handle(_ key: PanelKey, wide: Bool) -> Bool {
        if case .refresh = key {
            guard repo != nil, !isRefreshing else { return false }
            reload()
            return true
        }
        guard phase == .ready else { return false }
        switch key {
        case .tab(let backward):
            moveFocus(forward: !backward)
            return true
        case .arrow(let step, let inField):
            if inField {
                // ↓ from the search field goes on to the results.
                guard focusedField == .search, step > 0 else { return false }
                focus(nil)
                if selectedIssueNumber == nil, highlightedIssue == nil {
                    highlightedIssueNumber = filteredIssues.first?.number
                }
                return true
            }
            // On a button there is nothing to move through.
            guard focusedField == nil else { return true }
            return moveInList(by: step)
        case .sideways(let step):
            guard focusedField == .stateFilter else { return false }
            stateFilter = step < 0 ? .open : .closed
            return true
        case .confirm:
            if let field = focusedField { return activate(field) }
            return openOrReply()
        case .space:
            guard let field = focusedField else { return false }
            return activate(field)
        case .escape:
            return stepBack()
        case .find:
            if !wide, selectedIssueNumber != nil || isComposingIssue { select(nil) }
            focus(.search)
            return true
        case .newIssue:
            startNewIssue()
            return true
        case .closeOrReopen:
            guard let issue = selectedIssue, !isComposingIssue, canChangeIssues else { return false }
            if issue.isOpen {
                close(issue, reason: .completed, postingDraft: true)
            } else {
                reopen(issue, postingDraft: true)
            }
            return true
        case .refresh:
            return false
        }
    }

    /// Moves keyboard focus to a field or button, or (nil) to the list.
    func focus(_ field: Field?) {
        focusedField = field
        // Text fields take the keyboard themselves; for the list and the
        // buttons, no text field may keep it.
        if field?.takesText != true { window?.makeFirstResponder(nil) }
    }

    /// When the panel is opened from the menu: the list has the keyboard.
    func focusList() {
        focus(nil)
        if selectedIssueNumber == nil, highlightedIssue == nil {
            highlightedIssueNumber = filteredIssues.first?.number
        }
    }

    /// Whether `field` has focus, for the field's own focus state to follow.
    func focusBinding(for field: Field) -> Binding<Bool> {
        Binding(
            get: { self.focusedField == field },
            set: { focused in
                if focused {
                    self.focusedField = field
                } else if self.focusedField == field {
                    self.focusedField = nil
                }
            }
        )
    }

    /// Hands a menu request to the menu button it is for, once.
    func takeMenuRequest(_ field: Field) -> Bool {
        guard menuRequest == field else { return false }
        menuRequest = nil
        return true
    }

    /// The highlighted issue, if it is in the list as shown.
    var highlightedIssue: GitHubIssue? {
        highlightedIssueNumber.flatMap { number in filteredIssues.first { $0.number == number } }
    }

    /// The stops Tab and ⇧Tab go round, in order. Choosing an issue: the
    /// list, then the controls above it. With an issue open: the list, its
    /// title and description or a comment being edited, the comment box and
    /// its buttons. A new issue: its fields and Create. Stops that are
    /// disabled or not on screen are skipped (`isTabStop`).
    private var tabOrder: [Field?] {
        if isComposingIssue {
            return [.newIssueTitle, .newIssueBody, .insertGlyphs, .createIssue]
        }
        if selectedIssueNumber != nil {
            return [nil, .issueTitle, .issueBody, .editComment, .comment, .insertGlyphs, .postComment]
        }
        return [nil, .stateFilter, .glyphFilter, .filters, .search, .newIssue, .refresh, .repository]
    }

    /// Whether Tab stops at `field` now: it is shown and can be used.
    private func isTabStop(_ field: Field?) -> Bool {
        guard let field else { return true }
        switch field {
        case .glyphFilter:
            return currentGlyph != nil || currentGlyphOnly
        case .refresh:
            return !isRefreshing
        case .issueTitle, .issueBody:
            return editingIssue != nil && editingIssue?.number == selectedIssueNumber
        case .editComment:
            return editingComment != nil && editingComment?.issue == selectedIssueNumber
        case .comment:
            return canChangeIssues
        case .insertGlyphs:
            // Shown only with glyphs selected; useless next to a disabled box.
            return !selectedGlyphs.isEmpty && (isComposingIssue || canChangeIssues)
        case .postComment:
            // Disabled until there is something to post.
            guard let issue = selectedIssue else { return false }
            return canChangeIssues && hasDraft(for: issue) && !updatingIssues.contains(issue.number)
                && !isUploadingImages(into: .comment(issue.number))
        case .createIssue:
            return canChangeIssues && canCreateIssue
        default:
            return true
        }
    }

    private func moveFocus(forward: Bool) {
        let order = tabOrder
        // From where focus is; from outside the order, Tab starts at the
        // beginning and ⇧Tab at the end.
        var index = order.firstIndex(of: focusedField) ?? (forward ? order.count - 1 : 0)
        for _ in order.indices {
            index = (index + (forward ? 1 : order.count - 1)) % order.count
            guard isTabStop(order[index]) else { continue }
            let next = order[index]
            focus(next)
            if next == nil, selectedIssueNumber == nil, !isComposingIssue, highlightedIssue == nil {
                highlightedIssueNumber = filteredIssues.first?.number
            }
            return
        }
    }

    /// ↑ and ↓ on the list: with an issue open they open the one above or
    /// below; otherwise they move the highlight, which Return opens. Both
    /// stop at the ends.
    private func moveInList(by step: Int) -> Bool {
        guard !isComposingIssue else { return false }
        let list = filteredIssues
        if selectedIssueNumber != nil {
            if let next = neighbor(of: selectedIssueNumber, by: step, in: list) { select(next) }
        } else if let next = neighbor(of: highlightedIssueNumber, by: step, in: list) {
            highlightedIssueNumber = next
        }
        return true
    }

    private func neighbor(of number: Int?, by step: Int, in list: [GitHubIssue]) -> Int? {
        if let number, let index = list.firstIndex(where: { $0.number == number }) {
            return list.indices.contains(index + step) ? list[index + step].number : nil
        }
        // Nothing reached yet, or filtered out: start from an end.
        return (step > 0 ? list.first : list.last)?.number
    }

    /// Return on the list: opens the highlighted issue, or, with an issue
    /// open, goes to its comment box.
    private func openOrReply() -> Bool {
        guard !isComposingIssue else { return false }
        if selectedIssueNumber == nil {
            guard let issue = highlightedIssue else { return false }
            select(issue.number)
            return true
        }
        guard canChangeIssues else { return false }
        focus(.comment)
        return true
    }

    /// Return or Space on a focused button presses it.
    private func activate(_ field: Field) -> Bool {
        switch field {
        case .stateFilter:
            stateFilter = stateFilter == .open ? .closed : .open
        case .glyphFilter:
            if currentGlyph != nil || currentGlyphOnly { currentGlyphOnly.toggle() }
        case .filters, .repository:
            menuRequest = field
        case .newIssue:
            startNewIssue()
        case .refresh:
            if !isRefreshing { reload() }
        case .insertGlyphs:
            if isComposingIssue {
                insertSelectedGlyphs(into: .newIssue, focusing: false)
            } else if let number = selectedIssueNumber {
                insertSelectedGlyphs(into: .comment(number), focusing: false)
            }
        case .postComment:
            if let issue = selectedIssue { postComment(on: issue) }
        case .createIssue:
            createIssue()
        case .search, .issueTitle, .issueBody, .editComment, .comment, .newIssueTitle, .newIssueBody:
            return false
        }
        return true
    }

    /// Esc outside text fields steps back: out of an edit, a new issue or
    /// an open issue to choosing one; from a button to the list.
    private func stepBack() -> Bool {
        if editingIssue != nil {
            cancelEditingIssue()
            return true
        }
        if editingComment != nil {
            cancelEditing()
            return true
        }
        if isComposingIssue {
            cancelNewIssue()
            return true
        }
        if selectedIssueNumber != nil {
            select(nil)
            focus(nil)
            return true
        }
        guard focusedField != nil else { return false }
        focus(nil)
        return true
    }

    // MARK: - Editing, labelling and deleting issues

    /// Whether the signed-in account may change the issue's title and
    /// description: its author may, and so may anyone with write access.
    func canEdit(_ issue: GitHubIssue) -> Bool {
        guard canChangeIssues else { return false }
        return canWriteRepository || isViewer(issue.user)
    }

    /// Labelling and assigning take triage or write access, even on your
    /// own issues.
    var canEditLabels: Bool { canChangeIssues && canTriageRepository }
    var canEditAssignees: Bool { canChangeIssues && canTriageRepository }

    /// Milestones take write access: GitHub drops the change silently for
    /// anyone else.
    var canSetMilestone: Bool { canChangeIssues && canWriteRepository }

    /// Only admins may delete issues (and in an organization only where its
    /// owners allow it, which GitHub doesn't tell; it refuses otherwise).
    var canDeleteIssues: Bool { canChangeIssues && canAdministerRepository }

    private func isViewer(_ user: GitHubUser?) -> Bool {
        guard let viewerLogin, let login = user?.login else { return false }
        return login.caseInsensitiveCompare(viewerLogin) == .orderedSame
    }

    /// Opens the issue's title and description for editing, in place.
    func startEditing(_ issue: GitHubIssue) {
        guard canEdit(issue) else { return }
        if selectedIssueNumber != issue.number { select(issue.number) }
        isComposingIssue = false
        editingComment = nil
        editingIssue = IssueEdit(number: issue.number, title: issue.title, body: issue.body ?? "")
        focusedField = .issueTitle
    }

    func cancelEditingIssue() {
        editingIssue = nil
        if focusedField == .issueTitle || focusedField == .issueBody { focus(nil) }
    }

    var canSaveIssueEdit: Bool {
        guard let edit = editingIssue else { return false }
        return !isSavingIssue && !isUploadingImages(into: .issueEdit(edit.number))
            && !edit.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Sends what changed of the title and description; nothing changed
    /// just ends the edit.
    func saveIssueEdit() {
        guard let repo, let edit = editingIssue, canSaveIssueEdit,
              let issue = issues.first(where: { $0.number == edit.number }) else { return }
        let title = edit.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let newTitle = title == issue.title ? nil : title
        let newBody = edit.body == (issue.body ?? "") ? nil : edit.body
        guard newTitle != nil || newBody != nil else {
            cancelEditingIssue()
            return
        }
        isSavingIssue = true
        actionError = nil
        let client = self.client
        Task { [weak self] in
            let result: Result<GitHubIssue, Error>
            do {
                result = .success(try await client.editIssue(edit.number, title: newTitle, body: newBody, in: repo))
            } catch {
                result = .failure(error)
            }
            guard let self else { return }
            self.isSavingIssue = false
            guard repo == self.repo else { return }
            switch result {
            case .success(let updated):
                self.store(updated)
                if self.editingIssue?.number == edit.number { self.cancelEditingIssue() }
                // A new title shows in the activity.
                self.loadActivity(for: edit.number, force: true)
            case .failure(let error):
                self.actionError = ActionError(number: edit.number, message: self.describeChangeError(error, repo: repo))
            }
        }
    }

    /// Adds the label to the issue, or takes it off.
    func toggleLabel(_ name: String, on issue: GitHubIssue) {
        guard canEditLabels, let current = issues.first(where: { $0.number == issue.number }) else { return }
        var names = current.labels.map(\.name)
        if let index = names.firstIndex(of: name) {
            names.remove(at: index)
        } else {
            names.append(name)
        }
        let number = issue.number
        change(number, .labels) { client, repo in
            try await client.setLabels(names, onIssue: number, in: repo)
            return try await client.issue(number, in: repo)
        }
    }

    /// Assigns the person to the issue, or unassigns them.
    func toggleAssignee(_ login: String, on issue: GitHubIssue) {
        guard canEditAssignees, let current = issues.first(where: { $0.number == issue.number }) else { return }
        let assigned = isAssigned(login, to: current)
        let number = issue.number
        change(number, .assignees) { client, repo in
            assigned
                ? try await client.removeAssignees([login], fromIssue: number, in: repo)
                : try await client.addAssignees([login], toIssue: number, in: repo)
        }
    }

    /// Puts the issue in the milestone, or (nil) in none.
    func setMilestone(_ milestone: GitHubMilestone?, on issue: GitHubIssue) {
        guard canSetMilestone, let current = issues.first(where: { $0.number == issue.number }),
              current.milestone?.number != milestone?.number else { return }
        let number = issue.number
        change(number, .milestone) { client, repo in
            try await client.setMilestone(milestone?.number, onIssue: number, in: repo)
        }
    }

    /// Runs a change of the issue's labels, assignees or milestone, unless
    /// one is under way, and shows the issue as GitHub sends it back.
    private func change(_ number: Int, _ aspect: Aspect, _ operation: @escaping (GitHubClient, GitHubRepo) async throws -> GitHubIssue) {
        guard let repo, changingIssues[number] == nil else { return }
        changingIssues[number] = aspect
        actionError = nil
        let client = self.client
        Task { [weak self] in
            let result: Result<GitHubIssue, Error>
            do {
                result = .success(try await operation(client, repo))
            } catch {
                result = .failure(error)
            }
            guard let self else { return }
            self.changingIssues[number] = nil
            guard repo == self.repo else { return }
            switch result {
            case .success(let updated):
                self.store(updated)
                self.loadActivity(for: number, force: true)
            case .failure(let error):
                self.report(self.describeChangeError(error, repo: repo), about: number)
            }
        }
    }

    /// Asks, then deletes the issue on GitHub.
    func delete(_ issue: GitHubIssue) {
        guard repo != nil, canDeleteIssues, let nodeID = issue.nodeID else { return }
        let alert = NSAlert()
        alert.messageText = "Delete issue #\(issue.number)?"
        alert.informativeText = "“\(issue.title)” and its comments are removed from GitHub for everyone. This can’t be undone."
        alert.alertStyle = .warning
        // As for comments: the default button, so Return deletes and Esc cancels.
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        let number = issue.number
        present(alert) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn, let repo = self.repo else { return }
            self.deletingIssues.insert(number)
            self.actionError = nil
            let client = self.client
            Task { [weak self] in
                var failure: Error?
                do {
                    try await client.deleteIssue(nodeID: nodeID)
                } catch {
                    failure = error
                }
                guard let self else { return }
                self.deletingIssues.remove(number)
                guard repo == self.repo else { return }
                if let failure {
                    self.report(self.describeDeleteError(failure, repo: repo), about: number)
                } else {
                    self.remove(number)
                }
            }
        }
    }

    /// Takes a deleted issue out; if it was open, back to the list, on the
    /// issue below it (or above, at the end).
    private func remove(_ number: Int) {
        if selectedIssueNumber == number {
            let list = filteredIssues
            let neighbor = list.firstIndex { $0.number == number }.flatMap { index in
                list.indices.contains(index + 1) ? list[index + 1] : (index > 0 ? list[index - 1] : nil)
            }
            select(nil)
            focus(nil)
            highlightedIssueNumber = neighbor?.number
        }
        issues.removeAll { $0.number == number }
        activity[number] = nil
        activityLoadedAt[number] = nil
        activityChangedAt[number] = nil
        commentDrafts[number] = nil
        if editingIssue?.number == number { editingIssue = nil }
        if editingComment?.issue == number { editingComment = nil }
        if actionError?.number == number { actionError = nil }
    }

    /// Puts an issue GitHub sent back in place of the one shown. Our own
    /// change isn't new activity.
    private func store(_ updated: GitHubIssue) {
        if let index = issues.firstIndex(where: { $0.number == updated.number }) {
            issues[index] = updated
        }
        markSeen(updated.number)
    }

    /// A failed change shows above the issue when it is open; otherwise
    /// (changed from the list) in an alert.
    private func report(_ message: String, about number: Int) {
        if selectedIssueNumber == number {
            actionError = ActionError(number: number, message: message)
        } else {
            showAlert("Couldn’t change #\(number)", message)
        }
    }

    // MARK: - Editing and deleting comments

    /// Whether the signed-in account may edit and delete the comment: its
    /// author may, and so may anyone with write access to the repository.
    func canModify(_ comment: ActivityComment) -> Bool {
        guard canChangeIssues, comment.commentID != nil else { return false }
        return canWriteRepository || isViewer(comment.author)
    }

    func startEditing(_ comment: ActivityComment, on issue: GitHubIssue) {
        guard let id = comment.commentID else { return }
        editingIssue = nil
        editingComment = CommentEdit(issue: issue.number, commentID: id, text: comment.body ?? "")
        focusedField = .editComment
    }

    func cancelEditing() {
        editingComment = nil
        if focusedField == .editComment { focus(nil) }
    }

    var canSaveEdit: Bool {
        guard let edit = editingComment else { return false }
        return !isSavingComment && !isUploadingImages(into: .edit(edit.commentID))
            && !edit.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func saveEdit() {
        guard let repo, let edit = editingComment, canSaveEdit else { return }
        isSavingComment = true
        actionError = nil
        let client = self.client
        Task { [weak self] in
            do {
                try await client.editComment(edit.commentID, body: edit.text, in: repo)
                guard let self, repo == self.repo else { return }
                if self.editingComment?.commentID == edit.commentID { self.cancelEditing() }
                self.loadActivity(for: edit.issue, force: true)
            } catch {
                guard let self, repo == self.repo else { return }
                self.actionError = ActionError(number: edit.issue, message: self.describeChangeError(error, repo: repo))
            }
            self?.isSavingComment = false
        }
    }

    /// Asks, then deletes the comment on GitHub.
    func delete(_ comment: ActivityComment, on issue: GitHubIssue) {
        guard repo != nil, let id = comment.commentID else { return }
        let alert = NSAlert()
        alert.messageText = "Delete this comment?"
        alert.informativeText = "It is removed from #\(issue.number) on GitHub. This can’t be undone."
        alert.alertStyle = .warning
        // The default button, so Return deletes and Esc cancels. (Marked as
        // destructive, NSAlert would take Return away from it.)
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        let number = issue.number
        present(alert) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn, let repo = self.repo else { return }
            if self.editingComment?.commentID == id { self.cancelEditing() }
            self.deletingComments.insert(id)
            self.actionError = nil
            let client = self.client
            Task { [weak self] in
                do {
                    try await client.deleteComment(id, in: repo)
                    guard let self, repo == self.repo else { return }
                    self.activity[number]?.removeAll { $0.id == comment.id }
                    self.activityChangedAt[number] = Date()
                    self.refreshIssue(number, in: repo)
                } catch {
                    guard let self, repo == self.repo else { return }
                    self.actionError = ActionError(number: number, message: self.describeChangeError(error, repo: repo))
                }
                self?.deletingComments.remove(id)
            }
        }
    }

    // MARK: - Task lists

    /// Whether clicking a task list box in the description checks it off:
    /// as on GitHub, for whoever may edit the issue.
    func canCheckTasks(of issue: GitHubIssue) -> Bool {
        canEdit(issue) && editingIssue?.number != issue.number
    }

    func canCheckTasks(of comment: ActivityComment) -> Bool {
        canModify(comment) && (comment.commentID == nil || editingComment?.commentID != comment.commentID)
    }

    /// How many of the tasks in the description are done, as the issue
    /// list on GitHub shows it; nil without a task list.
    func taskProgress(of issue: GitHubIssue) -> (done: Int, total: Int)? {
        let progress: (done: Int, total: Int)
        if let cached = taskProgressCache[issue.number], cached.body == issue.body {
            progress = cached.progress
        } else {
            progress = MarkdownParser.taskProgress(in: issue.body ?? "")
            taskProgressCache[issue.number] = (issue.body, progress)
        }
        return progress.total > 0 ? progress : nil
    }

    /// The boxes clicked in the text that are still being saved.
    func pendingTasks(in target: TaskTarget) -> [Int: Bool] {
        taskChanges[target]?.mapValues(\.checked) ?? [:]
    }

    /// Checks or unchecks task number `ordinal` of the text (`markdown`, as
    /// shown) and saves it. It shows checked at once; boxes clicked while
    /// one is saved go to GitHub together after it.
    func setTask(_ ordinal: Int, checked: Bool, in target: TaskTarget, of markdown: String, issue number: Int) {
        let tasks = MarkdownParser.tasks(in: markdown)
        guard tasks.indices.contains(ordinal) else { return }
        taskChanges[target, default: [:]][ordinal] = TaskChange(checked: checked, text: tasks[ordinal].text)
        saveTasks(in: target, issue: number)
    }

    private struct TaskConflict: Error {}

    /// Saves the clicked boxes into the text as it is on GitHub now, so that
    /// an edit made meanwhile isn't lost. If the tasks there aren't the
    /// ones clicked any more, nothing is saved and the text is shown anew.
    private func saveTasks(in target: TaskTarget, issue number: Int) {
        guard let repo, !savingTasks.contains(target) else { return }
        savingTasks.insert(target)
        actionError = nil
        let client = self.client
        Task { [weak self] in
            while let self, repo == self.repo, let changes = self.taskChanges[target], !changes.isEmpty {
                do {
                    switch target {
                    case .issue:
                        let current = try await client.issue(number, in: repo)
                        let body = try Self.applying(changes, to: current.body ?? "")
                        let updated = body == current.body ? current : try await client.editIssue(number, body: body, in: repo)
                        if repo == self.repo { self.store(updated) }
                    case .comment(let id):
                        let current = try await client.comment(id, in: repo)
                        let body = try Self.applying(changes, to: current.body ?? "")
                        let updated = body == current.body ? current : try await client.editComment(id, body: body, in: repo)
                        if repo == self.repo { self.store(updated, on: number) }
                    }
                    // Those sent are saved, unless clicked again meanwhile.
                    for (ordinal, change) in changes where self.taskChanges[target]?[ordinal] == change {
                        self.taskChanges[target]?[ordinal] = nil
                    }
                } catch {
                    self.taskChanges[target] = nil
                    guard repo == self.repo else { break }
                    if error is TaskConflict {
                        self.report("The text changed on GitHub meanwhile, so the task wasn’t checked off. It shows as it is now; try again.", about: number)
                        self.refreshIssue(number, in: repo)
                    } else {
                        self.report(self.describeChangeError(error, repo: repo), about: number)
                    }
                }
            }
            // After a switch of repository, the target is another one's.
            guard let self, repo == self.repo else { return }
            self.savingTasks.remove(target)
            if self.taskChanges[target]?.isEmpty == true { self.taskChanges[target] = nil }
        }
    }

    private static func applying(_ changes: [Int: TaskChange], to markdown: String) throws -> String {
        let tasks = MarkdownParser.tasks(in: markdown)
        var result = markdown
        for (ordinal, change) in changes {
            guard tasks.indices.contains(ordinal), tasks[ordinal].text == change.text,
                  let changed = MarkdownParser.settingTask(ordinal, checked: change.checked, in: result) else { throw TaskConflict() }
            result = changed
        }
        return result
    }

    /// Puts a comment GitHub sent back in place of the one shown.
    private func store(_ updated: GitHubComment, on number: Int) {
        activity[number] = activity[number]?.map { item in
            guard case .comment(let comment) = item, comment.commentID == updated.id else { return item }
            return .comment(comment.updated(from: updated))
        }
        activityChangedAt[number] = Date()
    }

    /// Fetches one issue again (its comment count changed) and its activity.
    private func refreshIssue(_ number: Int, in repo: GitHubRepo) {
        let client = self.client
        Task { [weak self] in
            let updated = try? await client.issue(number, in: repo)
            guard let self, repo == self.repo else { return }
            if let updated, let index = self.issues.firstIndex(where: { $0.number == number }) {
                self.issues[index] = updated
            }
            self.loadActivity(for: number, force: true)
        }
    }

    /// Who is signed in, and what they may do in the repository.
    private func loadAccount(for repo: GitHubRepo) {
        guard client.token != nil else {
            viewerLogin = nil
            canWriteRepository = false
            canTriageRepository = false
            canAdministerRepository = false
            return
        }
        let client = self.client
        Task { [weak self] in
            async let viewer = try? client.viewer()
            async let repository = try? client.repository(repo)
            let (login, access) = await (viewer?.login, repository)
            guard let self, repo == self.repo else { return }
            self.viewerLogin = login
            self.canWriteRepository = access?.canWrite ?? false
            self.canTriageRepository = access?.canTriage ?? false
            self.canAdministerRepository = access?.canAdminister ?? false
        }
    }

    /// The repository's labels, assignable people and milestones, for the
    /// filters, for changing issues and for suggestions. Any that can't be
    /// loaded, those on the issues stand in for.
    private func loadRepositoryDetails(for repo: GitHubRepo) {
        let client = self.client
        Task { [weak self] in
            async let labels = try? client.labels(for: repo)
            async let users = try? client.assignableUsers(for: repo)
            async let milestones = try? client.milestones(for: repo)
            let loaded = await (labels, users, milestones)
            guard let self, repo == self.repo else { return }
            if let labels = loaded.0 { self.repositoryLabels = labels }
            if let users = loaded.1 { self.assignableUsers = users }
            if let milestones = loaded.2 { self.milestones = milestones }
        }
    }

    // MARK: - Images

    func isUploadingImages(into target: DraftTarget) -> Bool {
        imageUploads.values.contains(target)
    }

    /// Starts uploading a pasted or dropped image and returns the placeholder
    /// to put in the text, which the image's markdown replaces once it is
    /// up. Nil when it can't be uploaded; the reason is shown with the draft.
    func attach(_ image: ImageAttachment, to target: DraftTarget) -> String? {
        guard let repo else { return nil }
        guard canChangeIssues else {
            report("Sign in from the repository menu to add images.", for: target)
            return nil
        }
        guard !image.isTooLarge else {
            report("\(image.fileName) is larger than 10 MB, GitHub’s limit for images.", for: target)
            return nil
        }
        var number = 1
        var placeholder = ImageAttachment.placeholder(for: image.fileName)
        while imageUploads[placeholder] != nil || text(of: target).contains(placeholder) {
            number += 1
            placeholder = ImageAttachment.placeholder(for: image.fileName, number: number)
        }
        imageUploads[placeholder] = target
        clearError(for: target)

        let client = self.client
        Task { [weak self] in
            let result: Result<URL, Error>
            do {
                result = .success(try await client.uploadImage(image, to: repo))
            } catch {
                result = .failure(error)
            }
            guard let self, repo == self.repo else { return }
            self.imageUploads[placeholder] = nil
            switch result {
            case .success(let url):
                self.replace(placeholder, with: image.markdown(url: url), in: target)
            case .failure(let error):
                // The placeholder came with a line of its own.
                if !self.replace(placeholder + "\n", with: "", in: target) {
                    self.replace(placeholder, with: "", in: target)
                }
                self.report(self.describeUploadError(error, image: image, repo: repo), for: target)
            }
        }
        return placeholder
    }

    private func text(of target: DraftTarget) -> String {
        switch target {
        case .comment(let number): return commentDrafts[number] ?? ""
        case .newIssue: return newIssueBody
        case .edit(let id): return editingComment?.commentID == id ? editingComment?.text ?? "" : ""
        case .issueEdit(let number): return editingIssue?.number == number ? editingIssue?.body ?? "" : ""
        }
    }

    /// Replaces the first `old` in the draft. False when the user has removed it.
    @discardableResult
    private func replace(_ old: String, with new: String, in target: DraftTarget) -> Bool {
        let text = text(of: target)
        guard let range = text.range(of: old) else { return false }
        setText(text.replacingCharacters(in: range, with: new), of: target)
        return true
    }

    private func setText(_ text: String, of target: DraftTarget) {
        switch target {
        case .comment(let number): commentDrafts[number] = text
        case .newIssue: newIssueBody = text
        case .edit: editingComment?.text = text
        case .issueEdit: editingIssue?.body = text
        }
    }

    private func report(_ message: String, for target: DraftTarget) {
        switch target {
        case .comment(let number): actionError = ActionError(number: number, message: message)
        case .newIssue: newIssueError = message
        case .edit: if let number = editingComment?.issue { actionError = ActionError(number: number, message: message) }
        case .issueEdit(let number): actionError = ActionError(number: number, message: message)
        }
    }

    private func clearError(for target: DraftTarget) {
        switch target {
        case .comment(let number): if actionError?.number == number { actionError = nil }
        case .newIssue: newIssueError = nil
        case .edit: if actionError?.number == editingComment?.issue { actionError = nil }
        case .issueEdit(let number): if actionError?.number == number { actionError = nil }
        }
    }

    private func describeUploadError(_ error: Error, image: ImageAttachment, repo: GitHubRepo) -> String {
        switch error as? GitHubError {
        case .notFound?, .forbidden(_)?:
            return "Couldn’t upload \(image.fileName): adding images needs write access to \(repo)."
        case .unauthorized?:
            return "GitHub rejected the token. Sign in again from the repository menu."
        default:
            return "Couldn’t upload \(image.fileName). \(error.localizedDescription)"
        }
    }

    private func describeDeleteError(_ error: Error, repo: GitHubRepo) -> String {
        switch error as? GitHubError {
        case .forbidden(_)?, .notFound?:
            return "GitHub didn’t delete it. Deleting issues needs admin access to \(repo), and in an organization its owners must allow it; a fine-grained token also needs Issues: Read and write."
        case .unauthorized?:
            return "GitHub rejected the token. Sign in again from the repository menu."
        default:
            return error.localizedDescription
        }
    }

    private func describeChangeError(_ error: Error, repo: GitHubRepo) -> String {
        switch error as? GitHubError {
        case .forbidden(_)?, .notFound?:
            return "Your GitHub token can’t write issues in \(repo). A fine-grained token needs Issues: Read and write; a classic token needs the repo scope."
        case .unauthorized?:
            return "GitHub rejected the token. Sign in again from the repository menu."
        default:
            return error.localizedDescription
        }
    }

    // MARK: - Glyph mentions

    /// Glyphs mentioned in the issue that exist in the font: slash notation
    /// in the title, the body and the comments, in a master if it names one
    /// of the font's (`@Bold/a`). A pattern (`/*.subs`) mentions every glyph
    /// it matches, in the font's order.
    func mentions(of issue: GitHubIssue) -> [MentionedGlyph] {
        let comments = commentTexts(of: issue)
        if let cached = mentionCache[issue.number], cached.updatedAt == issue.updatedAt, cached.comments == comments {
            return cached.glyphs
        }
        let candidates = ([issue.title, issue.body ?? ""] + comments).flatMap { text in
            GlyphMentions.mentions(in: text).map { ($0.name, $0.master?.name) }
        }
        var glyphs: [MentionedGlyph] = []
        if let font = currentFont {
            var seen = Set<MentionedGlyph>()
            for (name, written) in candidates {
                var master: FontMaster?
                if let written {
                    // Another font's master, or a typo: not about this font.
                    guard let found = self.master(written: written) else { continue }
                    master = found
                }
                for name in GlyphsContext.glyphNames(named: name, in: font) {
                    let glyph = MentionedGlyph(name: name, master: master)
                    if seen.insert(glyph).inserted { glyphs.append(glyph) }
                }
            }
        }
        mentionCache[issue.number] = (issue.updatedAt, comments, glyphs)
        return glyphs
    }

    /// The issue's comments, oldest first: from its thread when that is
    /// newer than the repository's comments (it follows changes made here
    /// at once), else from those.
    private func commentTexts(of issue: GitHubIssue) -> [String] {
        if let items = activity[issue.number], let changed = activityChangedAt[issue.number],
           commentBodiesLoadedAt.map({ changed > $0 }) ?? true {
            return items.compactMap { item in
                guard case .comment(let comment) = item else { return nil }
                return comment.body
            }
        }
        return commentBodies[issue.number] ?? []
    }

    /// The font's master that `@written` names.
    func master(written: String) -> FontMaster? {
        masters.first { GlyphMentions.master(written, matches: $0.name) }
    }

    /// Names of the mentioned glyphs that concern the current glyph, in
    /// whichever master.
    func relatedMentions(of issue: GitHubIssue) -> Set<String> {
        guard let base = currentGlyph else { return [] }
        return Set(mentions(of: issue).map(\.name).filter { name in
            GlyphRelation.name(name, relatesTo: base, components: componentNames)
        })
    }

    private func componentNames(of name: String) -> [String] {
        if let cached = componentCache[name] { return cached }
        guard let font = currentFont else { return [] }
        let names = GlyphsContext.componentNames(of: name, in: font, masterID: masterID)
        componentCache[name] = names
        return names
    }

    /// The glyph's outline in `master`, or in the current master.
    func outline(of name: String, in master: FontMaster? = nil) -> GlyphOutline? {
        let document = GlyphsContext.currentDocument()
        guard let font = GlyphsContext.font(of: document) else { return nil }
        return GlyphsContext.outline(of: name, in: font, master: GlyphsContext.master(master, in: document))
    }

    func openGlyphs(_ glyphs: [MentionedGlyph]) {
        GlyphsContext.openTab(with: glyphs)
    }

    /// Opens what a glyph link in a text points to: a glyph (or those a
    /// pattern matches, `/*.subs`), a run of them as a string (repeats
    /// included, a pattern's glyphs where it is), or the glyphs with a tag
    /// or color.
    func open(_ link: GlyphLink) {
        guard let font = currentFont else { return }
        switch link {
        case .glyph(let name, let id, _):
            let master = id.flatMap(master(id:))
            openGlyphs(GlyphsContext.glyphNames(named: name, in: font).map { MentionedGlyph(name: $0, master: master) })
        case .run(let names, let id):
            let master = id.flatMap(master(id:))
            let glyphs = names.flatMap { GlyphsContext.glyphNames(named: $0, in: font) }.map { MentionedGlyph(name: $0, master: master) }
            GlyphsContext.openTab(with: glyphs, keepingRepeats: true)
        case .collection(let collection):
            openGlyphs(glyphs(in: collection))
        }
    }

    private func master(id: String) -> FontMaster? {
        masters.first { $0.id == id }
    }

    // MARK: - Tags and colors

    /// The tags and colors (`tag:wip`, `color:red`) that the issue's title,
    /// description and comments name and the font's glyphs have, in order
    /// of first mention. Their glyphs show with the mentioned ones but
    /// aren't mentioned themselves: the current glyph filter and `/name`
    /// search pass them by.
    func collections(of issue: GitHubIssue) -> [GlyphCollection] {
        var seen = Set<GlyphCollection>()
        return ([issue.title, issue.body ?? ""] + commentTexts(of: issue))
            .flatMap { GlyphCollection.mentions(in: $0).map(\.collection) }
            .compactMap(collectionInFont)
            .filter { seen.insert($0).inserted }
    }

    /// The tag or color as the font has it (a tag as the font spells it),
    /// if a glyph has it; nil if none does: then it isn't about this font.
    func collectionInFont(_ collection: GlyphCollection) -> GlyphCollection? {
        guard let font = currentFont else { return nil }
        if case .tag(let written) = collection {
            return GlyphsContext.tags(in: font).first { GlyphCollection.tag(written, matches: $0) }.map(GlyphCollection.tag)
        }
        return GlyphsContext.glyphNames(in: collection, of: font).isEmpty ? nil : collection
    }

    /// The glyphs with a tag or color, in the font's order and the current
    /// master.
    func glyphs(in collection: GlyphCollection) -> [MentionedGlyph] {
        guard let font = currentFont else { return [] }
        return GlyphsContext.glyphNames(in: collection, of: font).map { MentionedGlyph(name: $0, master: nil) }
    }

    /// How a color label looks: as the font's glyphs with it show it, or
    /// as Glyphs shows it by default.
    func swatch(for label: GlyphCollection.LabelColor) -> Color {
        currentFont.flatMap { GlyphsContext.color(of: label, in: $0) }.map(Color.init(nsColor:)) ?? Style.labelColor(label)
    }

    // MARK: - Suggestions

    /// Suggestions for what is typed in a text about the issue `number`
    /// (nil: a new issue). After `@`, the font's masters, then people:
    /// those in the issue first, then whoever can be assigned or has opened
    /// issues. Issues: by number or title, recently updated first. Glyphs:
    /// by name in the font's order, drawn in the master they follow
    /// (`@Bold/a`); after a bare `/`, the selected glyphs. Tags and colors
    /// that the font's glyphs have, with how many do.
    func suggestions(for query: CompletionQuery, issue number: Int?) -> [Suggestion] {
        let typed = query.text.lowercased()
        let limit = 8
        switch query.trigger {
        case .person:
            let issue = number.flatMap { number in issues.first { $0.number == number } }
            let commenters = (number.flatMap { activity[$0] } ?? []).compactMap { item -> GitHubUser? in
                if case .comment(let comment) = item { return comment.author }
                return nil
            }
            let people = [issue?.user].compactMap { $0 } + commenters + (issue?.assignees ?? [])
                + assignableUsers + issues.compactMap(\.user)
            var seen = Set<String>()
            let unique = people.filter { seen.insert($0.login.lowercased()).inserted }
            let starting = unique.filter { $0.login.lowercased().hasPrefix(typed) }
            let containing = typed.isEmpty ? [] : unique.filter {
                !$0.login.lowercased().hasPrefix(typed) && $0.login.lowercased().contains(typed)
            }
            let found = (starting + containing).map { Suggestion(kind: .person($0)) }
            return Array((masterSuggestions(for: query.text) + found).prefix(limit))

        case .issue:
            let others = issues.filter { $0.number != number }
            let found: [GitHubIssue]
            if typed.isEmpty {
                found = others.sorted { $0.updatedAt > $1.updatedAt }
            } else if let typedNumber = Int(typed) {
                found = others.filter { String($0.number).hasPrefix(typed) }.sorted { a, b in
                    (a.number == typedNumber ? 0 : 1, -a.number) < (b.number == typedNumber ? 0 : 1, -b.number)
                }
            } else {
                found = others.filter { $0.title.lowercased().contains(typed) }.sorted { a, b in
                    a.isOpen != b.isOpen ? a.isOpen : a.updatedAt > b.updatedAt
                }
            }
            return found.prefix(limit).map { Suggestion(kind: .issue($0)) }

        case .glyph:
            guard let font = currentFont else { return [] }
            let names: [String]
            if query.text.isEmpty {
                names = selectedGlyphs
            } else {
                // The name typed, then names that start with it, then those
                // that do in another case.
                var exact: [String] = [], starting: [String] = [], folded: [String] = []
                for name in GlyphsContext.glyphNames(in: font) {
                    if name == query.text {
                        exact.append(name)
                    } else if name.hasPrefix(query.text) {
                        starting.append(name)
                    } else if name.lowercased().hasPrefix(typed) {
                        folded.append(name)
                    }
                    if exact.count + starting.count >= limit { break }
                }
                names = exact + starting + folded
            }
            let master = query.master.flatMap { self.master(written: $0) }
            return names.prefix(limit).map { Suggestion(kind: .glyph($0, outline(of: $0, in: master))) }

        case .tag:
            guard let font = currentFont else { return [] }
            let key = GlyphMentions.masterKey(query.text)
            let tags = GlyphsContext.tags(in: font).filter { GlyphCollection.tag($0).written != nil }
            let starting = tags.filter { GlyphMentions.masterKey($0).hasPrefix(key) }
            let containing = key.isEmpty ? [] : tags.filter {
                let tag = GlyphMentions.masterKey($0)
                return !tag.hasPrefix(key) && tag.contains(key)
            }
            return (starting + containing).prefix(limit).map { tag in
                Suggestion(kind: .tag(tag, count: GlyphsContext.glyphNames(in: .tag(tag), of: font).count))
            }

        case .color, .colour:
            guard let font = currentFont else { return [] }
            let key = GlyphMentions.masterKey(query.text)
            let named = GlyphCollection.LabelColor(written: query.text)
            // All the font uses (at most 13), the typed name or alias first.
            var found: [(collection: GlyphCollection, count: Int, starts: Bool)] = []
            for collection in GlyphCollection.LabelColor.allCases.map(GlyphCollection.color) + [.customColor] {
                let name: String
                switch collection {
                case .color(let label): name = label.name
                default: name = "custom"
                }
                let nameKey = GlyphMentions.masterKey(name)
                let isNamed = { if case .color(let label) = collection { return label == named } else { return false } }()
                guard key.isEmpty || nameKey.contains(key) || isNamed else { continue }
                let count = GlyphsContext.glyphNames(in: collection, of: font).count
                if count > 0 { found.append((collection, count, nameKey.hasPrefix(key) || isNamed)) }
            }
            return (found.filter(\.starts) + found.filter { !$0.starts }).map { item in
                let swatch: Color? = { if case .color(let label) = item.collection { return self.swatch(for: label) } else { return nil } }()
                return Suggestion(kind: .color(item.collection, swatch, count: item.count, key: query.trigger.rawValue))
            }
        }
    }

    /// The masters that `typed` (after `@`) starts, then those it is part
    /// of, each with the current glyph (or `n`) drawn in it.
    private func masterSuggestions(for typed: String) -> [Suggestion] {
        let key = GlyphMentions.masterKey(typed)
        let writable = masters.filter { $0.written != nil }
        let starting = writable.filter { GlyphMentions.masterKey($0.name).hasPrefix(key) }
        let containing = key.isEmpty ? [] : writable.filter {
            let name = GlyphMentions.masterKey($0.name)
            return !name.hasPrefix(key) && name.contains(key)
        }
        let sample = currentGlyph ?? "n"
        return (starting + containing).map { Suggestion(kind: .master($0, outline(of: sample, in: $0))) }
    }

    // MARK: - New activity

    func hasNewActivity(_ issue: GitHubIssue) -> Bool {
        guard let baseline else { return false }
        let seenAt = seen[String(issue.number)] ?? baseline
        return issue.updatedAt > max(seenAt, baseline)
    }

    private func markSeen(_ number: Int) {
        guard let repo, let issue = issues.first(where: { $0.number == number }) else { return }
        seen[String(number)] = issue.updatedAt
        Defaults.setSeenActivity(seen, for: repo)
    }

    private func establishBaselineIfNeeded(_ repo: GitHubRepo) {
        guard baseline == nil else { return }
        let now = Date()
        baseline = now
        Defaults.setActivityBaseline(now, for: repo)
    }

    // MARK: - Links

    func openOnGitHub(_ issue: GitHubIssue) {
        NSWorkspace.shared.open(issue.htmlURL)
    }

    /// Whether a link leads to one of the repository's issues, which opens
    /// in the panel.
    func isShownInPanel(_ url: URL?) -> Bool {
        guard let url, let repo, let number = References.issueNumber(in: url, repo: repo) else { return false }
        return issues.contains { $0.number == number }
    }

    /// Opens a link to one of the repository's issues in the panel. False
    /// for any other link, for the caller to open in the browser.
    func openInPanel(_ url: URL) -> Bool {
        guard isShownInPanel(url), let repo, let number = References.issueNumber(in: url, repo: repo) else { return false }
        select(number)
        return true
    }

    /// A link: in the panel if it leads to one of the issues, otherwise in the browser.
    func open(_ url: URL) {
        if !openInPanel(url) { NSWorkspace.shared.open(url) }
    }

    func copyLink(_ issue: GitHubIssue) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(issue.htmlURL.absoluteString, forType: .string)
    }

    // MARK: - Alerts

    private func present(_ alert: NSAlert, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window, window.isVisible {
            alert.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(alert.runModal())
        }
    }

    private func showAlert(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        present(alert) { _ in }
    }
}
