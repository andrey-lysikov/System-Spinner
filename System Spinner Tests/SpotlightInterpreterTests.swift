//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import AppKit
import Foundation
import Synchronization
import Testing
@testable import System_Spinner

private func localizedNumber(_ text: String) -> Double? {
    let formatter = NumberFormatter()
    formatter.locale = .current
    formatter.numberStyle = .decimal
    return formatter.number(from: text)?.doubleValue
}

private func fixedNow() -> Date {
    var calendar = Calendar.current
    calendar.locale = Locale(identifier: "en_US_POSIX")
    let components = DateComponents(year: 2026, month: 12, day: 23, hour: 12, minute: 0, second: 0)
    return calendar.date(from: components)!
}

private func components(_ date: Date) -> DateComponents {
    Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
}

private func pipelineOutput(
    _ input: String, targetCurrency: String = "RUB", rates: SpotlightRates.Table? = nil
) -> SpotlightCalculationOutput? {
    var features = SpotlightInterpreter.Features()
    features.targetCurrency = targetCurrency
    guard case .calculationPipeline(let plan)? = SpotlightInterpreter.interpret(input, features: features) else {
        return nil
    }
    return SpotlightCalculationPipeline.evaluate(plan, rates: rates)
}

@Suite("Spotlight classic interpreter")
struct SpotlightClassicInterpreterTests {
    @Test func calculatorAndPercentages() throws {
        let basic = try #require(SpotlightInterpreter.interpret("2 + 2 * 3", features: .init()))
        guard case .calculation(let expression, let value) = basic else {
            Issue.record("Expected calculation, got \(basic)")
            return
        }
        #expect(expression == "2 + 2 * 3")
        #expect(localizedNumber(value) == 8)

        for (input, expected) in [
            ("15% of 200", 30.0), ("15% от 200", 30.0), ("+10% к 300", 330.0), ("-5% от 200", 190.0),
            ("682700-15%", 580_295.0), ("682700 + 15%", 785_105.0), ("100-12,5%", 87.5), ("200 * 15%", 30.0),
        ] {
            let intent = SpotlightInterpreter.interpret(input, features: .init())
            guard case .calculation(_, let result)? = intent else {
                Issue.record("Expected percentage calculation for \(input)")
                continue
            }
            let number = try #require(localizedNumber(result))
            #expect(abs(number - expected) < 0.000001)
        }

        guard case .calculation(_, let power)? = SpotlightInterpreter.interpret("2^3", features: .init()) else {
            Issue.record("Expected exponentiation")
            return
        }
        #expect(localizedNumber(power) == 8)

        for (input, expected) in [("два плюс два", 4.0), ("два умножить на три", 6.0), ("восемь разделить на четыре", 2.0)] {
            guard case .calculation(let expression, let result)? = SpotlightInterpreter.interpret(input, features: .init()) else {
                Issue.record("Expected natural-language calculation for \(input)")
                continue
            }
            #expect(expression == input)
            #expect(localizedNumber(result) == expected)
        }
    }

    @Test func scientificCalculatorAndConstants() throws {
        let cases: [(String, Double)] = [
            ("sqrt(16) + 2^3", 12),
            ("max(2,7,4) + log(100)", 9),
            ("sin(pi/2) + cos(0)", 2),
            ("5! / 10", 12),
            ("0!", 1),
            ("корень(81)", 9),
            ("2,5 * max(4, 6)", 15),
            ("1e3 / 100", 10),
            ("-2^2", -4),
            ("2^3^2", 512),
            ("pow(2, 10) + hypot(3, 4)", 1029),
        ]
        for (input, expected) in cases {
            guard case .calculation(_, let result)? = SpotlightInterpreter.interpret(input, features: .init()),
                let number = localizedNumber(result)
            else {
                Issue.record("Expected calculation for \(input)")
                continue
            }
            #expect(abs(number - expected) < 0.000001, "Input: \(input)")
        }
    }

    @Test func verbalMathFormsUseTheScientificCalculator() throws {
        let cases: [(String, Double)] = [
            ("Корень из 10", sqrt(10)),
            ("из 10 корень", sqrt(10)),
            ("из 16 квадратный корень", 4),
            ("of 25 square root", 5),
            ("81 Quadratwurzel", 9),
            ("49 racine carrée", 7),
            ("64 radice quadrata", 8),
            ("36 جذر تربيعي", 6),
            ("100 平方根", 10),
            ("144 ルート", 12),
            ("27 立方根", 3),
            ("квадратный корень из 16 плюс 4", 8),
            ("square root of 25 plus 1", 6),
            ("Quadratwurzel aus 81", 9),
            ("racine carrée de 49", 7),
            ("radice quadrata di 64", 8),
            ("جذر تربيعي 36", 6),
            ("平方根 100", 10),
            ("ルート 144", 12),
            ("立方根 27", 3),
            ("sine of 0", 0),
            ("косинус 0", 1),
            ("natural logarithm of e", 1),
            ("логарифм 100", 2),
            ("модуль -5", 5),
            ("round down 3.9", 3),
            ("2 в квадрате", 4),
            ("3 cubed", 27),
            ("факториал 5", 120),
            ("factorial of 6", 720),
            ("5 factorielle", 120),
        ]
        for (input, expected) in cases {
            guard case .calculation(_, let result)? = SpotlightInterpreter.interpret(input, features: .init()),
                let number = localizedNumber(result)
            else {
                Issue.record("Expected verbal calculation for \(input)")
                continue
            }
            #expect(abs(number - expected) < 0.000001, "Input: \(input)")
        }
    }

    @Test func mathGrammarRejectsCodeAndIncompleteInput() {
        #expect(SpotlightInterpreter.mathExpression("2+") == nil)
        #expect(SpotlightInterpreter.mathExpression("(2+2") == nil)
        #expect(SpotlightInterpreter.mathExpression("2+)") == nil)
        #expect(SpotlightInterpreter.mathExpression("globalThis.process") == nil)
        #expect(SpotlightInterpreter.mathExpression("Math.max(1,2)") == nil)
        #expect(SpotlightInterpreter.mathExpression(String(repeating: "1+", count: 100) + "1") == nil)
        #expect(SpotlightInterpreter.evaluate("квадратный корень из 16 плюс 4") == "8")
        #expect(SpotlightInterpreter.evaluate("sqrt(16) + 4") == "8")
        #expect(SpotlightInterpreter.mathExpression("2^3") == "2**3")
        #expect(SpotlightInterpreter.mathExpression("квадратный корень из 16 плюс 4") == "sqrt(16) + 4")
        #expect(SpotlightInterpreter.mathExpression("2,5 × 4 ÷ 2") == "2.5 * 4 / 2")
        #expect(SpotlightInterpreter.evaluate("0 / 0") == nil)
        #expect(SpotlightInterpreter.evaluate("1 / 0") == nil)
        #expect(SpotlightInterpreter.evaluate("globalThis.process") == nil)
        #expect(SpotlightInterpreter.evaluate("Date.now()") == nil)
        #expect(SpotlightInterpreter.evaluate("2; 4") == nil)
        #expect(SpotlightInterpreter.evaluate("sqrt(-1)") == nil)
    }

