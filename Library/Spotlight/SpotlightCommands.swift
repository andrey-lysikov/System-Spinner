//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import Observation

struct SpotlightCommand: Identifiable, Hashable, Sendable {
    let name: String
    let url: URL?
    let alias: String?
    var id: String { name }
}

enum SpotlightCommandMode: Equatable, Sendable {
    case inline
    case terminal
}

struct SpotlightCommandInvocation: Equatable, Sendable {
    let command: SpotlightCommand
    let input: String
    let arguments: [String]
    let requiresShell: Bool
    let mode: SpotlightCommandMode
}

struct SpotlightShellParse: Equatable, Sendable {
    var tokens: [String]
    var requiresShell: Bool
}

enum SpotlightShellParser {
    static func parse(_ input: String) -> SpotlightShellParse? {
        var tokens: [String] = []
        var token = ""
        var tokenStarted = false
        var quote: Character?
        var escaped = false
        var shell = false

        func finishToken() {
            guard tokenStarted else { return }
            tokens.append(token)
            token = ""
            tokenStarted = false
        }

        for character in input {
            if escaped {
                token.append(character)
                tokenStarted = true
                escaped = false
                continue
            }
            if character == "\\", quote != "'" {
                escaped = true
                tokenStarted = true
                continue
            }
            if let activeQuote = quote {
                if character == activeQuote { quote = nil } else { token.append(character) }
                tokenStarted = true
                continue
            }
            if character == "'" || character == "\"" {
                quote = character
                tokenStarted = true
                continue
            }
            if character.isWhitespace {
                finishToken()
                if character.isNewline { shell = true }
                continue
            }
            if "|&;<>()".contains(character) {
                finishToken()
                tokens.append(String(character))
                shell = true
                continue
            }
            if "$`".contains(character) || "*?[".contains(character) || (character == "~" && !tokenStarted)
                || (character == "#" && !tokenStarted)
            {
                shell = true
            }
            token.append(character)
            tokenStarted = true
        }
        guard !escaped, quote == nil else { return nil }
        finishToken()
        return SpotlightShellParse(tokens: tokens, requiresShell: shell)
    }

    static func isAssignment(_ token: String) -> Bool {
        guard let equals = token.firstIndex(of: "="), equals != token.startIndex else { return false }
        let name = token[..<equals]
        guard name.first?.isLetter == true || name.first == "_" else { return false }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }
}

enum SpotlightCommandPolicy {
    private static let interactive: Set<String> = [
        "ssh", "sshpass", "sftp", "scp", "telnet", "ftp", "sudo", "su", "login",
        "vim", "vi", "nvim", "emacs", "nano", "pico", "less", "more", "most", "man",
        "top", "htop", "btop", "watch", "fzf", "tmux", "screen", "kimi", "claude", "codex",
        "mysql", "psql", "sqlite3", "redis-cli", "mongo", "mongosh", "ghci", "irb",
        "cd", "pushd", "popd", "source", "alias", "unalias", "export", "unset", "set", "typeset",
        "jobs", "fg", "bg", "wait",
    ]

    private static let inline: Set<String> = [
        "awk", "base64", "basename", "brew", "cal", "cat", "chflags", "chmod", "chown", "cmp",
        "cp", "curl", "cut", "date", "df", "diff", "dig", "dirname", "diskutil", "du", "echo",
        "env", "false", "file", "find", "git", "grep", "gzip", "head", "host", "hostname", "id",
        "ifconfig", "kill", "ln", "ls", "md5", "mkdir", "mv", "networksetup", "open", "pbcopy",
        "pgrep", "ping", "pkill", "plutil", "printenv", "printf", "ps", "pwd", "read", "realpath",
        "rm", "rmdir", "route", "rsync", "sed", "sort", "stat", "sw_vers", "system_profiler", "tail",
        "tar", "tee", "test", "touch", "tr", "true", "uname", "uniq", "uptime", "wc", "which",
        "whoami", "xargs", "yes", "zcat",
    ]

    static func mode(name: String, arguments: [String], alias: String?) -> SpotlightCommandMode {
        if let alias, let parsed = SpotlightShellParser.parse(alias) {
            let tokens = parsed.tokens
            if let first = tokens.first(where: { !SpotlightShellParser.isAssignment($0) && !"|&;<>()".contains($0) }) {
                return mode(name: first, arguments: [], alias: nil)
            }
        }
        if interactive.contains(name) { return .terminal }
        switch name {
        case "nslookup":
            return arguments.contains(where: { !$0.hasPrefix("-") }) ? .inline : .terminal
        case "python", "python3", "node", "ruby", "lua", "R":
            return arguments.isEmpty ? .terminal : .inline
        case "ollama":
            return arguments.first == "run" ? .terminal : .inline
        default:
            return inline.contains(name) ? .inline : .terminal
        }
    }
}

