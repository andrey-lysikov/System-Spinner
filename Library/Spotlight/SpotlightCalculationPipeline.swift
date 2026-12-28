//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation

struct SpotlightCalculationPlan: Equatable {
    let source: String
    let expression: SpotlightCalculationExpression
    let targetCurrency: String

    var requiresRates: Bool { expression.containsCurrency }
    var currencyTarget: String { expression.explicitCurrencyTarget ?? targetCurrency }
}

indirect enum SpotlightCalculationExpression: Equatable {
    case number(Double)
    case unit(amount: Double, name: String)
    case currency(amount: Double, code: String)
    case percent(SpotlightCalculationExpression)
    case unary(String, SpotlightCalculationExpression)
    case binary(String, SpotlightCalculationExpression, SpotlightCalculationExpression)
    case conversion(SpotlightCalculationExpression, String)
    case function(String, [SpotlightCalculationExpression])

    var containsCurrency: Bool {
        switch self {
        case .currency: true
        case .number, .unit: false
        case .percent(let expression), .unary(_, let expression), .conversion(let expression, _):
            expression.containsCurrency
        case .binary(_, let left, let right):
            left.containsCurrency || right.containsCurrency
        case .function(_, let arguments):
            arguments.contains(where: \.containsCurrency)
        }
    }

    var isComposite: Bool {
        guard hasQuantityOrPercent else { return false }
        return switch self {
        case .binary:
            true
        case .function(_, let arguments):
            arguments.contains(where: \.hasQuantityOrPercent)
        case .unary(_, let expression), .conversion(let expression, _):
            expression.isComposite
        case .percent:
            false
        case .number, .unit, .currency:
            false
        }
    }

    var normalizingTrailingConversion: SpotlightCalculationExpression {
        if case .binary(let operation, let left, .conversion(let right, let target)) = self {
            return .conversion(.binary(operation, left, right), target)
        }
        return self
    }

    var explicitCurrencyTarget: String? {
        switch self {
        case .conversion(let expression, let target) where expression.containsCurrency:
            SpotlightInterpreter.currencyCode(target)
        case .conversion(let expression, _), .unary(_, let expression), .percent(let expression):
            expression.explicitCurrencyTarget
        case .binary(_, let left, let right):
            left.explicitCurrencyTarget ?? right.explicitCurrencyTarget
        case .function(_, let arguments):
            arguments.compactMap(\.explicitCurrencyTarget).first
        case .number, .unit, .currency:
            nil
        }
    }

    var hasQuantity: Bool {
        switch self {
        case .unit, .currency: true
        case .number, .percent: false
        case .unary(_, let expression), .conversion(let expression, _): expression.hasQuantity
        case .binary(_, let left, let right): left.hasQuantity || right.hasQuantity
        case .function(_, let arguments): arguments.contains(where: \.hasQuantity)
        }
    }

    var operationCount: Int {
        switch self {
        case .number, .unit, .currency, .percent: 0
        case .unary(_, let expression), .conversion(let expression, _): expression.operationCount
        case .binary(_, let left, let right): 1 + left.operationCount + right.operationCount
        case .function(_, let arguments): arguments.reduce(0) { $0 + $1.operationCount }
        }
    }

    var hasQuantityOrPercent: Bool {
        switch self {
        case .unit, .currency, .percent: true
        case .number: false
        case .unary(_, let expression), .conversion(let expression, _): expression.hasQuantityOrPercent
        case .binary(_, let left, let right): left.hasQuantityOrPercent || right.hasQuantityOrPercent
        case .function(_, let arguments): arguments.contains(where: \.hasQuantityOrPercent)
        }
    }
}

struct SpotlightCalculationOutput: Equatable {
    enum Kind: Equatable {
        case number
        case unit(String)
        case currency(String)
    }

    let value: Double
    let kind: Kind
    let rateDate: String?
}

enum SpotlightCalculationPipeline {
    static func parse(
        _ text: String, targetCurrency: String, allowsUnits: Bool = true, allowsCurrencies: Bool = true
    ) -> SpotlightCalculationPlan? {
        guard text.count <= 240 else { return nil }
        let normalized = SpotlightInterpreter.normalizedMathExpression(text, replacingPercentages: false)
        var parser = SpotlightCalculationParser(
            normalized, allowsUnits: allowsUnits, allowsCurrencies: allowsCurrencies
        )
        guard let parsed = parser.parseExpression() else { return nil }
        let expression = parsed.normalizingTrailingConversion
        guard expression.isComposite else { return nil }
        parser.skipWhitespace()
        guard parser.isAtEnd else { return nil }
        return SpotlightCalculationPlan(
            source: text, expression: expression, targetCurrency: targetCurrency.uppercased()
        )
    }

