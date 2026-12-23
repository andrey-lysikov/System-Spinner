//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation

enum SpotlightWebSearchError: LocalizedError {
    case network
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .network: localizedString("Check the connection and try again.")
        case .invalidResponse: localizedString("The search service returned an invalid response.")
        }
    }
}

@MainActor
final class SpotlightWebSearchService {
    static let shared = SpotlightWebSearchService()

    private init() {}

    func search(query: String, limit: Int = 8) async throws -> [SpotlightResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }
        var request = URLRequest(url: Self.googleURL(query: trimmed, limit: limit), timeoutInterval: 15)
        request.setValue("Lynx/2.9.0 libwww-FM/2.14 SSL-MM/1.4.1", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw SpotlightWebSearchError.invalidResponse
            }
            let results = try Self.parse(html: String(decoding: data, as: UTF8.self), limit: limit)
            return results.isEmpty ? [Self.fallbackResult(query: trimmed, limit: limit)] : results
        } catch let error as SpotlightWebSearchError {
            throw error
        } catch let error as CancellationError {
            throw error
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw SpotlightWebSearchError.network
        }
    }

    nonisolated static func googleURL(query: String, limit: Int = 8) -> URL {
        var components = URLComponents(string: "https://www.google.com/search")!
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "gbv", value: "1"),
            URLQueryItem(name: "num", value: String(limit)),
            URLQueryItem(name: "hl", value: Locale.current.language.languageCode?.identifier ?? "en"),
        ]
        return components.url!
    }

    nonisolated static func parse(html: String, limit: Int) throws -> [SpotlightResult] {
        guard limit > 0 else { return [] }
        let regex = try NSRegularExpression(
            pattern: #"(?s)<a\b(?=[^>]*\bhref=["'](/url\?[^"']+)["'])[^>]*>.*?<h3\b[^>]*>(.*?)</h3>.*?</a>"#
        )
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        var results: [SpotlightResult] = []
        var seen = Set<String>()
        for match in regex.matches(in: html, range: range) {
            guard let hrefRange = Range(match.range(at: 1), in: html),
                let titleRange = Range(match.range(at: 2), in: html),
                let url = decodeGoogleURL(String(html[hrefRange]))
            else { continue }
            let title = decodeText(String(html[titleRange]))
            guard !title.isEmpty, seen.insert(url.absoluteString).inserted else { continue }
            results.append(SpotlightResult(
                id: url.absoluteString,
                kind: .web,
                title: SpotlightFormatting.clipped(title, to: 240),
                subtitle: url.host ?? url.absoluteString,
                detail: "",
                url: url,
                actionURL: url
            ))
            if results.count == limit { break }
        }
        return results
    }

    nonisolated static func fallbackResult(query: String, limit: Int = 8) -> SpotlightResult {
        let url = googleURL(query: query, limit: limit)
        return SpotlightResult(
            id: url.absoluteString,
            kind: .web,
            title: query,
            subtitle: "Google",
            detail: localizedString("Search the web"),
            url: url,
            actionURL: url
        )
    }

    nonisolated private static func decodeGoogleURL(_ raw: String) -> URL? {
        let decoded = decodeText(raw)
        guard let components = URLComponents(string: decoded),
            let target = components.queryItems?.first(where: { $0.name == "q" || $0.name == "url" })?.value,
            let url = URL(string: target), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme)
        else { return nil }
        return url
    }

    nonisolated private static func decodeText(_ raw: String) -> String {
        let stripped = raw.replacingOccurrences(of: #"(?s)<[^>]+>"#, with: " ", options: .regularExpression)
        var value = stripped
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
        if let regex = try? NSRegularExpression(pattern: #"&#(?:x([0-9A-Fa-f]+)|([0-9]+));"#) {
            let matches = regex.matches(in: value, range: NSRange(value.startIndex..<value.endIndex, in: value))
            for match in matches.reversed() {
                guard let range = Range(match.range, in: value) else { continue }
                let scalarValue: Int?
                if let hex = Range(match.range(at: 1), in: value) {
                    scalarValue = Int(value[hex], radix: 16)
                } else if let decimal = Range(match.range(at: 2), in: value) {
                    scalarValue = Int(value[decimal])
                } else {
                    scalarValue = nil
                }
                if let scalarValue, let scalar = Unicode.Scalar(scalarValue) {
                    value.replaceSubrange(range, with: String(Character(scalar)))
                }
            }
        }
        return SpotlightFormatting.collapseWhitespace(value).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
