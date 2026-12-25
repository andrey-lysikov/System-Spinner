//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import AppKit
import Foundation
import Synchronization

enum SpotlightCommandRunStatus: Equatable, Sendable {
    case running
    case finished(Int32)
    case failed(String)
}

struct SpotlightCommandRun: Identifiable, Equatable, Sendable {
    let id: UUID
    let command: String
    var output = ""
    var status: SpotlightCommandRunStatus = .running

    init(id: UUID = UUID(), command: String, output: String = "", status: SpotlightCommandRunStatus = .running) {
        self.id = id
        self.command = command
        self.output = output
        self.status = status
    }

    var isRunning: Bool { status == .running }
}

final class SpotlightCommandProcess: @unchecked Sendable {
    private let process = Process()
    private let output = Pipe()
    private let input = Pipe()
    private let state = Mutex((terminated: false, launched: false))
    private let events = DispatchQueue(label: "system-spinner.spotlight-command.events")

    init(binary: URL, arguments: [String], environment: [String: String], directory: URL) {
        process.executableURL = binary
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory
        process.standardOutput = output
        process.standardError = output
        process.standardInput = input
    }

    func start(onOutput: @escaping @Sendable (String) -> Void, onFinish: @escaping @Sendable (Int32) -> Void) throws {
        let reader = output.fileHandleForReading
        _ = fcntl(reader.fileDescriptor, F_SETFL, O_NONBLOCK)
        reader.readabilityHandler = { [weak self] handle in
            guard let self else { return }
            self.events.async {
                let (data, eof) = Self.readAvailable(handle.fileDescriptor)
                if eof { handle.readabilityHandler = nil }
                if !data.isEmpty { onOutput(String(decoding: data, as: UTF8.self)) }
            }
        }
        process.terminationHandler = { [weak self] process in
            guard let self else { return }
            let status = process.terminationStatus
            self.events.async {
                reader.readabilityHandler = nil
                let (final, _) = Self.readAvailable(reader.fileDescriptor)
                if !final.isEmpty { onOutput(String(decoding: final, as: UTF8.self)) }
                onFinish(status)
            }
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
                onFinish(-1)
            }
        } catch {
            reader.readabilityHandler = nil
            throw error
        }
    }

    func terminate() {
        let pid: pid_t? = state.withLock { state in
            state.terminated = true
            guard state.launched, process.isRunning else { return nil }
            return process.processIdentifier
        }
        guard let pid, pid > 0 else { return }
        if kill(-pid, SIGTERM) != 0 { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [process] in
            if process.isRunning, kill(-pid, SIGKILL) != 0 { process.terminate() }
        }
    }

    private static func readAvailable(_ fd: Int32) -> (data: Data, eof: Bool) {
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 64 << 10)
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count > 0 {
                result.append(contentsOf: buffer[0..<count])
                continue
            }
            if count < 0, errno == EINTR { continue }
            return (result, count == 0)
        }
    }
}

struct SpotlightOutputSanitizer {
    private enum EscapeState {
        case none, escape, csi, osc, oscEscape
    }

    private var escapeState: EscapeState = .none
    private var overwritesLine = false
    private(set) var output = ""

    mutating func append(_ chunk: String) -> String {
        for character in chunk {
            switch escapeState {
            case .escape:
                if character == "[" { escapeState = .csi } else if character == "]" { escapeState = .osc } else { escapeState = .none }
                continue
            case .csi:
                if character >= "@", character <= "~" { escapeState = .none }
                continue
            case .osc:
                if character == "\u{7}" { escapeState = .none } else if character == "\u{1B}" { escapeState = .oscEscape }
                continue
            case .oscEscape:
                escapeState = character == "\\" ? .none : .osc
                continue
            case .none:
                break
            }
            if character == "\u{1B}" {
                escapeState = .escape
                continue
            }
            if character == "\r" {
                overwritesLine = true
                continue
            }
            if character == "\n" {
                output.append(character)
                overwritesLine = false
                continue
            }
            if character.isNewline {
                output.append("\n")
                overwritesLine = false
                continue
            }
            guard character == "\t" || !character.unicodeScalars.allSatisfy({ $0.value < 32 || $0.value == 127 }) else { continue }
            if overwritesLine {
                if let newline = output.lastIndex(of: "\n") {
                    output.removeSubrange(output.index(after: newline)..<output.endIndex)
                } else {
                    output.removeAll()
                }
                overwritesLine = false
            }
            output.append(character)
        }
        if output.count > 200_000 {
            output = localizedString("…[earlier output truncated]") + "\n" + String(output.suffix(190_000))
        }
        return output
    }
}

enum SpotlightTerminalError: LocalizedError, Equatable {
    case automation
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .automation:
            localizedString("Allow System Spinner to control Terminal in System Settings → Privacy & Security → Automation, then try again.")
        case .failed(let detail):
            String(format: localizedString("Terminal could not run the command: %@"), detail)
        }
    }
}

enum SpotlightTerminalLauncher {
    static func script(_ command: String) -> String {
        """
        const terminal = Application('Terminal');
        if (terminal.running() && terminal.windows.length > 0) {
            terminal.doScript(\(SpotlightJXA.literal(command)), {nextTo: terminal.windows[0]});
        } else {
            terminal.doScript(\(SpotlightJXA.literal(command)));
        }
        terminal.activate();
        return 'ok';
        """
    }

    static func launch(_ command: String) async throws {
        let output = try await SpotlightJXA.run(script(command))
        guard output.hasPrefix("ERROR:") else { return }
        if output.contains("-1743") {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                await MainActor.run { _ = NSWorkspace.shared.open(url) }
            }
            throw SpotlightTerminalError.automation
        }
        let detail = String(output.dropFirst("ERROR:".count).prefix(300))
        throw SpotlightTerminalError.failed(detail)
    }
}
