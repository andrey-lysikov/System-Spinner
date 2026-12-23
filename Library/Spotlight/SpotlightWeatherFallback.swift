//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation

extension SpotlightWeatherService {
    nonisolated static let projectEolParameters = [
        "surface.air_temperature_2m", "surface.cloud_area_fraction", "surface.precipitation_flux",
    ]

    nonisolated static func projectEolRequest(tool: String, arguments: [String: Any]) throws -> URLRequest {
        let body: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": ["name": tool, "arguments": arguments],
        ]
        var request = URLRequest(
            url: URL(string: "https://weatherapi.projecteol.ru/mcp/")!, timeoutInterval: 15
        )
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("System Spinner", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    static func projectEolGeocode(_ place: String) async throws -> SpotlightWeatherPlace {
        let request = try projectEolRequest(tool: "search_locations", arguments: ["query": place, "limit": 1])
        let data = try await data(for: request)
        return try parseProjectEolPlace(data: data, requestedPlace: place)
    }

    nonisolated static func parseProjectEolPlace(data: Data, requestedPlace: String) throws -> SpotlightWeatherPlace {
        let content = try projectEolContent(data)
        guard let result = content.results?.first else { throw SpotlightWeatherError.placeNotFound(requestedPlace) }
        let country = result.country.map { Locale.current.localizedString(forRegionCode: $0) ?? $0 }
        let name = [result.name, country].compactMap { $0 }.joined(separator: ", ")
        return SpotlightWeatherPlace(
            name: name,
            coordinate: SkyLocation.Coordinate(latitude: result.latitude, longitude: result.longitude),
            timeZone: result.timezone
        )
    }

    static func projectEolForecast(place: SpotlightWeatherPlace, date: Date) async throws -> SpotlightWeatherForecast {
        let days = Calendar.current.dateComponents(
            [.day], from: Calendar.current.startOfDay(for: .now), to: Calendar.current.startOfDay(for: date)
        ).day ?? 0
        let arguments: [String: Any] = [
            "latitude": NSDecimalNumber(string: String(format: "%.5f", place.coordinate.latitude)),
            "longitude": NSDecimalNumber(string: String(format: "%.5f", place.coordinate.longitude)),
            "hours": min(max((days + 1) * 24, 24), 168),
            "parameters": projectEolParameters,
        ]
        let request = try projectEolRequest(tool: "get_weather_forecast", arguments: arguments)
        let data = try await data(for: request)
        return try parseProjectEolForecast(data: data, place: place.name, date: date, timeZone: place.timeZone)
    }

    nonisolated static func parseProjectEolForecast(
        data: Data, place: String, date: Date, timeZone: String?
    ) throws -> SpotlightWeatherForecast {
        let content = try projectEolContent(data)
        let iso = ISO8601DateFormatter()
        let points = (content.forecast ?? []).compactMap { point -> (date: Date, values: [String: Double])? in
            guard let time = iso.date(from: point.time) else { return nil }
            return (time, point.values.mapValues(\.value))
        }.sorted { $0.date < $1.date }
        guard !points.isEmpty else { throw SpotlightWeatherError.invalidResponse }

        var calendar = Calendar.current
        if let timeZone, let zone = TimeZone(identifier: timeZone) { calendar.timeZone = zone }
        let target = calendar.startOfDay(for: date)
        let indices = points.indices.filter { calendar.isDate(points[$0].date, inSameDayAs: target) }
        let temperatures = indices.compactMap { points[$0].values["surface.air_temperature_2m"] }.map { $0 - 273.15 }
        guard let minimum = temperatures.min(), let maximum = temperatures.max() else {
            throw SpotlightWeatherError.invalidResponse
        }

        var precipitation = 0.0
        for index in indices {
            let duration = index + 1 < points.count
                ? points[index + 1].date.timeIntervalSince(points[index].date) : 3600
            precipitation += max(0, points[index].values["surface.precipitation_flux"] ?? 0) * duration
        }
        let clouds = indices.compactMap { points[$0].values["surface.cloud_area_fraction"] }
        let cloudCover = clouds.isEmpty ? 0 : clouds.reduce(0, +) / Double(clouds.count)
        let code: Int
        if precipitation >= 1 {
            code = maximum <= 0 ? 71 : 61
        } else if cloudCover < 0.2 {
            code = 0
        } else if cloudCover < 0.6 {
            code = 2
        } else {
            code = 3
        }
        let current: Double?
        if calendar.isDateInToday(target) {
            let nearest = points.min { abs($0.date.timeIntervalSinceNow) < abs($1.date.timeIntervalSinceNow) }
            current = nearest?.values["surface.air_temperature_2m"].map { $0 - 273.15 }
        } else {
            current = nil
        }
        return SpotlightWeatherForecast(
            place: place,
            date: date,
            temperature: current,
            apparentTemperature: nil,
            minimumTemperature: minimum,
            maximumTemperature: maximum,
            precipitationProbability: nil,
            weatherCode: code,
            source: "NOAA GFS · ProjectEOL"
        )
    }

    nonisolated private static func projectEolContent(_ data: Data) throws -> ProjectEolContent {
        let response = try JSONDecoder().decode(ProjectEolResponse.self, from: data)
        guard response.result.isError != true, let content = response.result.structuredContent else {
            throw SpotlightWeatherError.invalidResponse
        }
        return content
    }
}

private struct ProjectEolResponse: Decodable {
    let result: ProjectEolResult
}

private struct ProjectEolResult: Decodable {
    let isError: Bool?
    let structuredContent: ProjectEolContent?
}

private struct ProjectEolContent: Decodable {
    let results: [ProjectEolPlace]?
    let forecast: [ProjectEolPoint]?
}

private struct ProjectEolPlace: Decodable {
    let name: String
    let latitude: Double
    let longitude: Double
    let country: String?
    let timezone: String?
}

private struct ProjectEolPoint: Decodable {
    let time: String
    let values: [String: ProjectEolValue]
}

private struct ProjectEolValue: Decodable {
    let value: Double
}
