//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import System_Spinner

@Suite("Spotlight Google search")
struct SpotlightWebSearchTests {
    @Test("Natural questions become web searches")
    func questionRecognition() {
        let query = "Сколько у Сталлоне детей"
        #expect(SpotlightInterpreter.webSearchRequest(query) == .webSearch(query))
        #expect(SpotlightInterpreter.webSearchRequest("How many children does Stallone have?") != nil)
        #expect(SpotlightInterpreter.webSearchRequest("пять баксов") == nil)
        #expect(SpotlightInterpreter.webSearchRequest("погода") == nil)

        let now = Date()
        guard case .mailSearch(let mailQuery, let mailDate, let mailEndDate, let countMail, let mailLimit)? = SpotlightInterpreter.personalQueryRequest(
            "Сколько сегодня писем в почте", now: now
        ) else {
            Issue.record("Expected a mail count")
            return
        }
        #expect(mailQuery.isEmpty)
        #expect(mailDate.map { Calendar.current.isDateInToday($0) } == true)
        #expect(mailEndDate == nil)
        #expect(countMail)
        #expect(mailLimit == nil)

        guard case .calendarSearch(let calendarQuery, let calendarDate, _, let countEvents)? = SpotlightInterpreter.personalQueryRequest(
            "Какие встречи завтра", now: now
        ) else {
            Issue.record("Expected a calendar search")
            return
        }
        #expect(calendarQuery.isEmpty)
        #expect(calendarDate != nil)
        #expect(!countEvents)

        guard case .calendarSearch(let person, _, _, _)? = SpotlightInterpreter.personalQueryRequest(
            "Когда встреча с Марией", now: now
        ) else {
            Issue.record("Expected a calendar search by person")
            return
        }
        #expect(person == "Марией")
    }

    @Test("Generic find prefixes do not steal non-file searches")
    func filePrefixPriority() {
        #expect(SpotlightInterpreter.fileRequest("find Alice") == nil)
        #expect(SpotlightInterpreter.fileRequest("find files about quarterly report") == .fileSearch("quarterly report"))
    }

    @Test("Calendar participant phrases and synonyms preserve the person query")
    func calendarParticipantPhrases() {
        let cases = [
            ("Встреча от ярослава", "ярослава"),
            ("Созвон с Анной", "Анной"),
            ("Meeting with Alice", "Alice"),
            ("Appointment with Alice", "Alice"),
            ("Termin mit Alice", "Alice"),
            ("Rendez-vous avec Alice", "Alice"),
        ]
        for (input, expected) in cases {
            guard case .calendarSearch(let query, _, _, _)? = SpotlightInterpreter.personalQueryRequest(input) else {
                Issue.record("Expected calendar search for \(input)")
                continue
            }
            #expect(query == expected, "Input: \(input)")
        }
    }

    @Test("Recent mail queries extract the sender and the result limit")
    func recentMailQueries() {
        for input in ["Найди последние 10 писем от Ярослава", "10 последних писем от Ярослава"] {
            guard case .mailSearch(let query, let date, let endDate, let countOnly, let limit)? =
                SpotlightInterpreter.personalQueryRequest(input)
            else {
                Issue.record("Expected recent mail search for \(input)")
                continue
            }
            #expect(query == "Ярослава")
            #expect(date == nil)
            #expect(endDate == nil)
            #expect(!countOnly)
            #expect(limit == 10)
        }

        let multilingual = [
            "Show last 10 emails from Alice",
            "Zeige die letzten 10 Mails von Alice",
            "Montre les 10 dernières lettres d'Alice",
            "Mostra le ultime 10 email da Alice",
            "أظهر آخر 10 رسائل من ياروسلاف",
            "最新の10件のメールを表示",
            "显示最后10封邮件",
        ]
        for input in multilingual {
            guard case .mailSearch(_, _, _, let countOnly, let limit)? =
                SpotlightInterpreter.personalQueryRequest(input)
            else {
                Issue.record("Expected recent mail search for \(input)")
                continue
            }
            #expect(!countOnly, "Input: \(input)")
            #expect(limit == 10, "Input: \(input)")
        }
    }

    @Test("Recent mail phrases without numbers default to one or five results")
    func recentMailDefaults() {
        let cases = [
            ("Последнее письмо Козловой", "Козловой", 1),
            ("Недавние письма от Козловой", "Козловой", 5),
            ("Последние письма", "", 5),
        ]
        for (input, expectedQuery, expectedLimit) in cases {
            guard case .mailSearch(let query, let date, let endDate, let countOnly, let limit)? =
                SpotlightInterpreter.personalQueryRequest(input)
            else {
                Issue.record("Expected recent mail search for \(input)")
                continue
            }
            #expect(query == expectedQuery, "Input: \(input)")
            #expect(date == nil && endDate == nil, "Input: \(input)")
            #expect(!countOnly, "Input: \(input)")
            #expect(limit == expectedLimit, "Input: \(input)")
        }
    }