    static func evaluate(
        _ plan: SpotlightCalculationPlan, rates: SpotlightRates.Table? = nil
    ) -> SpotlightCalculationOutput? {
        guard let value = evaluate(plan.expression, targetCurrency: plan.targetCurrency, rates: rates) else { return nil }
        let resolved: SpotlightCalculationValue
        if case .currency(let amount, let code, false) = value, code != plan.targetCurrency {
            guard let converted = convertCurrency(
                amount, from: code, to: plan.targetCurrency, rates: rates
            ) else { return nil }
            resolved = .currency(converted, plan.targetCurrency, false)
        } else {
            resolved = value
        }
        let output: SpotlightCalculationOutput
        switch resolved {
        case .number(let number), .percent(let number):
            output = SpotlightCalculationOutput(value: number, kind: .number, rateDate: nil)
        case .unit(let amount, let unit):
            output = SpotlightCalculationOutput(value: amount, kind: .unit(unit.symbol), rateDate: nil)
        case .currency(let amount, let code, _):
            output = SpotlightCalculationOutput(value: amount, kind: .currency(code), rateDate: rates?.date)
        }
        return output.value.isFinite ? output : nil
    }

    private static func evaluate(
        _ expression: SpotlightCalculationExpression, targetCurrency: String, rates: SpotlightRates.Table?
    ) -> SpotlightCalculationValue? {
        switch expression {
        case .number(let value):
            return finite(value).map { .number($0) }
        case .unit(let amount, let name):
            guard let unit = SpotlightInterpreter.unit(named: name) else { return nil }
            return finite(amount).map { .unit($0, unit) }
        case .currency(let amount, let code):
            return finite(amount).map { .currency($0, code, false) }
        case .percent(let expression):
            guard let value = evaluate(expression, targetCurrency: targetCurrency, rates: rates),
                case .number(let number) = value
            else { return nil }
            return finite(number).map { .percent($0) }
        case .unary(let operation, let expression):
            guard let value = evaluate(expression, targetCurrency: targetCurrency, rates: rates) else { return nil }
            return operation == "-" ? value.negated : value
        case .binary(let operation, let left, let right):
            guard let left = evaluate(left, targetCurrency: targetCurrency, rates: rates),
                let right = evaluate(right, targetCurrency: targetCurrency, rates: rates)
            else { return nil }
            return apply(operation, left: left, right: right, targetCurrency: targetCurrency, rates: rates)
        case .conversion(let expression, let target):
            guard let value = evaluate(expression, targetCurrency: targetCurrency, rates: rates) else { return nil }
            switch value {
            case .unit(let amount, let unit):
                guard let targetUnit = SpotlightInterpreter.unit(named: target),
                    SpotlightInterpreter.compatibleUnits(unit, targetUnit)
                else { return nil }
                let converted = Measurement(value: amount, unit: unit).converted(to: targetUnit).value
                return finite(converted).map { .unit($0, targetUnit) }
            case .currency(let amount, let code, _):
                let targetCode = SpotlightInterpreter.currencyCode(target)
                guard let converted = convertCurrency(amount, from: code, to: targetCode, rates: rates)
                else { return nil }
                return .currency(converted, targetCode, true)
            case .number, .percent:
                return nil
            }
        case .function(let name, let arguments):
            var values: [Double] = []
            for argument in arguments {
                guard let value = evaluate(argument, targetCurrency: targetCurrency, rates: rates) else { return nil }
                switch value {
                case .number(let number), .percent(let number): values.append(number)
                case .unit, .currency: return nil
                }
            }
            return applyFunction(name, values).flatMap(finite).map { .number($0) }
        }
    }

