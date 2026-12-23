//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation

enum SpotlightMathEvaluator {
    static func evaluate(_ expression: String) -> Double? {
        var parser = SpotlightMathParser(expression)
        guard let value = parser.parseExpression() else { return nil }
        parser.skipWhitespace()
        guard parser.isAtEnd, value.isFinite else { return nil }
        return value
    }
}

private struct SpotlightMathParser {
    private let characters: [Character]
    private var position = 0

    init(_ expression: String) {
        characters = Array(expression)
    }

    var isAtEnd: Bool { position == characters.count }

    mutating func skipWhitespace() {
        while characters.indices.contains(position), characters[position].isWhitespace {
            position += 1
        }
    }

    mutating func parseExpression() -> Double? {
        parseAddition()
    }

    private mutating func parseAddition() -> Double? {
        guard var value = parseMultiplication() else { return nil }
        while true {
            if consume("+") {
                guard let right = parseMultiplication() else { return nil }
                value += right
            } else if consume("-") {
                guard let right = parseMultiplication() else { return nil }
                value -= right
            } else {
                return value
            }
        }
    }

    private mutating func parseMultiplication() -> Double? {
        guard var value = parseUnary() else { return nil }
        while true {
            skipWhitespace()
            if starts(with: "**") { return value }
            if consume("*") {
                guard let right = parseUnary() else { return nil }
                value *= right
            } else if consume("/") {
                guard let right = parseUnary() else { return nil }
                value /= right
            } else {
                return value
            }
        }
    }

    private mutating func parseUnary() -> Double? {
        if consume("+") { return parseUnary() }
        if consume("-") {
            guard let value = parseUnary() else { return nil }
            return -value
        }
        return parsePower()
    }

    private mutating func parsePower() -> Double? {
        guard let base = parsePostfix() else { return nil }
        if consume("**") || consume("^") {
            guard let exponent = parseUnary() else { return nil }
            return pow(base, exponent)
        }
        return base
    }

    private mutating func parsePostfix() -> Double? {
        guard var value = parsePrimary() else { return nil }
        while consume("!") {
            guard value >= 0, value <= 170, value.rounded() == value else { return nil }
            value = value == 0 ? 1 : (1...Int(value)).reduce(1.0) { $0 * Double($1) }
        }
        return value
    }

    private mutating func parsePrimary() -> Double? {
        skipWhitespace()
        guard characters.indices.contains(position) else { return nil }
        if consume("(") {
            guard let value = parseExpression(), consume(")") else { return nil }
            return value
        }
        if characters[position].isNumber || characters[position] == "." {
            return parseNumber()
        }
        if characters[position].isLetter {
            return parseIdentifier()
        }
        return nil
    }

    private mutating func parseNumber() -> Double? {
        skipWhitespace()
        let start = position
        while characters.indices.contains(position), characters[position].isNumber { position += 1 }
        if characters.indices.contains(position), characters[position] == "." {
            position += 1
            while characters.indices.contains(position), characters[position].isNumber { position += 1 }
        }
        guard position > start, characters[start..<position].contains(where: \.isNumber) else {
            position = start
            return nil
        }
        if characters.indices.contains(position), (characters[position] == "e" || characters[position] == "E") {
            let exponentStart = position
            position += 1
            _ = consume("+") || consume("-")
            let digitsStart = position
            while characters.indices.contains(position), characters[position].isNumber { position += 1 }
            if position == digitsStart { position = exponentStart }
        }
        return Double(String(characters[start..<position]))
    }

    private mutating func parseIdentifier() -> Double? {
        let start = position
        while characters.indices.contains(position), characters[position].isLetter || characters[position].isNumber {
            position += 1
        }
        let name = String(characters[start..<position]).lowercased()
        skipWhitespace()
        guard consume("(") else {
            switch name {
            case "pi": return .pi
            case "e": return M_E
            default: return nil
            }
        }

        var arguments: [Double] = []
        if !consume(")") {
            while true {
                guard let value = parseExpression() else { return nil }
                arguments.append(value)
                if consume(")") { break }
                guard consume(",") else { return nil }
            }
        }
        return apply(name, arguments)
    }

    private func apply(_ name: String, _ arguments: [Double]) -> Double? {
        if ["min", "max"].contains(name), let first = arguments.first {
            return arguments.dropFirst().reduce(first) { name == "min" ? min($0, $1) : max($0, $1) }
        }
        if name == "log", arguments.count == 2 {
            return log(arguments[0]) / log(arguments[1])
        }
        guard arguments.count == 1 else {
            if name == "pow", arguments.count == 2 { return pow(arguments[0], arguments[1]) }
            if name == "atan2", arguments.count == 2 { return atan2(arguments[0], arguments[1]) }
            if name == "hypot", arguments.count == 2 { return hypot(arguments[0], arguments[1]) }
            return nil
        }
        let value = arguments[0]
        return switch name {
        case "sqrt": sqrt(value)
        case "cbrt": cbrt(value)
        case "sin": sin(value)
        case "cos": cos(value)
        case "tan": tan(value)
        case "asin": asin(value)
        case "acos": acos(value)
        case "atan": atan(value)
        case "sinh": sinh(value)
        case "cosh": cosh(value)
        case "tanh": tanh(value)
        case "ln": log(value)
        case "log": log10(value)
        case "log2": log2(value)
        case "exp": exp(value)
        case "abs": abs(value)
        case "floor": floor(value)
        case "ceil": ceil(value)
        case "round": value.rounded()
        default: nil
        }
    }

    private mutating func consume(_ token: String) -> Bool {
        skipWhitespace()
        guard starts(with: token) else { return false }
        position += token.count
        return true
    }

    private func starts(with token: String) -> Bool {
        let tokenCharacters = Array(token)
        guard position + tokenCharacters.count <= characters.count else { return false }
        return Array(characters[position..<(position + tokenCharacters.count)]) == tokenCharacters
    }
}
