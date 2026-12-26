//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import Synchronization

enum SpotlightProcessError: LocalizedError {
    case launchFailed(String)
    case timedOut(String)
    case nonZeroExit(Int32, String)

    var errorDescription: String? {
        switch self {
        case .launchFailed(let detail):
            String(format: localizedString("Could not start the process: %@"), detail)
        case .timedOut(let detail):
            detail.isEmpty
                ? localizedString("The process timed out.")
                : String(format: localizedString("The process timed out: %@"), detail)
        case .nonZeroExit(let status, let detail):
            detail.isEmpty
                ? String(format: localizedString("The process exited with code %d."), Int(status))
                : String(format: localizedString("The process exited with code %d: %@"), Int(status), detail)
        }
    }
}

enum SpotlightProcess {
    static func run(
        _ binary: URL, _ arguments: [String], stdin: Data? = nil, timeout: TimeInterval = 20, directory: URL? = nil,
        mergeStderr: Bool = true
    ) async throws -> String {
        let result = try await runResult(
            binary, arguments, stdin: stdin, timeout: timeout, directory: directory, mergeStderr: mergeStderr
        )
        guard !result.timedOut else {
            throw SpotlightProcessError.timedOut(result.output)
        }
        guard result.status == 0 else {
            throw SpotlightProcessError.nonZeroExit(result.status, result.output)
        }
        return result.output
    }

    static func runResult(
        _ binary: URL, _ arguments: [String], stdin: Data? = nil, timeout: TimeInterval = 20, directory: URL? = nil,
        mergeStderr: Bool = true
    ) async throws -> (output: String, status: Int32, timedOut: Bool) {
        let box = SpotlightProcessBox(
            binary: binary, arguments: arguments, stdin: stdin, directory: directory, mergeStderr: mergeStderr
        )
        let gate = SpotlightResumeGate()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let finish: @Sendable (Result<(output: String, status: Int32, timedOut: Bool), any Error>) -> Void = { result in
                    if gate.begin() { continuation.resume(with: result) }
                }
                do {
                    try box.start(timeout: timeout) { result in
                        finish(.success((result.output, result.status, result.timedOut)))
                    } onLaunchFailure: { error in
                        finish(.failure(SpotlightProcessError.launchFailed(error.localizedDescription)))
                    }
                } catch {
                    finish(.failure(SpotlightProcessError.launchFailed(error.localizedDescription)))
                }
            }
        } onCancel: {
            box.terminate()
        }
    }
}

private final class SpotlightResumeGate: Sendable {
    private let resumed = Mutex(false)

    func begin() -> Bool {
        resumed.withLock { done in
            if done { return false }
            done = true
            return true
        }
    }
}

private final class SpotlightOutputBuffer: Sendable {
    private let storage = Mutex((data: Data(), finished: false))

    func read(from fd: Int32) -> Bool {
        storage.withLock { state in
            guard !state.finished else { return false }
            var buffer = [UInt8](repeating: 0, count: 64 << 10)
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count < 0, errno == EAGAIN || errno == EINTR { return true }
            guard count > 0 else { return false }
            state.data.append(contentsOf: buffer[0..<count])
            return true
        }
    }

    func finish(draining fd: Int32) -> Data {
        storage.withLock { state in
            if !state.finished {
                state.finished = true
                var buffer = [UInt8](repeating: 0, count: 64 << 10)
                while true {
                    let count = Darwin.read(fd, &buffer, buffer.count)
                    guard count > 0 else { break }
                    state.data.append(contentsOf: buffer[0..<count])
                }
            }
            return state.data
        }
    }
}

private final class SpotlightProcessBox: @unchecked Sendable {
    private static let maxOutputBytes = 2 << 20

    private let process = Process()
    private let outputPipe = Pipe()
    private let errorPipe = Pipe()
    private let stdinData: Data?
    private let collected = SpotlightOutputBuffer()
    private let errorCollected = SpotlightOutputBuffer()
    private let mergeStderr: Bool
    private let state = Mutex((terminated: false, launched: false, timedOut: false))

    init(binary: URL, arguments: [String], stdin: Data?, directory: URL?, mergeStderr: Bool) {
        process.executableURL = binary
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.standardOutput = outputPipe
        process.standardError = mergeStderr ? outputPipe : errorPipe
        self.mergeStderr = mergeStderr
        stdinData = stdin
        if stdin != nil { process.standardInput = Pipe() }
    }

