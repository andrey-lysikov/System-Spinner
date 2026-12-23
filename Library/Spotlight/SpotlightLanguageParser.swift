//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import NaturalLanguage

enum SpotlightCommandKind {
    case note
    case event
    case reminder
}

enum SpotlightLanguageParser {
    private static let actions: Set<String> = [
        "сделай", "сделать", "создай", "создать", "добавь", "добавить", "напомни", "напомнить",
        "запланируй", "запланировать", "поставь", "поставить", "запиши", "записать",
        "make", "create", "add", "schedule", "remind", "write", "new",
    ]

    private static let nouns: [SpotlightCommandKind: Set<String>] = [
        .note: ["заметка", "заметку", "заметки", "note", "notes"],
        .event: ["событие", "события", "встреча", "встречу", "мероприятие", "event", "meeting", "appointment"],
        .reminder: ["напоминание", "напоминания", "reminder", "task", "задача", "задачу"],
    ]

    static func remainder(for kind: SpotlightCommandKind, in text: String) -> String? {
        let tokens = words(in: text)
        if let noun = tokens.first(where: { nouns[kind]?.contains($0.word) == true }),
           tokens[..<noun.index].contains(where: { actions.contains($0.word) })
        {
            return trimmedRemainder(text, after: noun.range)
        }
        if kind == .reminder,
           let action = tokens.first(where: { ["напомни", "напомнить", "remind"].contains($0.word) })
        {
            return trimmedRemainder(text, after: action.range)
        }
        return nil
    }

    private static func trimmedRemainder(_ text: String, after range: Range<String.Index>) -> String {
        text[range.upperBound...].trimmingCharacters(
            in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ":;—–-"))
        )
    }

    static func arithmeticExpression(_ text: String) -> String? {
        var expression: [String] = []
        var numbers = 0
        var operators = 0
        var expectsNumber = true

        for token in words(in: text).map(\.word) {
            if let number = numbersByWord[token] {
                guard expectsNumber else { return nil }
                expression.append(number)
                numbers += 1
                expectsNumber = false
                continue
            }
            if ["на", "по", "равно", "equals", "is", "to"].contains(token) { continue }
            guard let operation = operationsByWord[token] else { return nil }
            guard !expectsNumber else { return nil }
            expression.append(operation)
            operators += 1
            expectsNumber = true
        }
        guard numbers >= 2, operators >= 1, !expectsNumber else { return nil }
        return expression.joined(separator: " ")
    }

    private static func words(in text: String) -> [(word: String, range: Range<String.Index>, index: Int)] {
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        var result: [(String, Range<String.Index>, Int)] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass) { _, range in
            let raw = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { return true }
            let word = raw.lowercased().replacingOccurrences(of: "ё", with: "е")
            result.append((word, range, result.count))
            return true
        }
        return result
    }

    private static let numbersByWord: [String: String] = [
        "ноль": "0", "нуль": "0", "zero": "0",
        "один": "1", "одна": "1", "одну": "1", "one": "1",
        "два": "2", "две": "2", "two": "2",
        "три": "3", "three": "3",
        "четыре": "4", "four": "4",
        "пять": "5", "five": "5",
        "шесть": "6", "six": "6",
        "семь": "7", "seven": "7",
        "восемь": "8", "eight": "8",
        "девять": "9", "nine": "9",
        "десять": "10", "ten": "10",
        "одиннадцать": "11", "eleven": "11",
        "двенадцать": "12", "twelve": "12",
        "двадцать": "20", "twenty": "20",
    ]

    private static let operationsByWord: [String: String] = [
        "плюс": "+", "plus": "+", "add": "+", "+": "+",
        "минус": "-", "minus": "-", "subtract": "-", "-": "-",
        "умножь": "*", "умножить": "*", "умножение": "*", "multiply": "*", "multiplied": "*", "times": "*", "*": "*", "×": "*",
        "раздели": "/", "разделить": "/", "делить": "/", "divide": "/", "divided": "/", "/": "/", "÷": "/",
    ]
}
