//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation

actor SpotlightRates {
    struct Conversion: Equatable, Sendable {
        let value: Double
        let date: String
    }

    struct Table: Equatable, Sendable {
        let date: String
        let rates: [String: Double]
    }

    static let shared = SpotlightRates()
    static let ratesURL = URL(string: "https://www.cbr.ru/scripts/XML_daily.asp")!

    private var table: Table?
    private var loadedAt: Date?
    private var request: Task<Table?, Never>?

    func convert(amount: Double, from: String, to: String) async -> Conversion? {
        guard let table = await ratesTable() else { return nil }
        return Self.convert(amount: amount, from: from, to: to, table: table)
    }

    nonisolated static func convert(amount: Double, from: String, to: String, table: Table) -> Conversion? {
        guard amount.isFinite else { return nil }
        let fromCode = from.uppercased()
        let toCode = to.uppercased()
        guard let fromRate = table.rates[fromCode], fromRate > 0,
            let toRate = table.rates[toCode], toRate > 0
        else { return nil }
        let result = amount * fromRate / toRate
        guard result.isFinite else { return nil }
        return Conversion(value: result, date: table.date)
    }

    func ratesTable() async -> Table? {
        if let table, let loadedAt, Date().timeIntervalSince(loadedAt) < 3600 { return table }
        if let request {
            if let fresh = await request.value {
                table = fresh
                loadedAt = .now
            }
            return table
        }
        let task = Task<Table?, Never> {
            var components = URLComponents(url: Self.ratesURL, resolvingAgainstBaseURL: false)
            components?.queryItems = [URLQueryItem(name: "date_req", value: Self.bankDate(.now))]
            guard let url = components?.url else { return nil }
            var request = URLRequest(url: url, timeoutInterval: 15)
            request.setValue("System Spinner", forHTTPHeaderField: "User-Agent")
            request.setValue("application/xml, text/xml;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                let http = response as? HTTPURLResponse, http.statusCode == 200
            else { return nil }
            return Self.parse(data: data)
        }
        request = task
        if let fresh = await task.value {
            table = fresh
            loadedAt = .now
        }
        request = nil
        return table
    }

    nonisolated static func bankDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd/MM/yyyy"
        return formatter.string(from: date)
    }

    nonisolated static func parse(data: Data) -> Table? {
        let delegate = SpotlightCBRParserDelegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), let date = delegate.date else { return nil }
        let table = Table(date: date, rates: delegate.rates)
        return delegate.rates.count > 1 ? table : nil
    }
}

private final class SpotlightCBRParserDelegate: NSObject, XMLParserDelegate {
    private(set) var date: String?
    private(set) var rates: [String: Double] = ["RUB": 1.0]

    private var currentCharCode: String?
    private var currentNominal: Double?
    private var currentValue: Double?
    private var elementText = ""

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
        qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]
    ) {
        switch elementName {
        case "ValCurs":
            if let rawDate = attributeDict["Date"], !rawDate.isEmpty { date = rawDate }
        case "Valute":
            currentCharCode = nil
            currentNominal = nil
            currentValue = nil
        default:
            elementText = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        elementText += string
    }

    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let text = elementText.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "CharCode":
            if text.count == 3 { currentCharCode = text.uppercased() }
        case "Nominal":
            currentNominal = Double(text.replacingOccurrences(of: ",", with: "."))
        case "Value":
            currentValue = Double(text.replacingOccurrences(of: ",", with: "."))
        case "Valute":
            if let code = currentCharCode, let nominal = currentNominal, nominal > 0,
                let value = currentValue, value > 0 {
                rates[code] = value / nominal
            }
        default:
            break
        }
        elementText = ""
    }
}
