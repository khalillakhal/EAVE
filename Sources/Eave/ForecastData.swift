import Foundation

// Plain data types and JSON parsing for the weather.
// Foundation only, so this file has no UI or macOS dependencies.

// MARK: - Weather (Open-Meteo)

struct HourForecast: Identifiable, Equatable {
    var id: Date { date }
    let date: Date
    let temperature: Int
    let code: Int
    let isDay: Bool
    let uv: Int
}

struct WeatherReport: Equatable {
    var place: String
    let temperature: Int
    let humidity: Int
    let code: Int
    let isDay: Bool
    let high: Int
    let low: Int
    /// The current hour first, then the following ones.
    let hours: [HourForecast]
    /// Offset of the forecast's place, so its hours read in its own local time.
    let utcOffset: Int

    var uv: Int { hours.first?.uv ?? 0 }

    func hourLabel(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: utcOffset) ?? .current
        return String(format: "%02d", calendar.component(.hour, from: date))
    }

    static func parse(_ data: Data, place: String, now: Date = Date()) -> WeatherReport? {
        struct Response: Decodable {
            struct Current: Decodable {
                let temperature_2m: Double
                let relative_humidity_2m: Double
                let weather_code: Int
                let is_day: Int
            }
            struct Hourly: Decodable {
                let time: [Double]
                let temperature_2m: [Double?]
                let weather_code: [Int?]
                let is_day: [Int?]
                let uv_index: [Double?]
            }
            struct Daily: Decodable {
                let temperature_2m_max: [Double?]
                let temperature_2m_min: [Double?]
            }
            let utc_offset_seconds: Int
            let current: Current
            let hourly: Hourly
            let daily: Daily
        }
        guard let r = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        let h = r.hourly
        let count = [h.time.count, h.temperature_2m.count, h.weather_code.count,
                     h.is_day.count, h.uv_index.count].min() ?? 0
        let hours: [HourForecast] = (0..<count).compactMap { i in
            let date = Date(timeIntervalSince1970: h.time[i])
            guard date.addingTimeInterval(3600) > now, let temp = h.temperature_2m[i] else { return nil }
            return HourForecast(date: date, temperature: Int(temp.rounded()),
                                code: h.weather_code[i] ?? 0, isDay: h.is_day[i] == 1,
                                uv: Int((h.uv_index[i] ?? 0).rounded()))
        }
        let current = r.current
        return WeatherReport(
            place: place,
            temperature: Int(current.temperature_2m.rounded()),
            humidity: Int(current.relative_humidity_2m.rounded()),
            code: current.weather_code,
            isDay: current.is_day == 1,
            high: Int(((r.daily.temperature_2m_max.first ?? nil) ?? current.temperature_2m).rounded()),
            low: Int(((r.daily.temperature_2m_min.first ?? nil) ?? current.temperature_2m).rounded()),
            hours: Array(hours.prefix(12)),
            utcOffset: r.utc_offset_seconds)
    }
}

/// SF Symbol and wording for a WMO weather code.
func weatherSymbol(_ code: Int, isDay: Bool) -> String {
    switch code {
    case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
    case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
    case 3: return "cloud.fill"
    case 45, 48: return "cloud.fog.fill"
    case 51...57: return "cloud.drizzle.fill"
    case 61...67, 80...82: return "cloud.rain.fill"
    case 71...77, 85, 86: return "cloud.snow.fill"
    case 95...99: return "cloud.bolt.rain.fill"
    default: return "cloud.fill"
    }
}

func weatherText(_ code: Int, isDay: Bool) -> String {
    switch code {
    case 0: return isDay ? "Sunny" : "Clear"
    case 1, 2: return "Partly cloudy"
    case 3: return "Cloudy"
    case 45, 48: return "Fog"
    case 51...57: return "Drizzle"
    case 61...67, 80...82: return "Rain"
    case 71...77, 85, 86: return "Snow"
    case 95...99: return "Thunderstorm"
    default: return "Cloudy"
    }
}
