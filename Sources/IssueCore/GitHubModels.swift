import Foundation

public struct GitHubUser: Decodable, Hashable, Identifiable {
    public let login: String
    public let avatarURL: URL?
    public let htmlURL: URL?

    enum CodingKeys: String, CodingKey {
        case login
        case avatarURL = "avatar_url"
        case htmlURL = "html_url"
    }

    public init(login: String, avatarURL: URL? = nil, htmlURL: URL? = nil) {
        self.login = login
        self.avatarURL = avatarURL
        self.htmlURL = htmlURL
    }

    public var id: String { login }
}

public struct GitHubMilestone: Decodable, Hashable, Identifiable {
    public let id: Int
    /// What the API sets an issue's milestone by.
    public let number: Int
    public let title: String
    /// `open` or `closed`.
    public let state: String
    public let dueOn: Date?

    public var isOpen: Bool { state == "open" }

    enum CodingKeys: String, CodingKey {
        case id, number, title, state
        case dueOn = "due_on"
    }

    public init(id: Int, number: Int, title: String, state: String = "open", dueOn: Date? = nil) {
        self.id = id
        self.number = number
        self.title = title
        self.state = state
        self.dueOn = dueOn
    }
}

public struct GitHubLabel: Decodable, Hashable, Identifiable {
    public let id: Int
    public let name: String
    /// Hex colour without `#`, e.g. `d73a4a`.
    public let color: String
    public let description: String?

    public init(id: Int, name: String, color: String, description: String? = nil) {
        self.id = id
        self.name = name
        self.color = color
        self.description = description
    }
}

public struct GitHubIssue: Decodable, Hashable, Identifiable {
    public let id: Int
    /// The GraphQL id, which deleting an issue needs.
    public let nodeID: String?
    public let number: Int
    public let title: String
    public let body: String?
    /// Rendered HTML (requested with the `full+json` media type). Its image
    /// URLs are pre-signed, so they load even for private repositories.
    public let bodyHTML: String?
    public let state: String
    /// `completed`, `not_planned`, `reopened` or nil.
    public let stateReason: String?
    public let user: GitHubUser?
    public let labels: [GitHubLabel]
    public let assignees: [GitHubUser]
    public let milestone: GitHubMilestone?
    public let comments: Int
    public let createdAt: Date
    public let updatedAt: Date
    public let closedAt: Date?
    public let htmlURL: URL
    /// The issues endpoint also returns pull requests; they carry this key.
    public let isPullRequest: Bool

    public var isOpen: Bool { state == "open" }
    public var isNotPlanned: Bool { stateReason == "not_planned" }

    enum CodingKeys: String, CodingKey {
        case id, number, title, body, state, user, labels, assignees, milestone, comments
        case nodeID = "node_id"
        case bodyHTML = "body_html"
        case stateReason = "state_reason"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case closedAt = "closed_at"
        case htmlURL = "html_url"
        case pullRequest = "pull_request"
    }

    private struct Marker: Decodable {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        nodeID = try c.decodeIfPresent(String.self, forKey: .nodeID)
        number = try c.decode(Int.self, forKey: .number)
        title = try c.decode(String.self, forKey: .title)
        body = try c.decodeIfPresent(String.self, forKey: .body)
        bodyHTML = try c.decodeIfPresent(String.self, forKey: .bodyHTML)
        state = try c.decode(String.self, forKey: .state)
        stateReason = try c.decodeIfPresent(String.self, forKey: .stateReason)
        user = try c.decodeIfPresent(GitHubUser.self, forKey: .user)
        labels = try c.decodeIfPresent([GitHubLabel].self, forKey: .labels) ?? []
        assignees = try c.decodeIfPresent([GitHubUser].self, forKey: .assignees) ?? []
        milestone = try c.decodeIfPresent(GitHubMilestone.self, forKey: .milestone)
        comments = try c.decodeIfPresent(Int.self, forKey: .comments) ?? 0
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        closedAt = try c.decodeIfPresent(Date.self, forKey: .closedAt)
        htmlURL = try c.decode(URL.self, forKey: .htmlURL)
        isPullRequest = (try? c.decodeIfPresent(Marker.self, forKey: .pullRequest)) != nil
    }

    public init(
        id: Int, nodeID: String? = nil, number: Int, title: String, body: String? = nil, bodyHTML: String? = nil,
        state: String = "open", stateReason: String? = nil, user: GitHubUser? = nil,
        labels: [GitHubLabel] = [], assignees: [GitHubUser] = [], milestone: GitHubMilestone? = nil,
        comments: Int = 0, createdAt: Date = Date(),
        updatedAt: Date = Date(), closedAt: Date? = nil, htmlURL: URL, isPullRequest: Bool = false
    ) {
        self.id = id
        self.nodeID = nodeID
        self.number = number
        self.title = title
        self.body = body
        self.bodyHTML = bodyHTML
        self.state = state
        self.stateReason = stateReason
        self.user = user
        self.labels = labels
        self.assignees = assignees
        self.milestone = milestone
        self.comments = comments
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.closedAt = closedAt
        self.htmlURL = htmlURL
        self.isPullRequest = isPullRequest
    }

    /// A freshly loaded list in place of `current`, except for issues
    /// `current` has in a newer state: ones fetched on their own or sent
    /// back by a change made after the list was requested, which the list
    /// would otherwise turn back.
    public static func merging(_ loaded: [GitHubIssue], keepingNewerFrom current: [GitHubIssue]) -> [GitHubIssue] {
        guard !current.isEmpty else { return loaded }
        let known = Dictionary(current.map { ($0.number, $0) }, uniquingKeysWith: { first, _ in first })
        return loaded.map { issue in
            guard let kept = known[issue.number], kept.updatedAt > issue.updatedAt else { return issue }
            return kept
        }
    }
}

public struct GitHubComment: Decodable, Hashable, Identifiable {
    public let id: Int
    public let body: String?
    public let bodyHTML: String?
    public let user: GitHubUser?
    public let createdAt: Date
    public let updatedAt: Date
    public let htmlURL: URL
    /// The API URL of the issue (or pull request) the comment is on.
    public let issueURL: URL?

    /// The number of the issue the comment is on, from `issue_url`.
    public var issueNumber: Int? {
        issueURL.flatMap { Int($0.lastPathComponent) }
    }

    enum CodingKeys: String, CodingKey {
        case id, body, user
        case bodyHTML = "body_html"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlURL = "html_url"
        case issueURL = "issue_url"
    }
}

/// A repository, as far as the panel needs it.
public struct GitHubRepository: Decodable, Hashable {
    public let id: Int
    /// What the signed-in account may do; nil when not signed in.
    public let permissions: Permissions?

    public struct Permissions: Decodable, Hashable {
        public let admin: Bool
        public let maintain: Bool?
        public let push: Bool
        public let triage: Bool?
    }

    /// Whether the account may write to it, which on GitHub includes editing
    /// other people's issues and editing and deleting their comments.
    public var canWrite: Bool {
        guard let permissions else { return false }
        return permissions.push || permissions.admin || permissions.maintain == true
    }

    /// Whether the account may triage issues, which includes labelling them.
    public var canTriage: Bool {
        canWrite || permissions?.triage == true
    }

    /// Whether the account administers it. Only admins may delete issues,
    /// and in an organization only where its owners allow that.
    public var canAdminister: Bool {
        permissions?.admin == true
    }
}

public extension JSONDecoder {
    static var gitHub: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
