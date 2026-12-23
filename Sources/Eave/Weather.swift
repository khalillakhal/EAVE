import AppKit
import Combine
import CoreLocation
import SwiftUI

/// Weather from Open-Meteo (free, no account), for the current location or a chosen city.
final class WeatherModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var report: WeatherReport?
    @Published var message = "Loading weather\u{2026}"

    private let settings: AppSettings
    private let location = CLLocationManager()
    private var timer: Timer?
    private var citySubscription: AnyCancellable?
    /// Guards against a slow answer for an old city replacing a newer one.
    private var request = 0

    init(settings: AppSettings) {
        self.settings = settings
        super.init()
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func start() {
        // Delivers the current city straight away, then every change.
        citySubscription = settings.$city.removeDuplicates().sink { [weak self] city in
            self?.report = nil
            self?.refresh(city: city)
        }
        let t = Timer(timeInterval: 15 * 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.refresh(city: self.settings.city)
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.refresh(city: self.settings.city)
            }
    }

    private func refresh(city: String) {
        request += 1
        if city.isEmpty {
            requestLocation()
        } else {
            lookUp(city: city, request: request)
        }
    }

    // MARK: Current location

    private func requestLocation() {
        switch location.authorizationStatus {
        case .notDetermined:
            message = "Allow location, or right-click here to set a city."
            location.requestWhenInUseAuthorization()
        case .denied, .restricted:
            message = "Right-click here to set a city to see the weather."
        default:
            location.requestLocation()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard settings.city.isEmpty, manager.authorizationStatus != .notDetermined else { return }
        requestLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard settings.city.isEmpty, let place = locations.last else { return }
        let current = request
        CLGeocoder().reverseGeocodeLocation(place) { [weak self] marks, _ in
            let name = marks?.first?.locality ?? "Here"
            DispatchQueue.main.async {
                self?.load(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude,
                           name: name, request: current)
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if report == nil { message = "Couldn't find your location. Right-click here to set a city." }
    }

    // MARK: Chosen city

    private func lookUp(city: String, request: Int) {
        struct Response: Decodable {
            struct Place: Decodable { let name: String; let latitude: Double; let longitude: Double }
            let results: [Place]?
        }
        var parts = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        parts.queryItems = [URLQueryItem(name: "name", value: city), URLQueryItem(name: "count", value: "1")]
        URLSession.shared.dataTask(with: parts.url!) { [weak self] data, _, _ in
            let response = data.flatMap { try? JSONDecoder().decode(Response.self, from: $0) }
            DispatchQueue.main.async {
                guard let self, self.request == request else { return }
                if let place = response?.results?.first {
                    self.load(latitude: place.latitude, longitude: place.longitude,
                              name: place.name, request: request)
                } else if self.report == nil {
                    self.message = response == nil ? "Couldn't load the weather."
                                                   : "No city found called \u{201C}\(city)\u{201D}."
                }
            }
        }.resume()
    }

    // MARK: Forecast

    private func load(latitude: Double, longitude: Double, name: String, request: Int) {
        var parts = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        var items = [
            // Two decimals is about a kilometre: enough for weather, without sending an exact address.
            URLQueryItem(name: "latitude", value: String(format: "%.2f", latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.2f", longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,relative_humidity_2m,weather_code,is_day"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code,is_day,uv_index"),
            URLQueryItem(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "2"),
        ]
        if Locale.current.measurementSystem == .us {
            items.append(URLQueryItem(name: "temperature_unit", value: "fahrenheit"))
        }
        parts.queryItems = items
        URLSession.shared.dataTask(with: parts.url!) { [weak self] data, _, _ in
            let report = data.flatMap { WeatherReport.parse($0, place: name) }
            DispatchQueue.main.async {
                guard let self, self.request == request else { return }
                if let report {
                    self.report = report
                } else if self.report == nil {
                    self.message = "Couldn't load the weather."
                }
            }
        }.resume()
    }
}

/// The Weather tab.
struct WeatherCard: View {
    @ObservedObject var weather: WeatherModel

    var body: some View {
        if let report = weather.report {
            VStack(spacing: 8) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(report.place).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text("\(report.temperature)\u{00B0}")
                            .font(.system(size: 36, weight: .light))
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Image(systemName: weatherSymbol(report.code, isDay: report.isDay))
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 16))
                        Text(weatherText(report.code, isDay: report.isDay))
                            .font(.system(size: 11, weight: .semibold))
                        Text("H:\(report.high)\u{00B0} L:\(report.low)\u{00B0}  UV \(report.uv)")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
                HStack(spacing: 0) {
                    ForEach(report.hours.prefix(6)) { hour in
                        VStack(spacing: 4) {
                            Text(report.hourLabel(hour.date))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white.opacity(0.6))
                            Image(systemName: weatherSymbol(hour.code, isDay: hour.isDay))
                                .symbolRenderingMode(.multicolor)
                                .font(.system(size: 13))
                                .frame(height: 16)
                            Text("\(hour.temperature)\u{00B0}")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .monospacedDigit()
            .foregroundStyle(.white)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "cloud.sun").font(.system(size: 22))
                Text(weather.message)
                    .font(.system(size: 11, weight: .medium))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(.white.opacity(0.55))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
