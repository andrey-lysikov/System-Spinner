//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation

struct SpotlightWeatherForecast: Equatable, Sendable {
    let place: String
    let date: Date
    let temperature: Double?
    let apparentTemperature: Double?
    let minimumTemperature: Double
    let maximumTemperature: Double
    let precipitationProbability: Int?
    let weatherCode: Int
    var source: String? = nil

    var temperatureText: String {
        if let temperature { return Self.temperature(temperature) }
        return "\(Self.temperature(maximumTemperature)) / \(Self.temperature(minimumTemperature))"
    }

    var condition: String {
        switch weatherCode {
        case 0, 1: localizedString("Clear")
        case 2: localizedString("Partly cloudy")
        case 3: localizedString("Overcast")
        case 45, 48: localizedString("Fog")
        case 51...57: localizedString("Drizzle")
        case 61...67, 80...82: localizedString("Rain")
        case 71...77, 85, 86: localizedString("Snow")
        case 95...99: localizedString("Thunderstorm")
        default: localizedString("Cloudy")
        }
    }

    var systemImage: String {
        switch weatherCode {
        case 0, 1: "sun.max"
        case 2: "cloud.sun"
        case 3, 45, 48: "cloud"
        case 51...67, 80...82: "cloud.rain"
        case 71...77, 85, 86: "cloud.snow"
        case 95...99: "cloud.bolt.rain"
        default: "cloud"
        }
    }

    var detail: String {
        var parts = [condition]
        if !Calendar.current.isDateInToday(date) {
            parts.append(date.formatted(date: .abbreviated, time: .omitted))
        }
        if let apparentTemperature {
            parts.append(String(format: localizedString("Feels like %@"), Self.temperature(apparentTemperature)))
        }
        if temperature != nil {
            parts.append("\(Self.temperature(minimumTemperature))…\(Self.temperature(maximumTemperature))")
        }
        if let precipitationProbability {
            let probability = (Double(precipitationProbability) / 100).formatted(.percent)
            parts.append(String(format: localizedString("Precipitation: %@"), probability))
        }
        if let source { parts.append(source) }
        return parts.joined(separator: " · ")
    }

    var copyText: String {
        "\(place): \(temperatureText), \(detail)"
    }

    static func temperature(_ value: Double) -> String {
        "\(Int(value.rounded()))°C"
    }
}

enum SpotlightWeatherError: LocalizedError {
    case locationUnavailable
    case placeNotFound(String)
    case unsupportedDate
    case network
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .locationUnavailable:
            localizedString("Location is unavailable. Allow access in System Settings or specify a city.")
        case .placeNotFound(let place):
            String(format: localizedString("The place could not be found: %@"), place)
        case .unsupportedDate:
            localizedString("The forecast is available for today and the next 15 days.")
        case .network:
            localizedString("Check the connection and try again.")
        case .invalidResponse:
            localizedString("The weather service returned an invalid response.")
        }
    }
}

struct SpotlightWeatherPlace: Sendable {
    let name: String
    let coordinate: SkyLocation.Coordinate
    let timeZone: String?
}

@MainActor
final class SpotlightWeatherService {
    static let shared = SpotlightWeatherService()

    private init() {}

