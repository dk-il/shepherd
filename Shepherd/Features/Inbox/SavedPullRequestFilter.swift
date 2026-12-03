import Foundation
import ShepherdCore

struct SavedPullRequestFilter: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name = ""
    var scope: SmartView?
    var repository: RepoRef?
    var author: String?
    var titleContains: String?
    var checks: CheckRollup.State?
    var isDraft: Bool?
    var query: String?

    var matches: (PullRequestSummary) -> Bool {
        guard let query else { return matchesFields }
        guard let parsed = SavedPullRequestQuery(query) else { return { _ in false } }
        return { row in matchesFields(row) && parsed.matches(row) }
    }

    private func matchesFields(_ row: PullRequestSummary) -> Bool {
        if let scope, !scope.matches(row) { return false }
        if let repository, !row.repo.isSameRepository(as: repository) { return false }
        if let author, row.author.login.caseInsensitiveCompare(author) != .orderedSame { return false }
        if let titleContains, !row.title.localizedCaseInsensitiveContains(titleContains) { return false }
        if let checks, (row.checkRollup?.state ?? .none) != checks { return false }
        if let isDraft, row.isDraft != isDraft { return false }
        return true
    }
}

/// GitHub qualifiers that can be evaluated from the inbox's synced PR summaries.
struct SavedPullRequestQuery {
    private enum Requirement {
        case draft(Bool)
        case labels([String], excluded: Bool)
    }

    private let requirements: [Requirement]

    init?(_ input: String) {
        guard let qualifier = try? Regex(
            "(-?)([a-zA-Z]+):(?:\"([^\"\\r\\n]+)\"|([^\\s\"]+))(?=\\s|$)",
            as: (Substring, Substring, Substring, Substring?, Substring?).self
        ) else { return nil }
        var remaining = input[...].drop(while: \.isWhitespace)
        var requirements: [Requirement] = []
        while !remaining.isEmpty {
            guard let match = remaining.prefixMatch(of: qualifier) else { return nil }
            let (_, minus, key, quoted, unquoted) = match.output
            let value = (quoted ?? unquoted ?? "").lowercased()
            let excluded = !minus.isEmpty
            switch (key.lowercased(), excluded, value) {
            case ("is", false, "pr"), ("type", false, "pr"),
                 ("is", false, "open"), ("state", false, "open"):
                // The inbox sweep already restricts every row to open PRs.
                break
            case ("draft", false, "true"), ("is", false, "draft"):
                requirements.append(.draft(true))
            case ("draft", false, "false"), ("is", true, "draft"):
                requirements.append(.draft(false))
            case ("label", _, _):
                let labels = quoted == nil
                    ? value.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                    : [value]
                guard labels.allSatisfy({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
                requirements.append(.labels(labels, excluded: excluded))
            default:
                return nil
            }
            remaining = remaining[match.range.upperBound...].drop(while: \.isWhitespace)
        }
        self.requirements = requirements
    }

    func matches(_ row: PullRequestSummary) -> Bool {
        requirements.allSatisfy { requirement in
            switch requirement {
            case .draft(let expected):
                return row.isDraft == expected
            case .labels(let names, let excluded):
                return row.labels.contains { names.contains($0.lowercased()) } != excluded
            }
        }
    }
}
