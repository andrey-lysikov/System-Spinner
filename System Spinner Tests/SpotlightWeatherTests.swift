//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import System_Spinner

@Suite("Spotlight weather")
struct SpotlightWeatherTests {
    @Test("Natural requests use a city or current location and resolve the day")
    func weatherRequests() {
        let now = Date()
        guard case .weather(let currentLocation, _)? = SpotlightInterpreter.weatherRequest("погода", now: now) else {
            Issue.record("Expected current-location weather")
            return
        }
        #expect(currentLocation == nil)

        guard case .weather(let city, let date)? = SpotlightInterpreter.weatherRequest("будет ли дождь завтра в Сочи?", now: now) else {
            Issue.record("Expected city weather")
            return
        }
        #expect(city == "Сочи")
        #expect(Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: now), to: Calendar.current.startOfDay(for: date)).day == 1)

        guard case .weather(let englishCity, _)? = SpotlightInterpreter.weatherRequest("weather in New York", now: now) else {
            Issue.record("Expected English weather request")
            return
        }
        #expect(englishCity == "New York")
        #expect(SpotlightInterpreter.weatherRequest("найти погоду", now: now) == nil)
    }

    @Test("Open-Meteo response becomes current weather")
    func parsesCurrentForecast() throws {
        let now = Date()
        let data = Data("""
            {
              "current": {"temperature_2m": 12.4, "apparent_temperature": 10.2, "weather_code": 2},
              "daily": {
                "time": ["\(Self.day(now))"],
                "weather_code": [3],
                "temperature_2m_max": [15.8],
                "temperature_2m_min": [7.1],
                "precipitation_probability_max": [35]
              }
            }
            """.utf8)
        let forecast = try SpotlightWeatherService.parseForecast(data: data, place: "Москва", date: now)
        #expect(forecast.temperature == 12.4)
        #expect(forecast.apparentTemperature == 10.2)
        #expect(forecast.minimumTemperature == 7.1)
        #expect(forecast.maximumTemperature == 15.8)
        #expect(forecast.precipitationProbability == 35)
        #expect(forecast.weatherCode == 2)
        #expect(forecast.temperatureText == "12°C")
        #expect(!forecast.detail.isEmpty)
        #expect(forecast.detail.contains(0.35.formatted(.percent)))
        #expect(forecast.copyText.contains("Москва"))
    }

    @Test("Weather uses the shared multilingual date parser")
    func weatherSharedDates() {
        let now = Date()
        guard case .weather(let city, let date)? = SpotlightInterpreter.weatherRequest("weather morgen in Berlin", now: now) else {
            Issue.record("Expected German tomorrow weather")
            return
        }
        #expect(city == "Berlin")
        #expect(Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: now), to: Calendar.current.startOfDay(for: date)).day == 1)
    }

    @Test("Future forecast uses daily values and rejects invalid data")
    func parsesFutureForecast() throws {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: .now)!
        let data = Data("""
            {
              "daily": {
                "time": ["\(Self.day(tomorrow))"],
                "weather_code": [61],
                "temperature_2m_max": [9.6],
                "temperature_2m_min": [-2.4],
                "precipitation_probability_max": [80]
              }
            }
            """.utf8)
        let forecast = try SpotlightWeatherService.parseForecast(data: data, place: "Сочи", date: tomorrow)
        #expect(forecast.temperature == nil)
        #expect(forecast.temperatureText == "10°C / -2°C")
        #expect(forecast.systemImage == "cloud.rain")

        do {
            _ = try SpotlightWeatherService.parseForecast(data: Data("not json".utf8), place: "", date: tomorrow)
            Issue.record("Expected invalid response")
        } catch SpotlightWeatherError.invalidResponse {
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("Requests contain coordinates, target day and encoded city")
    func requestURLs() throws {
        let date = Date()
        let coordinate = SkyLocation.Coordinate(latitude: 55.7558, longitude: 37.6173)
        let forecastURL = SpotlightWeatherService.forecastURL(coordinate: coordinate, date: date)
        let forecastItems = URLComponents(url: forecastURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(forecastItems.first(where: { $0.name == "start_date" })?.value == Self.day(date))
        #expect(forecastItems.first(where: { $0.name == "end_date" })?.value == Self.day(date))
        #expect(forecastItems.first(where: { $0.name == "timezone" })?.value == "auto")
        #expect(forecastItems.first(where: { $0.name == "latitude" })?.value == "55.75580")

        let geocodingURL = try #require(SpotlightWeatherService.geocodingURL(place: "Нью Йорк"))
        let query = URLComponents(url: geocodingURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.first(where: { $0.name == "name" })?.value == "Нью Йорк")
        #expect(query.first(where: { $0.name == "count" })?.value == "1")
    }

    @Test("ProjectEOL supplies geocoding and an aggregated NOAA forecast")
    func projectEolFallback() throws {
        let placeData = Data("""
            {"result":{"structuredContent":{"results":[{"name":"Краснодар","latitude":45.0355,"longitude":38.9753,"country":"RU","timezone":"Europe/Moscow"}]}}}
            """.utf8)
        let place = try SpotlightWeatherService.parseProjectEolPlace(data: placeData, requestedPlace: "Краснодар")
        #expect(place.coordinate.latitude == 45.0355)
        #expect(place.timeZone == "Europe/Moscow")
        #expect(place.name.contains("Краснодар"))

        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: .now)!
        let iso = ISO8601DateFormatter()
        let times = [0, 3, 6].compactMap { hour in
            Calendar.current.date(byAdding: .hour, value: hour, to: Calendar.current.startOfDay(for: tomorrow)).map(iso.string(from:))
        }
        let points = [
            (times[0], 273.15, 0.1, 0.0),
            (times[1], 275.15, 0.8, 0.001),
            (times[2], 274.15, 0.9, 0.001),
        ].map { time, temperature, cloud, rain in
            "{\"time\":\"\(time)\",\"values\":{\"surface.air_temperature_2m\":{\"value\":\(temperature)},\"surface.cloud_area_fraction\":{\"value\":\(cloud)},\"surface.precipitation_flux\":{\"value\":\(rain)}}}"
        }.joined(separator: ",")
        let forecastData = Data("{\"result\":{\"structuredContent\":{\"forecast\":[\(points)]}}}".utf8)
        let forecast = try SpotlightWeatherService.parseProjectEolForecast(
            data: forecastData, place: place.name, date: tomorrow, timeZone: place.timeZone
        )
        #expect(forecast.temperature == nil)
        #expect(forecast.minimumTemperature == 0)
        #expect(forecast.maximumTemperature == 2)
        #expect(forecast.weatherCode == 61)
        #expect(forecast.source == "NOAA GFS · ProjectEOL")
        #expect(forecast.detail.contains("ProjectEOL"))

        let request = try SpotlightWeatherService.projectEolRequest(
            tool: "search_locations", arguments: ["query": "Краснодар", "limit": 1]
        )
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let params = try #require(json["params"] as? [String: Any])
        #expect(params["name"] as? String == "search_locations")
    }

    private static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
