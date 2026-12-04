import Foundation
import CoreLocation

struct GeoIPInfo: Codable, Hashable, Sendable {
    let ip: String
    let city: String?
    let country: String?
    let countryCode: String?
    let isp: String?
    let asn: String?
    let latitude: Double?
    let longitude: Double?
    let isPrivateNetwork: Bool

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var shortLocation: String {
        if isPrivateNetwork {
            return "Local / Private Network"
        }
        let parts = [city, countryCode ?? country].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? "Unknown Location" : parts.joined(separator: ", ")
    }
}

actor GeoIPLookupService {
    static let shared = GeoIPLookupService()

    private var cache: [String: GeoIPInfo] = [:]
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 4.0
        self.session = URLSession(configuration: config)
    }

    func lookup(ip: String) async -> GeoIPInfo {
        if let cached = cache[ip] {
            return cached
        }

        if Self.isPrivateOrReservedIP(ip) {
            let info = GeoIPInfo(
                ip: ip,
                city: nil,
                country: nil,
                countryCode: nil,
                isp: "Private Network",
                asn: nil,
                latitude: nil,
                longitude: nil,
                isPrivateNetwork: true
            )
            cache[ip] = info
            return info
        }

        guard let url = URL(string: "https://ipwho.is/\(ip)") else {
            return GeoIPInfo(ip: ip, city: nil, country: nil, countryCode: nil, isp: nil, asn: nil, latitude: nil, longitude: nil, isPrivateNetwork: false)
        }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            let decoded = try JSONDecoder().decode(IPWhoIsResponse.self, from: data)
            guard decoded.success else {
                throw URLError(.cannotParseResponse)
            }
            let asnString = decoded.connection?.asn.map { "AS\($0)" }
            let info = GeoIPInfo(
                ip: ip,
                city: decoded.city,
                country: decoded.country,
                countryCode: decoded.country_code,
                isp: decoded.connection?.isp ?? decoded.connection?.org,
                asn: asnString,
                latitude: decoded.latitude,
                longitude: decoded.longitude,
                isPrivateNetwork: false
            )
            cache[ip] = info
            return info
        } catch {
            let fallback = GeoIPInfo(
                ip: ip,
                city: nil,
                country: nil,
                countryCode: nil,
                isp: nil,
                asn: nil,
                latitude: nil,
                longitude: nil,
                isPrivateNetwork: false
            )
            cache[ip] = fallback
            return fallback
        }
    }

    static func isPrivateOrReservedIP(_ ip: String) -> Bool {
        if ip == "::1" || ip.hasPrefix("fe80:") || ip.hasPrefix("fc") || ip.hasPrefix("fd") {
            return true
        }
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        let (a, b) = (parts[0], parts[1])
        if a == 10 { return true }
        if a == 127 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        if a == 169 && b == 254 { return true }
        if a == 100 && (64...127).contains(b) { return true } // CGNAT
        return false
    }
}

private struct IPWhoIsResponse: Decodable {
    let success: Bool
    let country: String?
    let country_code: String?
    let city: String?
    let latitude: Double?
    let longitude: Double?
    let connection: Connection?

    struct Connection: Decodable {
        let asn: Int?
        let org: String?
        let isp: String?
    }
}