    private static func apply(
        _ operation: String, left: SpotlightCalculationValue, right: SpotlightCalculationValue,
        targetCurrency: String, rates: SpotlightRates.Table?
    ) -> SpotlightCalculationValue? {
        if ["+", "-"].contains(operation), case .percent(let percent) = right {
            let factor = percent / 100 * (operation == "+" ? 1 : -1)
            return left.multiplied(by: 1 + factor)
        }
        let left = left.percentAsNumber
        let right = right.percentAsNumber
        switch operation {
        case "+", "-":
            return add(left, right: right, subtracting: operation == "-", targetCurrency: targetCurrency, rates: rates)
        case "*":
            return multiply(left, right)
        case "/":
            return divide(left, right)
        case "**":
            guard let base = left.scalar, let exponent = right.scalar else { return nil }
            return finite(pow(base, exponent)).map { .number($0) }
        default:
            return nil
        }
    }

    private static func add(
        _ left: SpotlightCalculationValue, right: SpotlightCalculationValue, subtracting: Bool,
        targetCurrency: String, rates: SpotlightRates.Table?
    ) -> SpotlightCalculationValue? {
        let sign = subtracting ? -1.0 : 1.0
        switch (left, right) {
        case (.number(let a), .number(let b)), (.number(let a), .percent(let b)),
            (.percent(let a), .number(let b)), (.percent(let a), .percent(let b)):
            return finite(a + sign * b).map { .number($0) }
        case (.unit(let a, let unit), .unit(let b, let other)):
            guard SpotlightInterpreter.compatibleUnits(unit, other) else { return nil }
            let converted = Measurement(value: b, unit: other).converted(to: unit).value
            return finite(a + sign * converted).map { .unit($0, unit) }
        case (.unit(let a, let unit), .number(let b)), (.unit(let a, let unit), .percent(let b)):
            return finite(a + sign * b).map { .unit($0, unit) }
        case (.number(let a), .unit(let b, let unit)), (.percent(let a), .unit(let b, let unit)):
            return finite(a + sign * b).map { .unit($0, unit) }
        case (.currency(let a, let code, let explicitA), .currency(let b, let other, let explicitB)):
            let target = explicitA ? code : (explicitB ? other : targetCurrency)
            guard let convertedA = convertCurrency(a, from: code, to: target, rates: rates),
                let convertedB = convertCurrency(b, from: other, to: target, rates: rates)
            else { return nil }
            return finite(convertedA + sign * convertedB).map { .currency($0, target, explicitA || explicitB) }
        case (.currency(let a, let code, let explicit), .number(let b)),
            (.currency(let a, let code, let explicit), .percent(let b)):
            return finite(a + sign * b).map { .currency($0, code, explicit) }
        case (.number(let a), .currency(let b, let code, let explicit)),
            (.percent(let a), .currency(let b, let code, let explicit)):
            return finite(a + sign * b).map { .currency($0, code, explicit) }
        default:
            return nil
        }
    }

    private static func multiply(
        _ left: SpotlightCalculationValue, _ right: SpotlightCalculationValue
    ) -> SpotlightCalculationValue? {
        switch (left, right) {
        case (.number(let a), .number(let b)), (.number(let a), .percent(let b)),
            (.percent(let a), .number(let b)), (.percent(let a), .percent(let b)):
            return finite(a * b).map { .number($0) }
        case (.unit(let amount, let unit), .number(let factor)), (.unit(let amount, let unit), .percent(let factor)):
            return finite(amount * factor).map { .unit($0, unit) }
        case (.number(let factor), .unit(let amount, let unit)), (.percent(let factor), .unit(let amount, let unit)):
            return finite(amount * factor).map { .unit($0, unit) }
        case (.currency(let amount, let code, let explicit), .number(let factor)),
            (.currency(let amount, let code, let explicit), .percent(let factor)):
            return finite(amount * factor).map { .currency($0, code, explicit) }
        case (.number(let factor), .currency(let amount, let code, let explicit)),
            (.percent(let factor), .currency(let amount, let code, let explicit)):
            return finite(amount * factor).map { .currency($0, code, explicit) }
        default:
            return nil
        }
    }

    private static func divide(
        _ left: SpotlightCalculationValue, _ right: SpotlightCalculationValue
    ) -> SpotlightCalculationValue? {
        guard let divisor = right.scalar, divisor != 0 else { return nil }
        switch left {
        case .number(let value), .percent(let value): return finite(value / divisor).map { .number($0) }
        case .unit(let amount, let unit): return finite(amount / divisor).map { .unit($0, unit) }
        case .currency(let amount, let code, let explicit):
            return finite(amount / divisor).map { .currency($0, code, explicit) }
        }
    }

