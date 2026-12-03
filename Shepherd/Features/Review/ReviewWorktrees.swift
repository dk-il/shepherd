import Foundation
import ShepherdCore

/// Prepares local files for a review at the exact PR head.
actor ReviewWorktrees {
    struct Request: Hashable {
        let repo: RepoRef
        let number: Int
        let headOid: String
        let linkedCheckout: URL?
    }

    static let shared = ReviewWorktrees()

    private let root: URL
    private let runner: any ProcessRunning
    private let git = GitWorktree.defaultGitExecutable
    private var pending: [URL: Task<URL, Error>] = [:]

    init(
        root: URL = AppConfig.applicationSupportDirectory,
        runner: any ProcessRunning = SystemProcessRunner(environment: [
            "GIT_TERMINAL_PROMPT": "0",
            "GIT_NO_REPLACE_OBJECTS": "1",
        ])
    ) {
        self.root = root
        self.runner = runner
    }

    func prepare(_ request: Request) async throws -> URL {
        guard let repo = RepoRef.parse(userInput: request.repo.fullName),
              repo.isSameRepository(as: request.repo),
              request.number > 0, Self.isObjectID(request.headOid)
        else { throw CocoaError(.fileReadInvalidFileName) }

        let repoPath = repo.fullName.lowercased()
        let worktrees = root.appending(path: "ReviewWorktrees", directoryHint: .isDirectory)
        let directory = worktrees.appending(path: "\(repoPath)/pr-\(request.number)-\(request.headOid)", directoryHint: .isDirectory)
        return try await prepareOnce(at: directory) {
            if FileManager.default.fileExists(atPath: directory.path) {
                try await self.checkWorktree(at: directory, headOid: request.headOid)
                return directory
            }
            let checkout: URL
            if let linked = request.linkedCheckout,
               (try? await self.run(["rev-parse", "--show-toplevel"], in: linked)) != nil,
               (try? await self.fetchHeadIfNeeded(for: request, in: linked)) != nil {
                checkout = linked
            } else {
                checkout = try await self.clone(
                    repo,
                    at: self.root.appending(path: "ReviewRepositories/\(repoPath).git", directoryHint: .isDirectory)
                )
                try await self.fetchHeadIfNeeded(for: request, in: checkout)
            }
            try await GitWorktree(checkout: checkout, directory: directory, managedRoot: worktrees, runner: self.runner)
                .addForReview(headOid: request.headOid)
            return directory
        }
    }

    func text(blobSHA: String, in directory: URL) async throws -> String? {
        guard Self.isObjectID(blobSHA) else { return nil }
        let size = try await run(["--no-lazy-fetch", "cat-file", "-s", blobSHA], in: directory)
        guard let bytes = Int(size.trimmedOutput), bytes <= 1_048_576 else { return nil }
        let blob = try await run(["--no-lazy-fetch", "cat-file", "blob", blobSHA], in: directory)
        guard blob.standardOutput.utf8.count == bytes, !blob.standardOutput.utf8.contains(0) else { return nil }
        return blob.standardOutput
    }

    private func clone(_ repo: RepoRef, at destination: URL) async throws -> URL {
        try await prepareOnce(at: destination) {
            if FileManager.default.fileExists(atPath: destination.path) {
                let bare = try await self.run(["rev-parse", "--is-bare-repository"], in: destination)
                guard bare.trimmedOutput == "true" else { throw CocoaError(.fileReadCorruptFile) }
                return destination
            }
            let parent = destination.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let temporary = parent.appending(path: ".clone-\(UUID().uuidString)", directoryHint: .isDirectory)
            defer { try? FileManager.default.removeItem(at: temporary) }
            let remote = AppConfig.webBaseURL.appending(path: "\(repo.fullName).git")
            try await self.run(
                ["clone", "--bare", "--single-branch", "--no-tags", "--", remote.absoluteString, temporary.path],
                in: parent
            )
            try FileManager.default.moveItem(at: temporary, to: destination)
            return destination
        }
    }

    private func prepareOnce(at directory: URL, _ operation: @escaping @Sendable () async throws -> URL) async throws -> URL {
        if let task = pending[directory] { return try await task.value }
        let task = Task { try await operation() }
        pending[directory] = task
        defer { pending[directory] = nil }
        return try await task.value
    }

    private func checkWorktree(at directory: URL, headOid: String) async throws {
        let head = try await run(["rev-parse", "--show-toplevel", "HEAD"], in: directory)
        let lines = head.standardOutput.split(whereSeparator: \.isNewline)
        guard lines.count == 2,
              URL(fileURLWithPath: String(lines[0])).resolvingSymlinksInPath().path == directory.resolvingSymlinksInPath().path,
              lines[1] == headOid
        else { throw CocoaError(.fileReadCorruptFile) }
    }

    private func fetchHeadIfNeeded(for request: Request, in checkout: URL) async throws {
        let check = ["--no-lazy-fetch", "cat-file", "-e", "\(request.headOid)^{commit}"]
        if (try? await run(check, in: checkout)) != nil { return }
        try await run(["fetch", "--no-tags", "--no-write-fetch-head", "origin", "refs/pull/\(request.number)/head"], in: checkout)
        try await run(check, in: checkout)
    }

    @discardableResult
    private func run(_ arguments: [String], in directory: URL) async throws -> ProcessResult {
        let result = try await runner.run(executable: git, arguments: arguments, currentDirectory: directory)
        guard result.isSuccess else { throw CocoaError(.fileReadUnknown) }
        return result
    }

    private static func isObjectID(_ value: String) -> Bool {
        value.utf8.count == 40 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}