    @Test func unitConversionsAndDefaults() throws {
        let cases: [(String, Double, Double)] = [
            ("10 km in miles", 10, 6.213711922373339),
            ("2,5 кг в граммы", 2.5, 2500),
            ("1500 g in kg", 1500, 1.5),
            ("2 секунды в миллисекунды", 2, 2000),
            ("2500 ms in s", 2500, 2.5),
            ("90 min in hours", 90, 1.5),
            ("2 days in hours", 2, 48),
            ("5 miles in km", 5, 8.04672),
            ("-40 c in f", -40, -40),
            ("1 bar in kpa", 1, 100),
            ("1 kwh in kj", 1, 3600),
            ("1 hp in kw", 1, 0.7457),
            ("2 с", 2, 2000),
            ("2500 мс", 2500, 2.5),
        ]
        for (input, amount, expected) in cases {
            let intent = SpotlightInterpreter.interpret(input, features: .init())
            guard case .unitConversion(let actualAmount, _, _, let value)? = intent else {
                Issue.record("Expected unit conversion for \(input), got \(String(describing: intent))")
                continue
            }
            #expect(abs(actualAmount - amount) < 1e-9)
            #expect(abs(value - expected) < 1e-6)
        }
        #expect(SpotlightInterpreter.interpret("1 kg in km", features: .init()) == nil)
        #expect(SpotlightInterpreter.interpret("1 second in kg", features: .init()) == nil)
    }

    @Test func calculationPipelineChainsPercentages() throws {
        let cases: [(String, Double)] = [
            ("460000 - 15% - 15000", 376_000),
            ("15% от 200 + 50", 80),
            ("15% of 200 + 50", 80),
            ("100 - 15% + 20", 105),
            ("+10% к 300 - 20", 310),
        ]
        for (input, expected) in cases {
            let output = try #require(pipelineOutput(input), "Expected pipeline output for \(input)")
            #expect(output.kind == .number, "Input: \(input)")
            #expect(abs(output.value - expected) < 0.000001, "Input: \(input)")
        }

        guard case .calculation(_, let value)? = SpotlightInterpreter.interpret("200 * 15%", features: .init()) else {
            Issue.record("Expected existing single percentage calculation")
            return
        }
        #expect(localizedNumber(value) == 30)
    }

    @Test func calculationPipelineChainsUnitsAndConversions() throws {
        let cases: [(String, Double, Dimension)] = [
            ("10 км + 500 м", 10.5, UnitLength.kilometers),
            ("500 м + 10 км", 10_500, UnitLength.meters),
            ("10 км + 500 м - 10%", 9.45, UnitLength.kilometers),
            ("(10 км + 500 м) / 2", 5.25, UnitLength.kilometers),
            ("10 км в мили + 1", 7.2137119224, UnitLength.miles),
            ("10 км + 500 м в см", 1_050_000, UnitLength.centimeters),
            ("2 кг в граммы - 250 г", 1_750, UnitMass.grams),
            ("2,5 кг + 500 г", 3, UnitMass.kilograms),
        ]
        for (input, expected, unit) in cases {
            let output = try #require(pipelineOutput(input), "Expected pipeline output for \(input)")
            #expect(output.kind == .unit(unit.symbol), "Input: \(input)")
            #expect(abs(output.value - expected) < 0.000001, "Input: \(input)")
        }

        let durationPlan = try #require(SpotlightCalculationPipeline.parse("90 min in hours * 2", targetCurrency: "RUB"))
        let duration = try #require(SpotlightCalculationPipeline.evaluate(durationPlan), "\(durationPlan.expression)")
        #expect(duration.kind == .unit(UnitDuration.hours.symbol))
        #expect(abs(duration.value - 3) < 0.000001)

        #expect(pipelineOutput("1 км + 1 кг") == nil)
        #expect(pipelineOutput("1 км * 2 м") == nil)
        #expect(pipelineOutput("10 км +") == nil)
        #expect(pipelineOutput("10 км + (500 м") == nil)

        var features = SpotlightInterpreter.Features()
        features.converters = false
        #expect(SpotlightInterpreter.interpret("10 км + 500 м", features: features) == nil)
    }

    @Test func currencyConversions() {
        guard case .conversion(let amount, let from, let to)? = SpotlightInterpreter.interpret("100usd in eur", features: .init()) else {
            Issue.record("Expected USD to EUR conversion")
            return
        }
        #expect(amount == 100)
        #expect(from == "USD")
        #expect(to == "EUR")

        var features = SpotlightInterpreter.Features()
        features.targetCurrency = "EUR"
        guard case .conversion(_, let fromSymbol, let toSymbol)? = SpotlightInterpreter.interpret("50 $", features: features) else {
            Issue.record("Expected USD to target currency conversion")
            return
        }
        #expect(fromSymbol == "USD")
        #expect(toSymbol == "EUR")

        guard case .conversion(let rubAmount, let rubFrom, let rubTo)? = SpotlightInterpreter.interpret("100 ₽ в usd", features: .init()) else {
            Issue.record("Expected rouble symbol conversion")
            return
        }
        #expect(rubAmount == 100)
        #expect(rubFrom == "RUB")
        #expect(rubTo == "USD")

        #expect(SpotlightInterpreter.interpret("100usd in usd", features: .init()) == nil)
        #expect(SpotlightInterpreter.interpret("100 ₽", features: .init()) == nil)
    }