    func start(
        timeout: TimeInterval,
        completion: @escaping @Sendable (SpotlightProcessBoxResult) -> Void,
        onLaunchFailure: @escaping @Sendable (any Error) -> Void
    ) throws {
        if state.withLock({ $0.terminated }) {
            completion(SpotlightProcessBoxResult(output: "", status: -1, timedOut: false))
            return
        }
        let reader = outputPipe.fileHandleForReading
        _ = fcntl(reader.fileDescriptor, F_SETFL, O_NONBLOCK)
        reader.readabilityHandler = { [weak self] handle in
            guard let self else { return }
            if !self.collected.read(from: handle.fileDescriptor) {
                handle.readabilityHandler = nil
            }
        }
        let errorReader = errorPipe.fileHandleForReading
        if !mergeStderr {
            _ = fcntl(errorReader.fileDescriptor, F_SETFL, O_NONBLOCK)
            errorReader.readabilityHandler = { [weak self] handle in
                guard let self else { return }
                if !self.errorCollected.read(from: handle.fileDescriptor) {
                    handle.readabilityHandler = nil
                }
            }
        }
        process.terminationHandler = { [weak self] finishedProcess in
            guard let self else { return }
            let reader = self.outputPipe.fileHandleForReading
            reader.readabilityHandler = nil
            let data = self.collected.finish(draining: reader.fileDescriptor)
            var errorText = ""
            if !self.mergeStderr {
                let errorReader = self.errorPipe.fileHandleForReading
                errorReader.readabilityHandler = nil
                let errorData = self.errorCollected.finish(draining: errorReader.fileDescriptor)
                errorText = String(
                    decoding: errorData.prefix(Self.maxOutputBytes), as: UTF8.self
                ).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let timedOut = self.state.withLock { $0.timedOut }
            let prefix = data.prefix(Self.maxOutputBytes)
            var text = String(decoding: prefix, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if data.count > Self.maxOutputBytes {
                text += "\n" + localizedString("[output truncated]")
            }
            if !errorText.isEmpty, finishedProcess.terminationStatus != 0 {
                text += text.isEmpty ? errorText : "\n" + errorText
            }
            completion(SpotlightProcessBoxResult(output: text, status: finishedProcess.terminationStatus, timedOut: timedOut))
        }
        do {
            let launched = try state.withLock { state in
                guard !state.terminated else { return false }
                try process.run()
                setpgid(process.processIdentifier, process.processIdentifier)
                state.launched = true
                return true
            }
            if !launched {
                reader.readabilityHandler = nil
                if !mergeStderr { errorReader.readabilityHandler = nil }
                completion(SpotlightProcessBoxResult(output: "", status: -1, timedOut: false))
                return
            }
        } catch {
            reader.readabilityHandler = nil
            if !mergeStderr { errorReader.readabilityHandler = nil }
            onLaunchFailure(error)
            return
        }
        if let stdinData, let pipe = process.standardInput as? Pipe {
            let writer = pipe.fileHandleForWriting
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
            DispatchQueue.global().async {
                stdinData.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    var offset = 0
                    while offset < raw.count {
                        let count = write(writer.fileDescriptor, base + offset, raw.count - offset)
                        if count < 0, errno == EINTR { continue }
                        guard count > 0 else { break }
                        offset += count
                    }
                }
                try? writer.close()
            }
        }
        let clampedTimeout = max(0.05, timeout)
        DispatchQueue.global().asyncAfter(deadline: .now() + clampedTimeout) { [weak self] in
            self?.terminate(markTimedOut: true)
        }
    }

    func terminate(markTimedOut: Bool = false) {
        let pid: pid_t? = state.withLock { state in
            guard !state.terminated else { return nil }
            state.terminated = true
            if markTimedOut, state.launched, process.isRunning { state.timedOut = true }
            guard state.launched, process.isRunning else { return nil }
            return process.processIdentifier
        }
        guard let pid, pid > 0 else { return }
        let process = self.process
        if kill(-pid, SIGTERM) != 0 { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            if process.isRunning, kill(-pid, SIGKILL) != 0 { process.terminate() }
        }
    }
}

private struct SpotlightProcessBoxResult: Sendable {
    let output: String
    let status: Int32
    let timedOut: Bool
}

enum SpotlightJXA {
    static let textPrelude = #"""
        const LATIN = { а: 'a', б: 'b', в: 'v', г: 'g', д: 'd', е: 'e', ж: 'zh', з: 'z', и: 'i', й: 'y', к: 'k', л: 'l', м: 'm', н: 'n',
          о: 'o', п: 'p', р: 'r', с: 's', т: 't', у: 'u', ф: 'f', х: 'kh', ц: 'ts', ч: 'ch', ш: 'sh', щ: 'shch', ъ: '', ы: 'y', ь: '',
          э: 'e', ю: 'yu', я: 'ya' };
        function plain(s) { return (s || '').toLowerCase().replace(/ё/g, 'е'); }
        function latin(s) { return (s || '').replace(/[а-я]/g, c => LATIN[c] || c); }
        function fold(s) { return latin(plain(s)); }
        function cut(q) {
          const words = plain(q).split(/[^\p{L}\p{N}]+/u).filter(w => w.length > 1);
          const long = words.filter(w => w.length > 2);
          return (long.length ? long : words).map(w => w.length >= 7 ? w.slice(0, -2) : w.length >= 5 ? w.slice(0, -1) : w);
        }
        function stems(q) { return cut(q).map(latin); }
        function searchStems(q) {
          const original = cut(q);
          const result = [];
          for (const stem of original.concat(original.map(latin))) {
            if (!result.includes(stem)) result.push(stem);
          }
          return result;
        }
        """#

    static func run(prelude: String = "", _ body: String, timeout: TimeInterval = 30) async throws -> String {
        let script = """
            \(prelude)
            function main() { \(body) }
            let out;
            try { out = String(main()); } catch (e) { out = 'ERROR:' + (e.errorNumber || '') + ':' + e.message; }
            out
            """
        do {
            let raw = try await SpotlightProcess.run(
                URL(fileURLWithPath: "/usr/bin/osascript"), ["-l", "JavaScript", "-"],
                stdin: Data(script.utf8), timeout: timeout, mergeStderr: false
            )
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch SpotlightProcessError.nonZeroExit(_, let output) {
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("ERROR:") || trimmed.isEmpty { return trimmed }
            return "ERROR:0:\(String(trimmed.prefix(1000)))"
        }
    }

    static func literal(_ value: String) -> String {
        (try? String(data: JSONEncoder().encode(value), encoding: .utf8)) ?? "\"\""
    }

    static func failure(_ out: String, app: String) -> String {
        if out.contains("-1743") {
            return String(
                format: localizedString("System Spinner is not allowed to control %@. Allow access in System Settings → Privacy & Security → Automation, then try again."),
                app
            )
        }
        let detail = out.hasPrefix("ERROR:") ? String(out.dropFirst("ERROR:".count)) : out
        return String(format: localizedString("%@ could not complete the request: %@"), app, String(detail.prefix(300)))
    }
}
