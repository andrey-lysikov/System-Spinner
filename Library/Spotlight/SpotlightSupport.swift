//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Contacts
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

enum SpotlightPermission: CaseIterable {
    case files
    case contacts
    case events
    case reminders
    case notes
    case mail
    case weather
    case terminal
    case notifications
}

@MainActor
enum SpotlightPermissions {
    static func enabledPermissions() -> [SpotlightPermission] {
        let preferences = Preferences.shared
        var enabled: Set<SpotlightPermission> = [.notifications]
        if SpinnerCatalog.style(validating: preferences.spinnerName).isDrawn {
            enabled.insert(.weather)
        }
        if preferences.usesCustomSpotlight {
            if preferences.spotlightFilesEnabled { enabled.insert(.files) }
            if preferences.spotlightContactsEnabled { enabled.insert(.contacts) }
            if preferences.spotlightCalendarEnabled { enabled.formUnion([.events, .reminders]) }
            if preferences.spotlightNotesEnabled { enabled.insert(.notes) }
            if preferences.spotlightMailEnabled { enabled.insert(.mail) }
            if preferences.spotlightWeatherEnabled { enabled.insert(.weather) }
            if preferences.spotlightCommandsEnabled { enabled.insert(.terminal) }
            if preferences.spotlightActionsEnabled {
                enabled.formUnion([.events, .reminders, .notes, .notifications])
            }
        }
        return SpotlightPermission.allCases.filter { enabled.contains($0) }
    }

    static func requestEnabled() {
        request(enabledPermissions())
    }

    static func request(_ permissions: [SpotlightPermission]) {
        guard !permissions.isEmpty else { return }
        Task {
            for permission in permissions {
                await perform(permission)
            }
        }
    }

    static func automationProbeScript(application: String) -> String {
        """
        const target = Application(\(SpotlightJXA.literal(application)));
        target.name();
        return 'OK';
        """
    }

    private static func perform(_ permission: SpotlightPermission) async {
        switch permission {
        case .files:
            SpotlightFileAccess.requestStandardFolders()
        case .contacts:
            let store = CNContactStore()
            if CNContactStore.authorizationStatus(for: .contacts) == .notDetermined {
                _ = try? await store.requestAccess(for: .contacts)
            }
        case .events:
            _ = await SpotlightEventKit.ensureAccess(.event)
        case .reminders:
            _ = await SpotlightEventKit.ensureAccess(.reminder)
        case .notes:
            _ = try? await SpotlightJXA.run(automationProbeScript(application: "Notes"), timeout: 10)
        case .mail:
            _ = try? await SpotlightJXA.run(automationProbeScript(application: "Mail"), timeout: 10)
        case .weather:
            SkyWeatherService.shared.requestLocationAuthorization()
        case .terminal:
            _ = try? await SpotlightJXA.run(automationProbeScript(application: "Terminal"), timeout: 10)
        case .notifications:
            await NotificationService.shared.requestAuthorization()
        }
    }
}

enum SpotlightJXA {
    static var textPrelude: String {
        #"""
        const LATIN = \#(SpotlightLanguageParser.latinMapJSON);
        function plain(s) { return (s || '').toLowerCase().replace(/ё/g, 'е'); }
        function latin(s) { return (s || '').replace(/[а-я]/g, c => LATIN[c] || c); }
        function fold(s) { return latin(plain(s)); }
        """#
    }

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

    static func literal(_ values: [String]) -> String {
        (try? String(data: JSONEncoder().encode(values), encoding: .utf8)) ?? "[]"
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