    @Test func writtenAmountsAndCurrencyWords() {
        #expect(SpotlightInterpreter.numberWordsToDigits("триста долларов") == "300 долларов")
        #expect(SpotlightInterpreter.numberWordsToDigits("пятьсот тысяч рублей") == "500000 рублей")
        #expect(SpotlightInterpreter.numberWordsToDigits("two million three hundred thousand") == "2300000")
        #expect(SpotlightInterpreter.numberWordsToDigits("100 долларов") == "100 долларов")
        #expect(SpotlightInterpreter.numberWordsToDigits("dreihundertfünfundzwanzig euro") == "325 euro")
        #expect(SpotlightInterpreter.numberWordsToDigits("zweitausend euro") == "2000 euro")
        #expect(SpotlightInterpreter.numberWordsToDigits("quatre-vingt-dix euros") == "90 euros")
        #expect(SpotlightInterpreter.numberWordsToDigits("trente-trois euros") == "33 euros")
        #expect(SpotlightInterpreter.numberWordsToDigits("trecento euro") == "300 euro")
        #expect(SpotlightInterpreter.numberWordsToDigits("ventuno euro") == "21 euro")
        #expect(SpotlightInterpreter.numberWordsToDigits("venticinque euro") == "25 euro")
        #expect(SpotlightInterpreter.numberWordsToDigits("settantotto euro") == "78 euro")
        #expect(SpotlightInterpreter.numberWordsToDigits("ثلاثة وعشرون دولار") == "23 دولار")
        #expect(SpotlightInterpreter.numberWordsToDigits("أحد عشر دولار") == "11 دولار")
        #expect(SpotlightInterpreter.numberWordsToDigits("三百二十 юаней") == "320 юаней")
        #expect(SpotlightInterpreter.numberWordsToDigits("三百万 юаней") == "3000000 юаней")
        #expect(SpotlightInterpreter.numberWordsToDigits("百二十 юаней") == "120 юаней")
        let hugeAmount = SpotlightInterpreter.numberWordsToDigits("billion billion billion usd")
        #expect(!hugeAmount.hasPrefix("billion"))
        #expect(hugeAmount.hasSuffix(" usd"))

        for (word, code) in [
            ("дол", "USD"), ("долл", "USD"), ("доллары", "USD"), ("бакс", "USD"), ("баксов", "USD"),
            ("юан", "CNY"), ("yuan", "CNY"), ("иена", "JPY"), ("иены", "JPY"),
            ("йен", "JPY"), ("йенов", "JPY"), ("yens", "JPY"),
        ] {
            guard case .conversion(_, let from, _)? = SpotlightInterpreter.interpret("1 \(word)", features: .init()) else {
                Issue.record("Expected currency conversion for \(word)")
                continue
            }
            #expect(from == code)
        }

        guard case .conversion(let amount, let from, let to)? = SpotlightInterpreter.interpret("триста долларов", features: .init()) else {
            Issue.record("Expected written-amount conversion")
            return
        }
        #expect(amount == 300)
        #expect(from == "USD")
        #expect(to == "RUB")

        guard case .conversion(let symbolAmount, let symbolFrom, let symbolTo)? = SpotlightInterpreter.interpret("триста $", features: .init()) else {
            Issue.record("Expected symbol conversion with a written amount")
            return
        }
        #expect(symbolAmount == 300)
        #expect(symbolFrom == "USD")
        #expect(symbolTo == "RUB")

        guard case .conversion(let euroAmount, let euroFrom, let euroTo)? = SpotlightInterpreter.interpret("300 долларов в евро", features: .init()) else {
            Issue.record("Expected word currency conversion")
            return
        }
        #expect(euroAmount == 300)
        #expect(euroFrom == "USD")
        #expect(euroTo == "EUR")

        guard case .conversion(let germanAmount, let germanFrom, _)? = SpotlightInterpreter.interpret("dreihundert euro", features: .init()) else {
            Issue.record("Expected German word conversion")
            return
        }
        #expect(germanAmount == 300)
        #expect(germanFrom == "EUR")

        guard case .unitConversion(let kilometerAmount, _, _, _)? = SpotlightInterpreter.interpret("триста километров", features: .init()) else {
            Issue.record("Expected unit conversion with a written amount")
            return
        }
        #expect(kilometerAmount == 300)
    }

    @Test func timeDateAndTimerRequests() {
        #expect(SpotlightInterpreter.timeRequest("время в токио") == .worldClock(zone: "Asia/Tokyo"))
        #expect(SpotlightInterpreter.timeRequest("time in London") == .worldClock(zone: "Europe/London"))
        #expect(SpotlightInterpreter.timeRequest("москва") == .worldClock(zone: "Europe/Moscow"))
        #expect(SpotlightInterpreter.timeRequest("время в несуществующем городе") == nil)

        if case .dateAnswer(let answer)? = SpotlightInterpreter.interpret("через 90 дней", features: .init()) {
            #expect(!answer.isEmpty)
        } else {
            Issue.record("Expected date answer for days from now")
        }
        if case .dateAnswer(let answer)? = SpotlightInterpreter.interpret("сколько дней до нового года", features: .init()) {
            #expect(!answer.isEmpty)
        } else {
            Issue.record("Expected days until New Year")
        }
        if case .dateAnswer(let weekday)? = SpotlightInterpreter.interpret("какой день 1 сентября 2027", features: .init()) {
            #expect(!weekday.isEmpty)
        } else {
            Issue.record("Expected weekday answer")
        }
        #expect(SpotlightInterpreter.interpret("таймер 10 минут", features: .init()) == .timer(minutes: 10))
        #expect(SpotlightInterpreter.interpret("timer 5 min", features: .init()) == .timer(minutes: 5))
        #expect(SpotlightInterpreter.interpret("таймер 1 час", features: .init()) == .timer(minutes: 60))
    }

    @Test func filesWebsitesSettingsCopyAndSystemCommands() {
        #expect(SpotlightInterpreter.interpret("найти Отчёт", features: .init()) == nil)
        #expect(SpotlightInterpreter.interpret("find invoice", features: .init()) == nil)
        #expect(SpotlightInterpreter.interpret("открыть github.com", features: .init()) == .openWebsite("github.com"))
        #expect(SpotlightInterpreter.interpret("open example.com", features: .init()) == .openWebsite("example.com"))
        #expect(SpotlightInterpreter.interpret("открыть настройки wifi", features: .init()) == .openSystemSettings("x-apple.systempreferences:com.apple.wifi-settings-extension"))
        #expect(SpotlightInterpreter.interpret("settings bluetooth", features: .init()) == .openSystemSettings("x-apple.systempreferences:com.apple.BluetoothSettings"))
        #expect(SpotlightInterpreter.interpret("copy Hello World", features: .init()) == .copyText("Hello World"))
        #expect(SpotlightInterpreter.interpret("копировать Привет", features: .init()) == .copyText("Привет"))
        #expect(SpotlightInterpreter.interpret("volume 25", features: .init()) == .systemCommand("volume:25"))
        #expect(SpotlightInterpreter.interpret("volume 150", features: .init()) == nil)
        #expect(SpotlightInterpreter.interpret("volume up", features: .init()) == .systemCommand("volume:up"))
        #expect(SpotlightInterpreter.interpret("mute", features: .init()) == .systemCommand("mute"))
        #expect(SpotlightInterpreter.interpret("shutdown", features: .init()) == .systemCommand("shutdown"))
        #expect(SpotlightInterpreter.interpret("спящий режим", features: .init()) == .systemCommand("sleep"))
    }

    @Test func applicationQueriesAndAliases() {
        #expect(SpotlightInterpreter.applicationQuery("Safari") == "Safari")
        #expect(SpotlightInterpreter.applicationQuery("what is Safari") == nil)
        #expect(SpotlightInterpreter.applicationQuery("open Visual Studio Code") == "Visual Studio Code")
        #expect(SpotlightInterpreter.applicationQuery("открой Safari") == "Safari")
        #expect(SpotlightInterpreter.applicationQuery("a") == nil)
        #expect(SpotlightInterpreter.interpret("открой Safari", features: .init()) == .application("Safari"))
    }