    func forecast(location: String?, date: Date) async throws -> SpotlightWeatherForecast {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let target = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: today, to: target).day ?? -1
        guard (0...15).contains(days) else { throw SpotlightWeatherError.unsupportedDate }
        let requestedPlace = location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let place: SpotlightWeatherPlace
        if requestedPlace.isEmpty {
            guard let current = await SkyWeatherService.shared.currentLocation() else {
                throw SpotlightWeatherError.locationUnavailable
            }
            place = SpotlightWeatherPlace(
                name: localizedString("Current location"), coordinate: current, timeZone: TimeZone.current.identifier
            )
        } else {
            place = try await Self.geocode(requestedPlace)
        }
        do {
            let data = try await Self.data(for: Self.forecastURL(coordinate: place.coordinate, date: date))
            return try Self.parseForecast(data: data, place: place.name, date: date)
        } catch {
            if error is CancellationError { throw error }
            if days > 6 { throw error }
            return try await Self.projectEolForecast(place: place, date: date)
        }
    }

    nonisolated static func forecastURL(coordinate: SkyLocation.Coordinate, date: Date) -> URL {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        let day = dayString(date)
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.5f", coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.5f", coordinate.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,weather_code"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            URLQueryItem(name: "start_date", value: day),
            URLQueryItem(name: "end_date", value: day),
            URLQueryItem(name: "timezone", value: "auto"),
        ]
        return components.url!
    }

    nonisolated static func geocodingURL(place: String) -> URL? {
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        components?.queryItems = [
            URLQueryItem(name: "name", value: place),
            URLQueryItem(name: "count", value: "1"),
            URLQueryItem(name: "language", value: language),
            URLQueryItem(name: "format", value: "json"),
        ]
        return components?.url
    }

    nonisolated static func parseForecast(data: Data, place: String, date: Date) throws -> SpotlightWeatherForecast {
        let response: ForecastResponse
        do {
            response = try JSONDecoder().decode(ForecastResponse.self, from: data)
        } catch {
            throw SpotlightWeatherError.invalidResponse
        }
        let targetDay = dayString(date)
        guard let index = response.daily.time.firstIndex(of: targetDay),
            response.daily.weatherCode.indices.contains(index),
            response.daily.temperatureMin.indices.contains(index),
            response.daily.temperatureMax.indices.contains(index),
            let minimum = response.daily.temperatureMin[index],
            let maximum = response.daily.temperatureMax[index]
        else { throw SpotlightWeatherError.invalidResponse }
        let isToday = Calendar.current.isDateInToday(date)
        let current = isToday ? response.current : nil
        guard let code = current?.weatherCode ?? response.daily.weatherCode[index] else {
            throw SpotlightWeatherError.invalidResponse
        }
        let precipitation: Int?
        if response.daily.precipitationProbability.indices.contains(index) {
            precipitation = response.daily.precipitationProbability[index]
        } else {
            precipitation = nil
        }
        return SpotlightWeatherForecast(
            place: place,
            date: date,
            temperature: current?.temperature,
            apparentTemperature: current?.apparentTemperature,
            minimumTemperature: minimum,
            maximumTemperature: maximum,
            precipitationProbability: precipitation,
            weatherCode: code
        )
    }

    private static func geocode(_ place: String) async throws -> SpotlightWeatherPlace {
        do {
            guard let url = geocodingURL(place: place) else { throw SpotlightWeatherError.placeNotFound(place) }
            let data = try await data(for: url)
            let response = try JSONDecoder().decode(GeocodingResponse.self, from: data)
            guard let result = response.results?.first else { throw SpotlightWeatherError.placeNotFound(place) }
            let name = [result.name, result.country].compactMap { $0 }.joined(separator: ", ")
            return SpotlightWeatherPlace(
                name: name,
                coordinate: SkyLocation.Coordinate(latitude: result.latitude, longitude: result.longitude),
                timeZone: result.timezone
            )
        } catch {
            if error is CancellationError { throw error }
            return try await projectEolGeocode(place)
        }
    }

    nonisolated static func data(for url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("System Spinner", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await data(for: request)
    }

    nonisolated static func data(for request: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw SpotlightWeatherError.invalidResponse
            }
            return data
        } catch let error as SpotlightWeatherError {
            throw error
        } catch let error as CancellationError {
            throw error
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw SpotlightWeatherError.network
        }
    }

    nonisolated private static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private struct GeocodingResponse: Decodable {
        struct Place: Decodable {
            let name: String
            let latitude: Double
            let longitude: Double
            let country: String?
            let timezone: String?
        }
        let results: [Place]?
    }

    private struct ForecastResponse: Decodable {
        struct Current: Decodable {
            let temperature: Double?
            let apparentTemperature: Double?
            let weatherCode: Int?

            enum CodingKeys: String, CodingKey {
                case temperature = "temperature_2m"
                case apparentTemperature = "apparent_temperature"
                case weatherCode = "weather_code"
            }
        }

        struct Daily: Decodable {
            let time: [String]
            let weatherCode: [Int?]
            let temperatureMax: [Double?]
            let temperatureMin: [Double?]
            let precipitationProbability: [Int?]

            enum CodingKeys: String, CodingKey {
                case time
                case weatherCode = "weather_code"
                case temperatureMax = "temperature_2m_max"
                case temperatureMin = "temperature_2m_min"
                case precipitationProbability = "precipitation_probability_max"
            }
        }

        let current: Current?
        let daily: Daily
    }
}
