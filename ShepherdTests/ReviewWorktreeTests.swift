import Foundation
import ShepherdCore
import XCTest

@testable import Shepherd

final class ReviewWorktreeTests: XCTestCase {
    func testAnUnlinkedReviewClonesAndReusesItsPinnedWorktree() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let remote = root.appending(path: "source", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: false)
        let runner = LocalRemote(source: remote)
        try await runner.git(["init", "--initial-branch=main"], in: remote)
        try await runner.git(["-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "--allow-empty", "-m", "Base"], in: remote)
        try await runner.git(["switch", "-c", "topic"], in: remote)
        try "PR content\n".write(to: remote.appending(path: "file.txt"), atomically: true, encoding: .utf8)
        try await runner.git(["add", "file.txt"], in: remote)
        try await runner.git(["-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "-m", "PR head"], in: remote)
        let head = try await runner.git(["rev-parse", "HEAD"], in: remote)
        let blob = try await runner.git(["rev-parse", "HEAD:file.txt"], in: remote)
        try await runner.git(["update-ref", "refs/pull/7/head", head], in: remote)
        try await runner.git(["switch", "main"], in: remote)

        let worktrees = ReviewWorktrees(root: root, runner: runner)
        let request = ReviewWorktrees.Request(
            repo: RepoRef(owner: "example", name: "review"), number: 7, headOid: head, linkedCheckout: nil
        )
        async let first = worktrees.prepare(request)
        async let second = worktrees.prepare(request)
        let (directory, concurrent) = try await (first, second)
        let reopened = try await worktrees.prepare(request)
        let text = try await worktrees.text(blobSHA: blob, in: directory)

        XCTAssertEqual(directory, concurrent)
        XCTAssertEqual(directory, reopened)
        XCTAssertTrue(directory.path.hasSuffix("ReviewWorktrees/example/review/pr-7-\(head)"))
        XCTAssertEqual(text, "PR content\n")
        let bareClone = root.appending(path: "ReviewRepositories/example/review.git", directoryHint: .isDirectory)
        let isBare = try await runner.git(["rev-parse", "--is-bare-repository"], in: bareClone)
        let sourceBranch = try await runner.git(["branch", "--show-current"], in: remote)
        XCTAssertEqual(isBare, "true")
        XCTAssertEqual(sourceBranch, "main")

        let linked = ReviewWorktrees.Request(
            repo: RepoRef(owner: "example", name: "linked"), number: 7, headOid: head, linkedCheckout: remote
        )
        let linkedDirectory = try await worktrees.prepare(linked)
        let linkedText = try await worktrees.text(blobSHA: blob, in: linkedDirectory)
        XCTAssertEqual(linkedText, "PR content\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: "ReviewRepositories/example/linked.git").path))
    }

    private struct LocalRemote: ProcessRunning {
        let source: URL

        func run(executable: URL, arguments: [String], currentDirectory: URL?) async throws -> ProcessResult {
            var arguments = arguments
            if arguments.first == "clone" {
                guard let remote = arguments.firstIndex(of: "https://github.com/example/review.git") else {
                    throw CocoaError(.fileReadInvalidFileName)
                }
                arguments[remote] = source.absoluteString
            }
            return try await SystemProcessRunner.shared.run(
                executable: executable, arguments: arguments, currentDirectory: currentDirectory
            )
        }

        @discardableResult
        func git(_ arguments: [String], in directory: URL) async throws -> String {
            let result = try await run(executable: GitWorktree.defaultGitExecutable, arguments: arguments, currentDirectory: directory)
            guard result.isSuccess else {
                throw GitWorktree.Failure.commandFailed(
                    command: arguments.joined(separator: " "), status: result.status, message: result.standardError
                )
            }
            return result.trimmedOutput
        }
    }
}