    @Test func disabledFeaturesSuppressTheirIntents() {
        var features = SpotlightInterpreter.Features()
        features.calculator = false
        features.applications = false
        features.actions = false
        features.mail = false
        features.calendar = false
        features.converters = false
        features.time = false
        features.weather = false
        features.webSearch = false
        features.files = false
        #expect(SpotlightInterpreter.interpret("2+2", features: features) == nil)
        #expect(SpotlightInterpreter.interpret("copy hello", features: features) == nil)
        #expect(SpotlightInterpreter.interpret("1 kg in g", features: features) == nil)
        #expect(SpotlightInterpreter.interpret("время в токио", features: features) == nil)
        #expect(SpotlightInterpreter.interpret("погода в Москве", features: features) == nil)
        #expect(SpotlightInterpreter.interpret("Сколько сегодня писем в почте", features: features) == nil)
        #expect(SpotlightInterpreter.interpret("Сколько у Сталлоне детей", features: features) == nil)
        #expect(SpotlightInterpreter.interpret("найти отчёт", features: features) == nil)
        #expect(SpotlightInterpreter.interpret("сделай заметку: купить хлеб", features: features) == nil)
        #expect(SpotlightInterpreter.interpret("создай событие Встреча завтра в 10:00", features: features) == nil)
        #expect(SpotlightInterpreter.interpret("напомни купить хлеб", features: features) == nil)
    }
}

@Suite("Spotlight notes, events and reminders")
struct SpotlightNaturalParserTests {
    @Test func reminderTimesAndRelativeDates() {
        let now = fixedNow()
        let calendar = Calendar.current

        let timed = SpotlightInterpreter.parseReminder("напомни позвонить в 18:00", now: now)
        guard case .reminder(let title1, let due1)? = timed, let dueDate1 = due1 else {
            Issue.record("Expected timed reminder")
            return
        }
        #expect(title1 == "позвонить")
        #expect(components(dueDate1).hour == 18)
        #expect(components(dueDate1).day == 23)

        guard case .reminder(_, let due2)? = SpotlightInterpreter.parseReminder("напомни позвонить в 08:00", now: now), let dueDate2 = due2 else {
            Issue.record("Expected morning reminder")
            return
        }
        #expect(components(dueDate2).day == 24)
        #expect(components(dueDate2).hour == 8)

        guard case .reminder(let title3, let due3)? = SpotlightInterpreter.parseReminder("напомни купить хлеб", now: now) else {
            Issue.record("Expected undated reminder")
            return
        }
        #expect(title3 == "купить хлеб")
        #expect(due3 == nil)

        guard case .reminder(let title4, let due4)? = SpotlightInterpreter.parseReminder("напомни через 25 минут проверить духовку", now: now), let dueDate4 = due4 else {
            Issue.record("Expected relative reminder")
            return
        }
        #expect(title4 == "проверить духовку")
        #expect(abs(dueDate4.timeIntervalSince(now) - 25 * 60) < 1)

        guard case .reminder(let title5, let due5)? = SpotlightInterpreter.parseReminder("напомни завтра в 9:15 позвонить врачу", now: now), let dueDate5 = due5 else {
            Issue.record("Expected tomorrow reminder")
            return
        }
        let comps5 = components(dueDate5)
        #expect(title5 == "позвонить врачу")
        #expect(comps5.day == 24 && comps5.hour == 9 && comps5.minute == 15)

        guard case .reminder(let title6, let due6)? = SpotlightInterpreter.parseReminder("создай напоминание: забрать посылку 25.12.2026 в 14:00", now: now), let dueDate6 = due6 else {
            Issue.record("Expected explicit date reminder")
            return
        }
        #expect(title6 == "забрать посылку")
        #expect(components(dueDate6).day == 25 && components(dueDate6).hour == 14)

        guard case .reminder(let title7, let due7)? = SpotlightInterpreter.parseReminder("remind me to call Anna tomorrow at 6pm", now: now), let dueDate7 = due7 else {
            Issue.record("Expected English reminder")
            return
        }
        #expect(title7 == "call Anna")
        #expect(components(dueDate7).day == 24 && components(dueDate7).hour == 18)

        #expect(SpotlightInterpreter.parseReminder("напомни вчера позвонить", now: now) == nil)
        #expect(SpotlightInterpreter.parseReminder("создай напоминание", now: now) == nil)
        let expectedTomorrow = calendar.date(byAdding: .day, value: 1, to: Date())!
        guard case .reminder(_, let viaInterpret)? = SpotlightInterpreter.interpret("напомни проверить почту завтра в 11:00", features: .init()), let viaDate = viaInterpret else {
            Issue.record("Expected reminder via interpret")
            return
        }
        #expect(calendar.isDate(viaDate, inSameDayAs: expectedTomorrow) && components(viaDate).hour == 11)
    }

    @Test func noteTriggersSeparatorsAndWordOrder() {
        let expectations: [(String, String, String)] = [
            ("сделай заметку: купить молоко", "купить молоко", ""),
            ("создай новую заметку Список покупок: молоко, хлеб", "Список покупок", "молоко, хлеб"),
            ("сделай заметку\nИдеи на выходные\nПоход в горы\nи чай", "Идеи на выходные", "Поход в горы\nи чай"),
            ("новая заметка: Быстрая мысль", "Быстрая мысль", ""),
            ("заметка: Список | один, два", "Список", "один, два"),
            ("заметку создай: Перевернутая форма", "Перевернутая форма", ""),
            ("make a note: Shopping List: milk and eggs", "Shopping List", "milk and eggs"),
            ("create note Ideas — First body line", "Ideas", "First body line"),
            ("new note: Keep Case", "Keep Case", ""),
        ]
        for (input, expectedTitle, expectedText) in expectations {
            let intent = SpotlightInterpreter.interpret(input, features: .init())
            guard case .note(let title, let text)? = intent else {
                Issue.record("Expected note for \(input), got \(String(describing: intent))")
                continue
            }
            #expect(title == expectedTitle, "Input: \(input)")
            #expect(text == expectedText, "Input: \(input)")
        }

        #expect(SpotlightInterpreter.interpret("новая заметка", features: .init()) == nil)
        #expect(SpotlightInterpreter.parseNote("note") == nil)
        #expect(SpotlightInterpreter.parseNote("заметка") == nil)
        if case .note? = SpotlightInterpreter.parseNote("note") {
            Issue.record("Bare 'note' must not create a note")
        }
    }