    @Test("Yesterday mail phrases work across app languages")
    func yesterdayMailQueries() throws {
        let now = Date()
        let yesterday = try #require(Calendar.current.date(byAdding: .day, value: -1, to: now))
        let inputs = [
            "Письма за вчера", "Emails yesterday", "Mails gestern", "Courriels hier",
            "Email ieri", "رسائل أمس", "昨日のメール", "昨天的邮件",
        ]
        for input in inputs {
            guard case .mailSearch(_, let date, let endDate, _, _)? =
                SpotlightInterpreter.personalQueryRequest(input, now: now)
            else {
                Issue.record("Expected yesterday mail search for \(input)")
                continue
            }
            #expect(date.map { Calendar.current.isDate($0, inSameDayAs: yesterday) } == true, "Input: \(input)")
            #expect(endDate == nil, "Input: \(input)")
        }
    }

    @Test("Current previous and rolling week mail queries produce date ranges")
    func weekMailQueries() throws {
        let now = Date()
        let calendar = Calendar.current
        let currentStart = try #require(calendar.dateInterval(of: .weekOfYear, for: now)?.start)

        guard case .mailSearch(let query, let date, let endDate, _, _)? =
            SpotlightInterpreter.personalQueryRequest("Письма от Козловой на этой неделе", now: now)
        else {
            Issue.record("Expected current week mail search")
            return
        }
        #expect(query == "Козловой")
        #expect(date == currentStart)
        #expect(endDate == now)

        guard case .mailSearch(_, let previousDate, let previousEnd, _, _)? =
            SpotlightInterpreter.personalQueryRequest("Письма на прошлой неделе", now: now)
        else {
            Issue.record("Expected previous week mail search")
            return
        }
        #expect(previousDate == calendar.date(byAdding: .weekOfYear, value: -1, to: currentStart))
        #expect(previousEnd == calendar.date(byAdding: .day, value: -1, to: currentStart))

        guard case .mailSearch(_, let rollingDate, let rollingEnd, _, _)? =
            SpotlightInterpreter.personalQueryRequest("Письма за последние 7 дней", now: now)
        else {
            Issue.record("Expected rolling week mail search")
            return
        }
        #expect(rollingDate == calendar.date(byAdding: .day, value: -6, to: now))
        #expect(rollingEnd == now)
    }

    @Test("Calendar week searches retain the shared date range")
    func calendarWeekRange() {
        let now = Date()
        guard case .calendarSearch(_, let date, let endDate, _)? = SpotlightInterpreter.personalQueryRequest(
            "Встречи на этой неделе", now: now
        ) else {
            Issue.record("Expected calendar week range")
            return
        }
        #expect(date == Calendar.current.dateInterval(of: .weekOfYear, for: now)?.start)
        #expect(endDate == now)
    }

    @Test("Personal queries work locally")
    func personalQueriesWorkLocally() {
        let features = SpotlightInterpreter.Features()
        guard case .mailSearch? = SpotlightInterpreter.interpret("Сколько сегодня писем в почте", features: features) else {
            Issue.record("Expected local mail search")
            return
        }
        let multilingual = [
            "Wie viele Mails heute",
            "Combien de courriels aujourd'hui",
            "Quanti messaggi oggi",
            "كم رسالة اليوم",
            "今日のメールは何件ですか",
            "今天多少邮件",
        ]
        for query in multilingual {
            let intent = SpotlightInterpreter.personalQueryRequest(query)
            guard case .mailSearch(_, let date, _, let countOnly, _)? = intent else {
                Issue.record("Expected mail search for \(query), got \(String(describing: intent))")
                continue
            }
            #expect(countOnly, "Input: \(query)")
            #expect(date.map { Calendar.current.isDateInToday($0) } == true, "Input: \(query)")
        }
    }

    @Test("Google redirect links and HTML entities are decoded")
    func parsesGoogleResults() throws {
        let html = """
            <a class="result" href="/url?q=https%3A%2F%2Fexample.com%2Fchildren&amp;sa=U">
              <span><h3>Sylvester Stallone &amp; family &#8212; children</h3></span>
            </a>
            <a href="/url?q=https%3A%2F%2Fexample.com%2Fchildren&amp;sa=U"><h3>Duplicate</h3></a>
            <a href="/url?q=javascript%3Aalert(1)"><h3>Unsafe</h3></a>
            """
        let results = try SpotlightWebSearchService.parse(html: html, limit: 8)
        #expect(results.count == 1)
        #expect(results[0].kind == .web)
        #expect(results[0].title == "Sylvester Stallone & family — children")
        #expect(results[0].url?.absoluteString == "https://example.com/children")
        #expect(results[0].actionURL == results[0].url)
        #expect(try SpotlightWebSearchService.parse(html: html, limit: 0).isEmpty)
    }

    @Test("An empty Google answer retains a direct browser action")
    func fallbackOpensGoogle() throws {
        let result = SpotlightWebSearchService.fallbackResult(query: "Сколько у Сталлоне детей")
        #expect(result.subtitle == "Google")
        #expect(result.kind == .web)
        let components = try #require(URLComponents(url: result.actionURL!, resolvingAgainstBaseURL: false))
        #expect(components.queryItems?.first(where: { $0.name == "q" })?.value == "Сколько у Сталлоне детей")
    }
}