@MainActor
@Observable
final class SpotlightCommandIndex {
    private struct ScanResult: Sendable {
        var commands: [SpotlightCommand]
        var path: String
    }

    private(set) var commands: [SpotlightCommand] = []
    @ObservationIgnored private var byName: [String: SpotlightCommand] = [:]
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    private(set) var searchPath = ""

    func refresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            let found = await Self.scan()
            guard !Task.isCancelled, let self else { return }
            self.commands = found.commands
            self.byName = Dictionary(found.commands.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
            self.searchPath = found.path
        }
    }

    func match(_ input: String) -> SpotlightCommandInvocation? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 4096, let parsed = SpotlightShellParser.parse(text), !parsed.tokens.isEmpty else { return nil }
        guard let commandIndex = parsed.tokens.firstIndex(where: {
            !SpotlightShellParser.isAssignment($0) && !"|&;<>()".contains($0)
        }) else { return nil }
        let name = parsed.tokens[commandIndex]
        guard !name.isEmpty else { return nil }
        let command = byName[name.lowercased()] ?? executable(at: name)
        guard let command else { return nil }
        let assignments = parsed.tokens[..<commandIndex].contains(where: { SpotlightShellParser.isAssignment($0) })
        let arguments = parsed.requiresShell ? [] : Array(parsed.tokens.suffix(from: commandIndex + 1))
        return SpotlightCommandInvocation(
            command: command,
            input: text,
            arguments: arguments,
            requiresShell: parsed.requiresShell || assignments || command.url == nil,
            mode: SpotlightCommandPolicy.mode(name: command.name, arguments: arguments, alias: command.alias)
        )
    }

    private func executable(at path: String) -> SpotlightCommand? {
        guard path.contains("/"), FileManager.default.isExecutableFile(atPath: path) else { return nil }
        return SpotlightCommand(name: path, url: URL(fileURLWithPath: path), alias: nil)
    }

    nonisolated private static func scan() async -> ScanResult {
        let manager = FileManager.default
        let standard = ["/usr/bin", "/bin", "/usr/sbin", "/sbin", "/opt/homebrew/bin", "/usr/local/bin"]
        let inherited = ProcessInfo.processInfo.environment["PATH"] ?? ""
        var shellPath = ""
        var aliases: [String: String] = [:]
        let script = """
            print -r -- '__SYSTEM_SPINNER_PATH__'$PATH
            alias -L
            """
        if let output = try? await SpotlightProcess.run(URL(fileURLWithPath: "/bin/zsh"), ["-lic", script], timeout: 8) {
            let lines = output.components(separatedBy: .newlines)
            if let marker = lines.firstIndex(where: { $0.hasPrefix("__SYSTEM_SPINNER_PATH__") }) {
                shellPath = String(lines[marker].dropFirst("__SYSTEM_SPINNER_PATH__".count))
                for line in lines.suffix(from: marker + 1) {
                    guard let parsed = SpotlightShellParser.parse(line), parsed.tokens.count >= 2,
                        parsed.tokens[0] == "alias"
                    else { continue }
                    let definition = parsed.tokens[1]
                    guard let equals = definition.firstIndex(of: "=") else { continue }
                    aliases[String(definition[..<equals])] = String(definition[definition.index(after: equals)...])
                }
            }
        }
        let path = ([shellPath, inherited] + standard).joined(separator: ":")
        var directories: [String] = []
        for part in path.split(separator: ":").map(String.init) {
            guard part.hasPrefix("/"), !directories.contains(part) else { continue }
            directories.append(part)
        }
        directories.append(contentsOf: standard.filter { !directories.contains($0) })

        var found: [String: SpotlightCommand] = [:]
        for name in ["cd", "pushd", "popd", "source", "alias", "unalias", "export", "unset", "set", "typeset", "jobs", "fg", "bg", "wait"] {
            found[name] = SpotlightCommand(name: name, url: nil, alias: nil)
        }
        for directory in directories {
            let url = URL(fileURLWithPath: directory, isDirectory: true)
            guard let files = try? manager.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
            for file in files {
                let name = file.lastPathComponent
                guard !name.hasPrefix("."), found[name] == nil,
                    (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == false,
                    manager.isExecutableFile(atPath: file.path)
                else { continue }
                found[name] = SpotlightCommand(name: name, url: file, alias: nil)
            }
        }
        for (name, expansion) in aliases where !name.isEmpty {
            found[name] = SpotlightCommand(name: name, url: nil, alias: expansion)
        }
        return ScanResult(commands: found.values.sorted { $0.name < $1.name }, path: directories.joined(separator: ":"))
    }
}
