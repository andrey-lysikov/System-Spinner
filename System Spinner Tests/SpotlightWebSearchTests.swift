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
        guard case .mailSearch(let mailQuery, let mailDate, let countMail, let mailLimit)? = SpotlightInterpreter.personalQueryRequest(
            "Сколько сегодня писем в почте", now: now
        ) else {
            Issue.record("Expected a mail count")
            return
        }
        #expect(mailQuery.isEmpty)
        #expect(mailDate.map { Calendar.current.isDateInToday($0) } == true)
        #expect(countMail)
        #expect(mailLimit == nil)

        guard case .calendarSearch(let calendarQuery, let calendarDate, let countEvents)? = SpotlightInterpreter.personalQueryRequest(
            "Какие встречи завтра", now: now
        ) else {
            Issue.record("Expected a calendar search")
            return
        }
        #expect(calendarQuery.isEmpty)
        #expect(calendarDate != nil)
        #expect(!countEvents)

        guard case .calendarSearch(let person, _, _)? = SpotlightInterpreter.personalQueryRequest(
            "Когда встреча с Марией", now: now
        ) else {
            Issue.record("Expected a calendar search by person")
            return
        }
        #expect(person == "Марией")
    }

    @Test("Recent mail queries extract the sender and the result limit")
    func recentMailQueries() {
        for input in ["Найди последние 10 писем от Ярослава", "10 последних писем от Ярослава"] {
            guard case .mailSearch(let query, let date, let countOnly, let limit)? =
                SpotlightInterpreter.personalQueryRequest(input)
            else {
                Issue.record("Expected recent mail search for \(input)")
                continue
            }
            #expect(query == "Ярослава")
            #expect(date == nil)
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
            guard case .mailSearch(_, _, let countOnly, let limit)? =
                SpotlightInterpreter.personalQueryRequest(input)
            else {
                Issue.record("Expected recent mail search for \(input)")
                continue
            }
            #expect(!countOnly, "Input: \(input)")
            #expect(limit == 10, "Input: \(input)")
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
