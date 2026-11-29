import Foundation

struct TracerouteHop: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let hopNumber: Int
    let ttl: Int
    let ipAddress: String?
    let hostname: String?
    let probeRTTsMs: [Double?]
    let reachedDestination: Bool
    var geoInfo: GeoIPInfo?

    init(
        id: UUID = UUID(),
        hopNumber: Int,
        ttl: Int,
        ipAddress: String?,
        hostname: String?,
        probeRTTsMs: [Double?],
        reachedDestination: Bool = false,
        geoInfo: GeoIPInfo? = nil
    ) {
        self.id = id
        self.hopNumber = hopNumber
        self.ttl = ttl
        self.ipAddress = ipAddress
        self.hostname = hostname
        self.probeRTTsMs = probeRTTsMs
        self.reachedDestination = reachedDestination
        self.geoInfo = geoInfo
    }

    var averageRTTMs: Double? {
        let valid = probeRTTsMs.compactMap { $0 }
        guard !valid.isEmpty else { return nil }
        return valid.reduce(0, +) / Double(valid.count)
    }

    var minRTTMs: Double? {
        probeRTTsMs.compactMap { $0 }.min()
    }

    var maxRTTMs: Double? {
        probeRTTsMs.compactMap { $0 }.max()
    }

    var allTimedOut: Bool {
        probeRTTsMs.allSatisfy { $0 == nil }
    }
}

struct TracerouteSession: Identifiable, Codable, Sendable {
    let id: UUID
    let target: String
    let resolvedIP: String
    let startedAt: Date
    var completedAt: Date?
    var hops: [TracerouteHop]
    var isRunning: Bool
    var errorMessage: String?

    init(
        id: UUID = UUID(),
        target: String,
        resolvedIP: String = "",
        startedAt: Date = Date(),
        completedAt: Date? = nil,
        hops: [TracerouteHop] = [],
        isRunning: Bool = true,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.target = target
        self.resolvedIP = resolvedIP
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.hops = hops
        self.isRunning = isRunning
        self.errorMessage = errorMessage
    }
}