    @Test func eventTriggersDurationsAndDefaults() throws {
        let now = fixedNow()
        let defaultEvent = try #require(SpotlightInterpreter.parseEvent("создай событие Планёрка завтра в 10:00", now: now))
        guard case .event(let title, let start, let end, let allDay) = defaultEvent else {
            Issue.record("Expected event")
            return
        }
        #expect(title == "Планёрка")
        #expect(components(start).day == 24 && components(start).hour == 10 && components(start).minute == 0)
        #expect(abs(end.timeIntervalSince(start) - 3600) < 0.5)
        #expect(!allDay)

        let range = try #require(SpotlightInterpreter.parseEvent("создай событие Обсуждение завтра с 14:00 до 15:30", now: now))
        guard case .event(_, let rangeStart, let rangeEnd, _)? = SpotlightInterpreter.parseEvent("создай событие Обсуждение завтра с 14:00 до 15:30", now: now) else {
            Issue.record("Expected range event")
            return
        }
        _ = range
        #expect(components(rangeStart).hour == 14)
        #expect(components(rangeEnd).hour == 15 && components(rangeEnd).minute == 30)

        let durationInputs = [("запланируй звонок с инвесторами завтра в 16:00 на 30 минут", "звонок с инвесторами", 16, 1800.0)]
        for (input, expectedTitle, expectedHour, expectedDuration) in durationInputs {
            guard case .event(let t, let s, let e, _)? = SpotlightInterpreter.parseEvent(input, now: now) else {
                Issue.record("Expected duration event for \(input)")
                continue
            }
            #expect(t == expectedTitle)
            #expect(components(s).hour == expectedHour)
            #expect(abs(e.timeIntervalSince(s) - expectedDuration) < 0.5)
        }

        let calendarPrefix = SpotlightInterpreter.parseEvent("добавь в календарь стоматолог завтра в 16:30", now: now)
        guard case .event(let t2, let s2, _, _)? = calendarPrefix else {
            Issue.record("Expected calendar prefix event")
            return
        }
        #expect(t2.contains("стоматолог"))
        #expect(components(s2).day == 24 && components(s2).hour == 16)

        guard case .event(let t3, let s3, _, _)? = SpotlightInterpreter.parseEvent("новая встреча: Синхронизация команды завтра в 9:00", now: now) else {
            Issue.record("Expected new meeting event")
            return
        }
        #expect(t3 == "Синхронизация команды")
        #expect(components(s3).hour == 9)

        guard case .event(let t4, let s4, let e4, _)? = SpotlightInterpreter.parseEvent("создай событие Разговор через 2 часа на 45 минут", now: now) else {
            Issue.record("Expected relative event")
            return
        }
        #expect(t4 == "Разговор")
        #expect(abs(s4.timeIntervalSince(now) - 7200) < 1)
        #expect(abs(e4.timeIntervalSince(s4) - 2700) < 0.5)

        guard case .event(let t5, let s5, let e5, _)? = SpotlightInterpreter.parseEvent("create event Standup tomorrow at 9am for 15 minutes", now: now) else {
            Issue.record("Expected English event")
            return
        }
        #expect(t5 == "Standup")
        #expect(components(s5).day == 24 && components(s5).hour == 9)
        #expect(abs(e5.timeIntervalSince(s5) - 900) < 0.5)

        guard case .event(_, let s6, _, _)? = SpotlightInterpreter.parseEvent("schedule dentist on 25.12.2026 at 6pm", now: now) else {
            Issue.record("Expected scheduled event")
            return
        }
        #expect(components(s6).day == 25 && components(s6).hour == 18)

        guard case .event(let t7, _, _, _)? = SpotlightInterpreter.parseEvent("событие создай: Перевернутый порядок завтра в 15:00", now: now) else {
            Issue.record("Expected reversed order event")
            return
        }
        #expect(t7 == "Перевернутый порядок")
    }

