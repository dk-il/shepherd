import Foundation
import ShepherdCore
import XCTest

@testable import Shepherd

@MainActor
final class SavedPullRequestFilterTests: XCTestCase {
    private let row = PullRequestSummary(
        id: "PR_1",
        repo: RepoRef(owner: "schnaq", name: "shepherd"),
        number: 1,
        title: "Fix SQLite migration",
        author: ShepherdCore.Actor(login: "contributor", kind: .human),
        updatedAt: .distantPast,
        createdAt: .distantPast,
        headRefName: "migrate",
        headRefOid: "abc",
        baseRefName: "main",
        checkRollup: CheckRollup(state: .failure),
        myRelation: [.watched]
    )

    func testCriteriaCombineAndAnEmptyScopeIncludesWatchedRows() {
        var filter = SavedPullRequestFilter(
            name: "Migration failures",
            repository: RepoRef(owner: "SCHNAQ", name: "Shepherd"),
            author: "Contributor",
            titleContains: "sqlite",
            checks: .failure,
            isDraft: false
        )
        XCTAssertTrue(filter.matches(row))
        filter.scope = .involved
        XCTAssertFalse(filter.matches(row))
        filter.scope = .watched
        XCTAssertTrue(filter.matches(row))

        var changed = row
        changed.repo = RepoRef(owner: "other", name: "shepherd")
        XCTAssertFalse(filter.matches(changed))
        changed = row
        changed.author = ShepherdCore.Actor(login: "someone-else", kind: .human)
        XCTAssertFalse(filter.matches(changed))
        changed = row
        changed.title = "Update the README"
        XCTAssertFalse(filter.matches(changed))
        changed = row
        changed.checkRollup = CheckRollup(state: .pending)
        XCTAssertFalse(filter.matches(changed))
        changed = row
        changed.isDraft = true
        XCTAssertFalse(filter.matches(changed))
    }

    func testNoChecksAlsoMatchesRowsWithoutARollup() {
        var row = row
        row.checkRollup = nil
        let filter = SavedPullRequestFilter(name: "No CI", checks: CheckRollup.State.none)
        XCTAssertTrue(filter.matches(row))
        row.checkRollup = CheckRollup(state: .none)
        XCTAssertTrue(filter.matches(row))
        row.checkRollup = CheckRollup(state: .success)
        XCTAssertFalse(filter.matches(row))
    }

    func testGitHubQueryExcludesDraftsAndTheDependenciesLabel() {
        let filter = SavedPullRequestFilter(query: "is:pr is:open draft:false -label:dependencies")
        let matches = filter.matches
        XCTAssertTrue(matches(row))

        var labeled = row
        labeled.labels = ["bug", "DEPENDENCIES"]
        XCTAssertFalse(matches(labeled))

        var draft = row
        draft.isDraft = true
        XCTAssertFalse(matches(draft))
    }

    func testQueryCombinesWithFieldsAndSupportsQuotedLabels() {
        let filter = SavedPullRequestFilter(
            scope: .watched,
            query: #"label:bug,enhancement label:"help wanted" -label:"do not merge""#
        )
        let matches = filter.matches
        var labeled = row
        labeled.labels = ["enhancement", "Help Wanted"]
        XCTAssertTrue(matches(labeled))
        labeled.labels.append("do not merge")
        XCTAssertFalse(matches(labeled))
        labeled.labels = ["enhancement", "Help Wanted"]
        labeled.myRelation = [.author]
        XCTAssertFalse(matches(labeled))
    }

    func testMalformedAndUnsupportedQueriesAreRejected() {
        for query in ["is:closed", "draft:yes", "label:", "label:bug,", "label:\"help wanted", "foo"] {
            XCTAssertNil(SavedPullRequestQuery(query), query)
            XCTAssertFalse(SavedPullRequestFilter(query: query).matches(row), query)
        }
    }

    func testFiltersReloadFromSettings() throws {
        let suite = "SavedPullRequestFilterTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let filter = SavedPullRequestFilter(
            name: "Failures", scope: .myPullRequests, checks: .failure, query: "-label:dependencies"
        )
        AppSettings(defaults: defaults).savedPullRequestFilters = [filter]
        XCTAssertEqual(AppSettings(defaults: defaults).savedPullRequestFilters, [filter])
    }
}
