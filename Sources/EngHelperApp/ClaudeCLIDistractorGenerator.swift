import EngHelperKit
import Foundation
import os

/// Generates quiz distractors by running the Claude Code CLI headless
/// (`claude -p`), so the feature rides the user's Claude subscription
/// and needs no API key. The prompt goes in on stdin — no shell
/// quoting — through a login shell, which knows the user's PATH where
/// a Finder-launched app does not. A planned alternative generator
/// will call the Claude API directly with a key from a file (README
/// roadmap); both share the Kit-side prompt and parser.
struct ClaudeCLIDistractorGenerator: DistractorGenerating {
    /// One generation may not hang the queue forever: the CLI answers
    /// a prompt like this in seconds, so a minute means it is stuck.
    static let timeout: TimeInterval = 60

    /// Nil when the `claude` CLI is not installed — the feature is
    /// simply off, checked once at launch instead of failing on every
    /// save.
    init?() {
        guard Self.commandExists() else {
            Self.logger.info("claude CLI not found; distractors off")
            return nil
        }
    }

    func distractors(word: String, gloss: String) async throws -> [String] {
        let prompt = DistractorPrompt.build(word: word, gloss: gloss)
        let output = try await Self.run(input: prompt)
        return DistractorResponse.parse(output, gloss: gloss)
    }

    // MARK: - Process plumbing

    private static func commandExists() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", "command -v claude"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    private static func run(input: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", "claude -p"]

            let stdin = Pipe()
            let stdout = Pipe()
            process.standardInput = stdin
            process.standardOutput = stdout
            process.standardError = FileHandle.nullDevice

            let timeoutWork = DispatchWorkItem {
                logger.error("claude -p timed out; terminating")
                process.terminate()
            }

            process.terminationHandler = { process in
                timeoutWork.cancel()
                let data = stdout.fileHandleForReading.readDataToEndOfFile()
                if process.terminationStatus == 0,
                   let text = String(data: data, encoding: .utf8) {
                    continuation.resume(returning: text)
                } else {
                    continuation.resume(throwing: GenerationError.cliFailed(
                        status: process.terminationStatus
                    ))
                }
            }

            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
                return
            }
            DispatchQueue.global().asyncAfter(
                deadline: .now() + timeout, execute: timeoutWork
            )

            let stdinHandle = stdin.fileHandleForWriting
            stdinHandle.write(Data(input.utf8))
            try? stdinHandle.close()
        }
    }

    private enum GenerationError: Error {
        case cliFailed(status: Int32)
    }

    private static let logger = Logger(subsystem: "EngHelper", category: "distractors")
}