    @Test func calendarSelectionAndAdditionalReminderForms() throws {
        let now = fixedNow()
        let selected = try #require(SpotlightInterpreter.parseEvent(
            "создай событие Пик завтра в 15:00 в календарь Семейный", now: now
        ))
        guard case .calendarEvent(let title, _, _, _, let calendarName) = selected else {
            Issue.record("Expected a calendar-specific event")
            return
        }
        #expect(title == "Пик")
        #expect(calendarName == "Семейный")

        let english = SpotlightInterpreter.parseEvent("create event Dentist tomorrow at 9am on Work calendar", now: now)
        guard case .calendarEvent(_, _, _, _, let englishCalendar)? = english else {
            Issue.record("Expected English calendar selection")
            return
        }
        #expect(englishCalendar == "Work")

        for input in ["Добавь в напоминание \"Ядро\"", "добавь задачу Позвонить", "новая задача Проверить код"] {
            guard case .reminder(let title, _)? = SpotlightInterpreter.parseReminder(input, now: now) else {
                Issue.record("Expected reminder for \(input)")
                continue
            }
            #expect(!title.isEmpty)
            #expect(!title.hasPrefix("\""))
        }
    }

    @Test func eventAllDayAndMonthNames() throws {
        let now = fixedNow()
        guard case .event(let title, let start, let end, let isAllDay)? = SpotlightInterpreter.parseEvent("добавь событие: Юбилей 1 сентября 2027 весь день", now: now) else {
            Issue.record("Expected all-day event")
            return
        }
        #expect(title == "Юбилей")
        #expect(isAllDay)
        #expect(components(start).year == 2027 && components(start).month == 9 && components(start).day == 1)
        #expect(components(start).hour == 0)
        #expect(abs(end.timeIntervalSince(start) - 86_400) < 1)

        guard case .event(_, let start2, _, true)? = SpotlightInterpreter.parseEvent("create event Holiday tomorrow all day", now: now) else {
            Issue.record("Expected English all-day event")
            return
        }
        #expect(Calendar.current.startOfDay(for: start2) == start2)

        guard case .event(_, let s3, _, false)? = SpotlightInterpreter.parseEvent("создай событие Сбор 25 декабря в 08:30", now: now) else {
            Issue.record("Expected Russian month-name date")
            return
        }
        #expect(components(s3).year == 2026 && components(s3).month == 12 && components(s3).day == 25)
        #expect(components(s3).hour == 8 && components(s3).minute == 30)

        guard case .event(_, let s4, _, false)? = SpotlightInterpreter.parseEvent("create event Meet on December 26, 2026 at 11:00", now: now) else {
            Issue.record("Expected English month-name date")
            return
        }
        #expect(components(s4).month == 12 && components(s4).day == 26 && components(s4).hour == 11)
    }

    @Test func eventsNeverStartInThePast() {
        let now = fixedNow()
        #expect(SpotlightInterpreter.parseEvent("создай событие Тест вчера в 10:00", now: now) == nil)
        #expect(SpotlightInterpreter.parseEvent("создай событие Тест 01.01.2020 в 10:00", now: now) == nil)
        #expect(SpotlightInterpreter.parseEvent("создай событие Тест сегодня в 08:00", now: now) == nil)
        #expect(SpotlightInterpreter.parseEvent("создай событие Тест сегодня весь день", now: now) != nil)
        #expect(SpotlightInterpreter.parseEvent("создай событие Тест вчера весь день", now: now) == nil)

        guard case .event(_, let rolledStart, _, false)? = SpotlightInterpreter.parseEvent("создай событие Ранний в 06:00", now: now) else {
            Issue.record("Expected time-only event rolled to tomorrow")
            return
        }
        #expect(rolledStart > now)
        #expect(components(rolledStart).day == 24 && components(rolledStart).hour == 6)

        guard case .event(_, let defaultStart, let defaultEnd, false)? = SpotlightInterpreter.parseEvent("создай событие Без даты", now: now) else {
            Issue.record("Expected default-time event")
            return
        }
        #expect(defaultStart > now)
        #expect(abs(defaultEnd.timeIntervalSince(defaultStart) - 3600) < 0.5)

        if let intent = SpotlightInterpreter.parseEvent("создай событие Будущее через 20 минут", now: now),
            case .event(_, let start, let end, _) = intent {
            #expect(start > now)
            #expect(end > start)
        } else {
            Issue.record("Expected future relative event")
        }
    }

    @Test func multilingualCreationUsesSharedLanguageParser() {
        let cases: [(SpotlightCommandKind, String)] = [
            (.note, "erstelle Notiz Einkaufen"),
            (.event, "créer événement Dentiste demain"),
            (.reminder, "crea promemoria Latte domani"),
            (.note, "أنشئ ملاحظة شراء الخبز"),
            (.event, "作成 会議 明日 10:00"),
            (.reminder, "创建 提醒 明天 牛奶"),
        ]
        for (kind, input) in cases {
            #expect(SpotlightLanguageParser.remainder(for: kind, in: input) != nil, "Input: \(input)")
        }
        #expect(SpotlightInterpreter.parseNote("erstelle Notiz Einkaufen") != nil)
        #expect(SpotlightInterpreter.parseEvent("créer événement Dentiste demain", now: fixedNow()) != nil)
        #expect(SpotlightInterpreter.parseReminder("Erinnere mich morgen an Milch", now: fixedNow()) != nil)
    }

    @Test func shortNumericDatesWithoutYear() throws {
        let now = fixedNow()
        guard case .event(_, let start, _, false)? = SpotlightInterpreter.parseEvent("создай событие Фитнес 24.12 в 19:00", now: now) else {
            Issue.record("Expected short numeric date event")
            return
        }
        #expect(components(start).year == 2026 && components(start).month == 12 && components(start).day == 24)
        #expect(components(start).hour == 19 && components(start).minute == 0)
    }

    @Test func additionalReminderAndNotePhrases() {
        let now = fixedNow()
        for (input, expectedHourOffset) in [("напомни через час отдых", 1.0), ("напомни через полчаса встать", 0.5), ("напомни через 2 часа проверить код", 2.0)] {
            guard case .reminder(_, let due)? = SpotlightInterpreter.parseReminder(input, now: now), let date = due else {
                Issue.record("Expected relative reminder for \(input)")
                continue
            }
            #expect(abs(date.timeIntervalSince(now) - expectedHourOffset * 3600) < 1)
        }

        guard case .reminder(let t1, let d1)? = SpotlightInterpreter.parseReminder("напомни 24.12.2026 в 9:00 позвонить", now: now), let due1 = d1 else {
            Issue.record("Expected reminder with date and time")
            return
        }
        #expect(t1 == "позвонить")
        #expect(components(due1).day == 24 && components(due1).hour == 9)

        for input in ["добавь заметку: Быстрый текст", "сделай заметку Заголовок — Тело", "create a note New idea", "write a note: Deep work: Focus for an hour"] {
            guard case .note? = SpotlightInterpreter.interpret(input, features: .init()) else {
                Issue.record("Expected note via interpret for \(input)")
                continue
            }
        }

        guard case .event? = SpotlightInterpreter.interpret("запланируй демонстрацию завтра в 14:00", features: .init()) else {
            Issue.record("Expected event via interpret")
            return
        }
        guard case .reminder(_, let due)? = SpotlightInterpreter.interpret("напомни купить билеты", features: .init()) else {
            Issue.record("Expected reminder via interpret")
            return
        }
        #expect(due == nil)

        #expect(SpotlightInterpreter.parseNote("можешь сделать заметку Купить хлеб") != nil)
        #expect(SpotlightInterpreter.parseEvent("поставь встречу с Анной завтра в 10:00", now: now) != nil)
        #expect(SpotlightInterpreter.parseReminder("можешь напомнить мне позвонить Анне", now: now) != nil)
    }

    @Test func eventNightRolloverAndWeekdays() {
        let now = fixedNow()
        guard case .event(_, let start, let end, _)? = SpotlightInterpreter.parseEvent("создай событие Ночной показ завтра с 23:00 до 01:00", now: now) else {
            Issue.record("Expected overnight event")
            return
        }
        #expect(components(start).hour == 23)
        #expect(components(end).hour == 1)
        #expect(components(end).day == 25)

        guard case .event(_, let weekdayStart, _, false)? = SpotlightInterpreter.parseEvent("создай событие Йога в пятницу в 7:30", now: now) else {
            Issue.record("Expected weekday event")
            return
        }
        // 23 Dec 2026 is Wednesday; next Friday is 25 Dec.
        #expect(components(weekdayStart).day == 25 && components(weekdayStart).hour == 7)
        #expect(weekdayStart > now)
    }

    @Test func concurrentInterpretationIsSafe() async {
        await withTaskGroup(of: Int.self) { group in
            for index in 0..<120 {
                group.addTask {
                    let inputs = ["2+2*3", "создай событие Тест завтра в 10:00", "сделай заметку: Привет", "напомни через 5 минут Пить", "10 km in miles"]
                    let intent = SpotlightInterpreter.interpret(inputs[index % inputs.count], features: .init())
                    return intent == nil ? 0 : 1
                }
            }
            var successes = 0
            for await value in group { successes += value }
            #expect(successes == 120)
        }
    }
}

