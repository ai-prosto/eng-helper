import EngHelperKit
import Foundation
import os

/// Generates quiz distractors by running the Claude Code CLI headless
/// (`claude -p`), so the feature rides the user's Claude subscription
/// and needs no API key. The binary's path is resolved through a login
/// shell once at launch — a Finder-launched app has no user PATH — and
/// every generation then runs the binary directly: no shell wrapper
/// means profile output cannot pollute the reply, and the timeout
/// terminates `claude` itself, not a zsh around it. A planned
/// alternative generator will call the Claude API directly with a key
/// from a file (README roadmap); both share the Kit-side prompt and
/// parser.
struct ClaudeCLIDistractorGenerator: DistractorGenerating {
    /// One generation may not hang the queue forever: the CLI answers
    /// a prompt like this in seconds, so a minute means it is stuck.
    static let timeout: TimeInterval = 60

    private let cliURL: URL

    /// Nil when the `claude` CLI is not installed — the feature is
    /// simply off, checked once at launch instead of failing on every
    /// save.
    init?() {
        guard let url = Self.resolveCLI() else {
            Self.logger.info("claude CLI not found; distractors off")
            return nil
        }
        cliURL = url
    }

    func distractors(word: String, gloss: String) async throws -> [String] {
        let prompt = DistractorPrompt.build(word: word, gloss: gloss)
        let output = try await Self.run(cli: cliURL, input: prompt)
        return DistractorResponse.parse(output, gloss: gloss)
    }

    // MARK: - Process plumbing

    /// Asks a login shell where `claude` lives. The shell's profile
    /// may print greetings onto stdout, so only the last line counts.
    private static func resolveCLI() -> URL? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", "command -v claude"]
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let output = String(data: data, encoding: .utf8),
              let path = output
                  .split(separator: "\n")
                  .map({ $0.trimmingCharacters(in: .whitespaces) })
                  .last(where: { $0.hasPrefix("/") }),
              FileManager.default.isExecutableFile(atPath: path)
        else { return nil }
        return URL(fileURLWithPath: path)
    }

    private static func run(cli: URL, input: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = cli
            process.arguments = ["-p"]

            let stdin = Pipe()
            let stdout = Pipe()
            process.standardInput = stdin
            process.standardOutput = stdout
            process.standardError = FileHandle.nullDevice

            // Drain stdout as it arrives: waiting for exit first would
            // deadlock once the reply outgrew the pipe buffer, and a
            // blocked read in the termination handler could hang the
            // continuation forever.
            let buffer = OutputBuffer()
            stdout.fileHandleForReading.readabilityHandler = { handle in
                buffer.append(handle.availableData)
            }

            let timeoutWork = DispatchWorkItem {
                logger.error("claude -p timed out; terminating")
                process.terminate()
            }

            process.terminationHandler = { process in
                timeoutWork.cancel()
                let handle = stdout.fileHandleForReading
                handle.readabilityHandler = nil
                buffer.append((try? handle.readToEnd()) ?? Data())
                if process.terminationStatus == 0,
                   let text = String(data: buffer.data, encoding: .utf8) {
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
                stdout.fileHandleForReading.readabilityHandler = nil
                continuation.resume(throwing: error)
                return
            }
            DispatchQueue.global().asyncAfter(
                deadline: .now() + timeout, execute: timeoutWork
            )

            // The CLI can exit before the prompt is fully written (not
            // logged in, immediate error): the write then fails on a
            // closed pipe, which the throwing API reports as an error
            // where the legacy `write(_:)` raised an uncatchable
            // ObjC exception. The termination handler already reports
            // the failure, so the error itself needs no handling.
            let stdinHandle = stdin.fileHandleForWriting
            do {
                try stdinHandle.write(contentsOf: Data(input.utf8))
            } catch {
                logger.info("claude -p stdin closed early")
            }
            try? stdinHandle.close()
        }
    }

    /// Collects stdout chunks across the reader queue and the
    /// termination handler's thread.
    private final class OutputBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var _data = Data()

        func append(_ chunk: Data) {
            guard !chunk.isEmpty else { return }
            lock.lock()
            _data.append(chunk)
            lock.unlock()
        }

        var data: Data {
            lock.lock()
            defer { lock.unlock() }
            return _data
        }
    }

    private enum GenerationError: Error {
        case cliFailed(status: Int32)
    }

    private static let logger = Logger(subsystem: "EngHelper", category: "distractors")
}