    private static func convertCurrency(
        _ amount: Double, from: String, to: String, rates: SpotlightRates.Table?
    ) -> Double? {
        guard let rates else { return nil }
        return SpotlightRates.convert(amount: amount, from: from, to: to, table: rates)?.value
    }

    private static func finite(_ value: Double) -> Double? {
        value.isFinite ? value : nil
    }

    private static func applyFunction(_ name: String, _ arguments: [Double]) -> Double? {
        if name == "fact", arguments.count == 1, let value = arguments.first,
            value >= 0, value <= 170, value.rounded() == value
        {
            return value == 0 ? 1 : (1...Int(value)).reduce(1.0) { $0 * Double($1) }
        }
        if ["min", "max"].contains(name), let first = arguments.first {
            return arguments.dropFirst().reduce(first) { name == "min" ? min($0, $1) : max($0, $1) }
        }
        if name == "log", arguments.count == 2 { return log(arguments[0]) / log(arguments[1]) }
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
}

private enum SpotlightCalculationValue {
    case number(Double)
    case percent(Double)
    case unit(Double, Dimension)
    case currency(Double, String, Bool)

    var scalar: Double? {
        switch self {
        case .number(let value): value
        case .percent(let value): value / 100
        case .unit, .currency: nil
        }
    }

    var percentAsNumber: SpotlightCalculationValue {
        if case .percent(let value) = self { return .number(value / 100) }
        return self
    }

    var negated: SpotlightCalculationValue {
        switch self {
        case .number(let value): .number(-value)
        case .percent(let value): .percent(-value)
        case .unit(let amount, let unit): .unit(-amount, unit)
        case .currency(let amount, let code, let explicit): .currency(-amount, code, explicit)
        }
    }

    func multiplied(by factor: Double) -> SpotlightCalculationValue {
        switch self {
        case .number(let value): .number(value * factor)
        case .percent(let value): .number(value / 100 * factor)
        case .unit(let amount, let unit): .unit(amount * factor, unit)
        case .currency(let amount, let code, let explicit): .currency(amount * factor, code, explicit)
        }
    }
}

private struct SpotlightCalculationParser {
    private let characters: [Character]
    private var position = 0
    private let allowsUnits: Bool
    private let allowsCurrencies: Bool

    init(_ expression: String, allowsUnits: Bool, allowsCurrencies: Bool) {
        characters = Array(expression)
        self.allowsUnits = allowsUnits
        self.allowsCurrencies = allowsCurrencies
    }

    var isAtEnd: Bool { position == characters.count }

    mutating func skipWhitespace() {
        while characters.indices.contains(position), characters[position].isWhitespace { position += 1 }
    }

    mutating func parseExpression() -> SpotlightCalculationExpression? { parseAddition() }

    private mutating func parseAddition() -> SpotlightCalculationExpression? {
        guard var value = parseMultiplication() else { return nil }
        while true {
            if consume("+") {
                guard let right = parseMultiplication() else { return nil }
                value = .binary("+", value, right)
            } else if consume("-") {
                guard let right = parseMultiplication() else { return nil }
                value = .binary("-", value, right)
            } else {
                return value
            }
        }
    }

    private mutating func parseMultiplication() -> SpotlightCalculationExpression? {
        guard var value = parseUnary() else { return nil }
        while true {
            skipWhitespace()
            if starts(with: "**") { return value }
            if let percent = percentPrefix(value), let connector = consumeAny(["of", "от", "к", "to"]) {
                guard let right = parseUnary() else { return nil }
                if let sign = percent.sign {
                    let one = SpotlightCalculationExpression.number(1)
                    let percent = SpotlightCalculationExpression.percent(percent.expression)
                    let adjusted = SpotlightCalculationExpression.binary(sign, one, percent)
                    value = .binary("*", right, adjusted)
                } else {
                    guard connector == "of" || connector == "от" else { return nil }
                    value = .binary("*", value, right)
                }
            } else if consume("*") {
                guard let right = parseUnary() else { return nil }
                value = .binary("*", value, right)
            } else if consume("/") {
                guard let right = parseUnary() else { return nil }
                value = .binary("/", value, right)
            } else {
                return value
            }
        }
    }