@Suite("Spotlight shell and command policy")
struct SpotlightShellAndPolicyTests {
    @Test func shellParserQuotesPipesAndEscapes() {
        let direct = SpotlightShellParser.parse(#"nslookup "ya.ru" 'other host'"#)
        #expect(direct?.tokens == ["nslookup", "ya.ru", "other host"])
        #expect(direct?.requiresShell == false)

        let pipeline = SpotlightShellParser.parse(#"printf 'a|b' | cat"#)
        #expect(pipeline?.tokens == ["printf", "a|b", "|", "cat"])
        #expect(pipeline?.requiresShell == true)

        #expect(SpotlightShellParser.parse("printenv '$HOME'")?.requiresShell == false)
        #expect(SpotlightShellParser.parse("printenv $HOME")?.requiresShell == true)
        #expect(SpotlightShellParser.parse("ls *.swift")?.requiresShell == true)
        #expect(SpotlightShellParser.parse("printf 'unfinished") == nil)
        #expect(SpotlightShellParser.parse("echo a\nb")?.requiresShell == true)
        #expect(SpotlightShellParser.isAssignment("FOO=bar"))
        #expect(SpotlightShellParser.isAssignment("_x=1"))
        #expect(!SpotlightShellParser.isAssignment("1FOO=bar"))
        #expect(!SpotlightShellParser.isAssignment("=bar"))
    }

    @Test func commandPolicyUsesArgumentsAndAliases() {
        #expect(SpotlightCommandPolicy.mode(name: "nslookup", arguments: ["ya.ru"], alias: nil) == .inline)
        #expect(SpotlightCommandPolicy.mode(name: "nslookup", arguments: [], alias: nil) == .terminal)
        #expect(SpotlightCommandPolicy.mode(name: "python3", arguments: ["script.py"], alias: nil) == .inline)
        #expect(SpotlightCommandPolicy.mode(name: "python3", arguments: [], alias: nil) == .terminal)
        #expect(SpotlightCommandPolicy.mode(name: "ssh", arguments: ["root@host"], alias: nil) == .terminal)
        #expect(SpotlightCommandPolicy.mode(name: "ollama", arguments: ["run"], alias: nil) == .terminal)
        #expect(SpotlightCommandPolicy.mode(name: "ollama", arguments: ["list"], alias: nil) == .inline)
        #expect(SpotlightCommandPolicy.mode(name: "ll", arguments: [], alias: "ls -l") == .inline)
        #expect(SpotlightCommandPolicy.mode(name: "unknown-cli", arguments: [], alias: nil) == .terminal)
    }

    @Test func outputSanitizerHandlesANSIOSCAndCarriageReturns() {
        var ansi = SpotlightOutputSanitizer()
        #expect(ansi.append("\u{1B}[31mred\u{1B}[0m") == "red")

        var progress = SpotlightOutputSanitizer()
        #expect(progress.append("10%\r") == "10%")
        #expect(progress.append("20%\rdone\n") == "done\n")

        var plain = SpotlightOutputSanitizer()
        #expect(plain.append("plain\ntext\n") == "plain\ntext\n")

        var splitEscape = SpotlightOutputSanitizer()
        #expect(splitEscape.append("\u{1B}[") == "")
        #expect(splitEscape.append("32mgreen") == "green")

        var osc = SpotlightOutputSanitizer()
        #expect(osc.append("\u{1B}]0;window title\u{7}visible\u{1B}]8;;https://example.com\u{7}link") == "visiblelink")

        var controls = SpotlightOutputSanitizer()
        #expect(controls.append("a\u{0}\u{7}\u{8}b\tc") == "ab\tc")
    }

    @Test @MainActor func commandIndexScansAndMatches() async throws {
        let index = SpotlightCommandIndex()
        index.refresh()
        for _ in 0..<100 {
            if !index.commands.isEmpty { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        #expect(!index.commands.isEmpty)
        #expect(!index.searchPath.isEmpty)
        #expect(index.commands.contains { $0.name == "ls" || $0.name == "sh" })

        let ls = index.match("ls -la /tmp")
        if let ls {
            #expect(ls.command.name == "ls")
            if !ls.requiresShell {
                #expect(ls.arguments == ["-la", "/tmp"])
            }
        }
        #expect(index.match("echo 'hello world'") != nil || index.match("ls -la") != nil)
        let ping = index.match("Ping -c 1 127.0.0.1")
        #expect(ping?.command.name == "ping")
        #expect(ping?.mode == .inline)
        #expect(index.match("definitely_missing_command_zzq42") == nil)
    }

    @Test @MainActor func applicationIndexScansAndMatches() async throws {
        let index = SpotlightApplicationIndex()
        index.refresh()
        for _ in 0..<50 {
            if !index.applications.isEmpty { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        let apps = index.applications
        #expect(!apps.isEmpty)
        let sample = try #require(apps.first)
        #expect(sample.id == sample.url.path)
        #expect(!sample.name.isEmpty)
        let match = index.match(sample.name)
        #expect(match != nil)
        #expect(index.match("") == nil)
    }

    @Test @MainActor func applicationNamesMatchRussianTransliteration() {
        let rekordbox = SpotlightApplication(
            url: URL(fileURLWithPath: "/Applications/rekordbox.app"), name: "rekordbox"
        )
        let index = SpotlightApplicationIndex(applications: [rekordbox])
        #expect(index.match("рекордбокс")?.application == rekordbox)
        #expect(index.match("рекорд")?.application == rekordbox)
    }
}

@Suite("Spotlight processes and JXA")
struct SpotlightProcessAndJXATests {
    @Test func processRunnerReturnsStdoutAndAcceptsStdin() async throws {
        let echo = try await SpotlightProcess.run(URL(fileURLWithPath: "/bin/echo"), ["hello world"])
        #expect(echo == "hello world")

        let input = Data("потоковый ввод\n".utf8)
        let cat = try await SpotlightProcess.run(URL(fileURLWithPath: "/bin/cat"), [], stdin: input)
        #expect(cat == "потоковый ввод")
    }

    @Test func processRunnerSeparatesStderrWhenRequested() async throws {
        let sh = URL(fileURLWithPath: "/bin/sh")

        let merged = try await SpotlightProcess.run(sh, ["-c", "echo out; echo err >&2"])
        #expect(merged.contains("out"))
        #expect(merged.contains("err"))

        let clean = try await SpotlightProcess.run(sh, ["-c", "echo out; echo err >&2"], mergeStderr: false)
        #expect(clean == "out")

        do {
            _ = try await SpotlightProcess.run(sh, ["-c", "echo out; echo err >&2; exit 3"], mergeStderr: false)
            Issue.record("Expected non-zero exit to throw")
        } catch SpotlightProcessError.nonZeroExit(let status, let output) {
            #expect(status == 3)
            #expect(output.contains("out"))
            #expect(output.contains("err"))
        }
    }

    @Test func processRunnerFinishesWhenCancelledImmediately() async {
        for _ in 0..<20 {
            let task = Task {
                try await SpotlightProcess.run(URL(fileURLWithPath: "/bin/sh"), ["-c", "sleep 2"])
            }
            task.cancel()
            _ = try? await task.value
        }
    }

    @Test func processRunnerThrowsOnNonZeroExitAndTimeout() async {
        do {
            _ = try await SpotlightProcess.run(URL(fileURLWithPath: "/bin/sh"), ["-c", "echo boom; exit 7"])
            Issue.record("Expected non-zero exit to throw")
        } catch SpotlightProcessError.nonZeroExit(let status, let output) {
            #expect(status == 7)
            #expect(output.contains("boom"))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        do {
            _ = try await SpotlightProcess.run(URL(fileURLWithPath: "/bin/sh"), ["-c", "sleep 10"], timeout: 0.4)
            Issue.record("Expected timeout to throw")
        } catch SpotlightProcessError.timedOut {
            // Expected.
        } catch {
            Issue.record("Expected timeout error, got \(error)")
        }
    }

    @Test func processRunnerSupportsWorkingDirectoryAndCancellation() async throws {
        let dir = URL(fileURLWithPath: "/usr", isDirectory: true)
        let pwd = try await SpotlightProcess.run(URL(fileURLWithPath: "/bin/pwd"), [], directory: dir)
        #expect(pwd == "/usr" || pwd == "/private/usr")

        let task = Task {
            try await SpotlightProcess.run(URL(fileURLWithPath: "/bin/sh"), ["-c", "sleep 20"])
        }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        do {
            _ = try await task.value
        } catch {
            // Cancelled or terminated child is acceptable.
        }
    }

    @Test func jxaRunEvaluatesAndEscapes() async throws {
        let literal = SpotlightJXA.literal("He said \"hi\"\npath \\ test")
        let data = try #require(literal.data(using: .utf8))
        let decoded = try JSONDecoder().decode(String.self, from: data)
        #expect(decoded == "He said \"hi\"\npath \\ test")

        let sum = try await SpotlightJXA.run(prelude: "function twice(x) { return x * 2; }", "return twice(21);")
        #expect(sum == "42")

        let error = try await SpotlightJXA.run("throw new Error('kaboom');")
        #expect(error.hasPrefix("ERROR:"))
        #expect(error.contains("kaboom"))
    }

    @Test func terminalLaunchRunsCommandBeforeActivation() {
        let command = "printf 'Terminal test'\nexit"
        let script = SpotlightTerminalLauncher.script(command)
        #expect(script.contains("if (terminal.running() && terminal.windows.length > 0)"))
        #expect(script.contains("terminal.doScript(\(SpotlightJXA.literal(command)), {nextTo: terminal.windows[0]});"))
        #expect(script.contains("terminal.doScript(\(SpotlightJXA.literal(command)));"))
        let commandIndex = script.range(of: "terminal.doScript")?.lowerBound
        let activationIndex = script.range(of: "terminal.activate()")?.lowerBound
        #expect(commandIndex != nil && activationIndex != nil && commandIndex! < activationIndex!)
    }

    @Test func jxaFailureReturnsLocalizedStringsWithoutPrivacyService() {
        let automation = SpotlightJXA.failure("ERROR:-1743:Not authorized to send Apple events", app: "Notes")
        #expect(automation.contains("Notes"))
        #expect(!automation.contains("-1743"))
        #expect(!automation.hasPrefix("error:"))

        let generic = SpotlightJXA.failure("ERROR:123:Something went wrong", app: "Calendar")
        #expect(generic.contains("Calendar"))
        #expect(generic.contains("Something went wrong"))
        #expect(!generic.contains("ERROR:"))

        #expect(!(SpotlightTerminalError.automation.errorDescription ?? "").isEmpty)
        #expect(SpotlightTerminalError.failed("detail").errorDescription?.contains("detail") == true)
        #expect(!(SpotlightProcessError.timedOut("").errorDescription ?? "").isEmpty)
    }

    @Test func commandProcessStreamsOutput() async throws {
        let state = Mutex((output: "", status: Int32?.none))
        let process = SpotlightCommandProcess(
            binary: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "printf 'reply\\n'"],
            environment: ProcessInfo.processInfo.environment,
            directory: FileManager.default.temporaryDirectory
        )
        defer { process.terminate() }
        try process.start(
            onOutput: { chunk in state.withLock { $0.output += chunk } },
            onFinish: { code in state.withLock { $0.status = code } }
        )
        for _ in 0..<50 {
            if state.withLock({ $0.status }) != nil { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        #expect(state.withLock({ $0.status }) == 0)
        #expect(state.withLock({ $0.output }) == "reply\n")

        var run = SpotlightCommandRun(id: UUID(), command: "ls")
        #expect(run.isRunning)
        run.status = .finished(0)
        #expect(!run.isRunning)
    }
}

@Suite("Spotlight currency rates XML")
struct SpotlightRatesTests {
    private func sampleXML() -> Data {
        let xml = """
            <?xml version="1.0" encoding="windows-1251"?>
            <ValCurs Date="23.12.2026" name="Foreign Currency Market">
                <Valute ID="R01235">
                    <NumCode>840</NumCode>
                    <CharCode>USD</CharCode>
                    <Nominal>1</Nominal>
                    <Name>Доллар США</Name>
                    <Value>90,1234</Value>
                </Valute>
                <Valute ID="R01239">
                    <NumCode>978</NumCode>
                    <CharCode>EUR</CharCode>
                    <Nominal>1</Nominal>
                    <Name>Евро</Name>
                    <Value>98,5000</Value>
                </Valute>
                <Valute ID="R01375">
                    <NumCode>156</NumCode>
                    <CharCode>CNY</CharCode>
                    <Nominal>10</Nominal>
                    <Name>Юань</Name>
                    <Value>120,50</Value>
                </Valute>
                <Valute ID="BAD">
                    <CharCode>ZZZ</CharCode>
                    <Nominal>0</Nominal>
                    <Value>10</Value>
                </Valute>
            </ValCurs>
            """
        return xml.data(using: .windowsCP1251) ?? Data(xml.utf8)
    }

    @Test func parsesCentralBankWindows1251XML() throws {
        let table = try #require(SpotlightRates.parse(data: sampleXML()))
        #expect(table.date == "23.12.2026")
        #expect(table.rates.count == 4)
        #expect(abs((table.rates["RUB"] ?? 0) - 1.0) < 1e-12)
        #expect(abs((table.rates["USD"] ?? 0) - 90.1234) < 1e-9)
        #expect(abs((table.rates["EUR"] ?? 0) - 98.5) < 1e-9)
        #expect(abs((table.rates["CNY"] ?? 0) - 12.05) < 1e-9)
        #expect(table.rates["ZZZ"] == nil)
    }

    @Test func rejectsInvalidOrEmptyTables() {
        #expect(SpotlightRates.parse(data: Data("garbage".utf8)) == nil)
        #expect(SpotlightRates.parse(data: Data("<?xml version=\"1.0\"?><ValCurs Date=\"01.01.2026\"></ValCurs>".utf8)) == nil)
    }

    @Test func computesCrossCurrencyValuesFromParsedRates() throws {
        let table = try #require(SpotlightRates.parse(data: sampleXML()))
        let usd = try #require(table.rates["USD"])
        let eur = try #require(table.rates["EUR"])
        let eurValueOf100USD = 100.0 * usd / eur
        #expect(abs(eurValueOf100USD - 91.49583655) < 0.0001)
        #expect(SpotlightRates.bankDate(fixedNow()) == "23/12/2026")
    }

    @Test func calculationPipelineUsesOneRatesTable() throws {
        let table = try #require(SpotlightRates.parse(data: sampleXML()))
        let usd = try #require(table.rates["USD"])
        let eur = try #require(table.rates["EUR"])

        let subtraction = try #require(pipelineOutput("500$ - 15000 рублей", rates: table))
        #expect(subtraction.kind == .currency("RUB"))
        #expect(abs(subtraction.value - (500 * usd - 15_000)) < 0.000001)
        #expect(subtraction.rateDate == "23.12.2026")

        let explicit = try #require(pipelineOutput("100usd in eur + 10", rates: table))
        #expect(explicit.kind == .currency("EUR"))
        #expect(abs(explicit.value - (100 * usd / eur + 10)) < 0.000001)

        let product = try #require(pipelineOutput("(100$ + 20€) * 2", rates: table))
        #expect(product.kind == .currency("RUB"))
        #expect(abs(product.value - ((100 * usd + 20 * eur) * 2)) < 0.000001)

        let percent = try #require(pipelineOutput("100$ - 15%", rates: table))
        #expect(percent.kind == .currency("RUB"))
        #expect(abs(percent.value - (85 * usd)) < 0.000001)

        let trailingTarget = try #require(pipelineOutput("100$ + 20€ в usd", rates: table))
        #expect(trailingTarget.kind == .currency("USD"))
        #expect(abs(trailingTarget.value - (100 + 20 * eur / usd)) < 0.000001)

        let scalarBeforeTarget = try #require(pipelineOutput("100$ + 10 in eur", rates: table))
        #expect(scalarBeforeTarget.kind == .currency("EUR"))
        #expect(abs(scalarBeforeTarget.value - (110 * usd / eur)) < 0.000001)

        let written = try #require(pipelineOutput("триста долларов + 15000 рублей", rates: table))
        #expect(written.kind == .currency("RUB"))
        #expect(abs(written.value - (300 * usd + 15_000)) < 0.000001)

        #expect(pipelineOutput("1 км + 1$", rates: table) == nil)
    }
}