    private mutating func parseUnary() -> SpotlightCalculationExpression? {
        if consume("+") {
            guard let value = parseUnary() else { return nil }
            return .unary("+", value)
        }
        if consume("-") {
            guard let value = parseUnary() else { return nil }
            return .unary("-", value)
        }
        return parsePower()
    }

    private mutating func parsePower() -> SpotlightCalculationExpression? {
        guard let base = parseConversion() else { return nil }
        if consume("**") || consume("^") {
            guard let exponent = parseUnary() else { return nil }
            return .binary("**", base, exponent)
        }
        return base
    }

    private mutating func parseConversion() -> SpotlightCalculationExpression? {
        guard var value = parsePostfix() else { return nil }
        while consumeAny(["in", "to", "в"]) != nil {
            guard let target = parseUnitToken() else { return nil }
            value = .conversion(value, target)
        }
        return value
    }

    private mutating func parsePostfix() -> SpotlightCalculationExpression? {
        guard var value = parsePrimary() else { return nil }
        while true {
            if consume("!") {
                value = .function("fact", [value])
            } else if consume("%") {
                value = .percent(value)
            } else {
                return value
            }
        }
    }

    private mutating func parsePrimary() -> SpotlightCalculationExpression? {
        skipWhitespace()
        guard characters.indices.contains(position) else { return nil }
        if consume("(") {
            guard let value = parseExpression(), consume(")") else { return nil }
            return value
        }
        if characters[position].isNumber || characters[position] == "." {
            guard let number = parseNumber() else { return nil }
            let suffixStart = position
            guard let suffix = parseUnitToken() else { return .number(number) }
            if ["in", "to", "в"].contains(suffix) {
                position = suffixStart
                return .number(number)
            }
            if allowsUnits, SpotlightInterpreter.unit(named: suffix) != nil { return .unit(amount: number, name: suffix) }
            let code = SpotlightInterpreter.currencyCode(suffix)
            if allowsCurrencies, SpotlightInterpreter.isCurrency(suffix) { return .currency(amount: number, code: code) }
            return nil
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
        if characters.indices.contains(position), characters[position] == "e" || characters[position] == "E" {
            let exponentStart = position
            position += 1
            _ = consume("+") || consume("-")
            let digitsStart = position
            while characters.indices.contains(position), characters[position].isNumber { position += 1 }
            if position == digitsStart { position = exponentStart }
        }
        return Double(String(characters[start..<position]))
    }

    private mutating func parseIdentifier() -> SpotlightCalculationExpression? {
        let start = position
        while characters.indices.contains(position), characters[position].isLetter || characters[position].isNumber {
            position += 1
        }
        let name = String(characters[start..<position]).lowercased()
        skipWhitespace()
        guard consume("(") else {
            switch name {
            case "pi": return .number(.pi)
            case "e": return .number(M_E)
            default: return nil
            }
        }
        var arguments: [SpotlightCalculationExpression] = []
        if !consume(")") {
            while true {
                guard let value = parseExpression() else { return nil }
                arguments.append(value)
                if consume(")") { break }
                guard consume(",") else { return nil }
            }
        }
        return .function(name, arguments)
    }

    private mutating func parseUnitToken() -> String? {
        skipWhitespace()
        let start = position
        if characters.indices.contains(position), "$€£₽¥元".contains(characters[position]) {
            position += 1
        } else {
            while characters.indices.contains(position) {
                let character = characters[position]
                if character.isWhitespace || "+-*/^%()!,".contains(character) { break }
                position += 1
            }
        }
        guard position > start else { return nil }
        return String(characters[start..<position]).lowercased().trimmingCharacters(in: .punctuationCharacters)
    }

    private func percentPrefix(
        _ expression: SpotlightCalculationExpression
    ) -> (sign: String?, expression: SpotlightCalculationExpression)? {
        switch expression {
        case .percent(let value): (nil, value)
        case .unary(let sign, .percent(let value)) where sign == "+" || sign == "-": (sign, value)
        default: nil
        }
    }

    private mutating func consumeAny(_ words: [String]) -> String? {
        skipWhitespace()
        let start = position
        while characters.indices.contains(position), characters[position].isLetter { position += 1 }
        guard position > start else { return nil }
        let word = String(characters[start..<position]).lowercased()
        guard words.contains(word) else {
            position = start
            return nil
        }
        return word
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
