import Foundation

enum PingTimeWindow: String, CaseIterable, Identifiable {
    case oneMinute = "1m"
    case fiveMinutes = "5m"
    case fifteenMinutes = "15m"
    case oneHour = "1h"
    case sixHours = "6h"
    case twentyFourHours = "24h"

    var id: String { rawValue }

    var duration: TimeInterval {
        switch self {
        case .oneMinute: return 60
        case .fiveMinutes: return 5 * 60
        case .fifteenMinutes: return 15 * 60
        case .oneHour: return 60 * 60
        case .sixHours: return 6 * 60 * 60
        case .twentyFourHours: return 24 * 60 * 60
        }
    }
}

struct PingSample: Identifiable, Codable, Sendable {
    let id: UUID
    let timestamp: Date
    let sequence: UInt16
    let ttl: Int?
    let rttMs: Double?
    let isSuccess: Bool
    let errorMessage: String?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        sequence: UInt16,
        ttl: Int? = nil,
        rttMs: Double? = nil,
        isSuccess: Bool,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.sequence = sequence
        self.ttl = ttl
        self.rttMs = rttMs
        self.isSuccess = isSuccess
        self.errorMessage = errorMessage
    }
}

struct PingChartPoint: Identifiable, Sendable {
    let id: UUID
    let timestamp: Date
    let sequence: UInt16
    let avgRttMs: Double?
    let minRttMs: Double?
    let maxRttMs: Double?
    let hasLoss: Bool
    let sampleCount: Int
}

extension Array where Element == PingSample {
    /// Downsamples large ping series into at most `maxBuckets` points while preserving packet-loss markers and min/max spikes.
    func downsampledForChart(maxBuckets: Int = 180) -> [PingChartPoint] {
        guard !isEmpty else { return [] }
        if count <= maxBuckets {
            return map { sample in
                PingChartPoint(
                    id: sample.id,
                    timestamp: sample.timestamp,
                    sequence: sample.sequence,
                    avgRttMs: sample.isSuccess ? sample.rttMs : nil,
                    minRttMs: sample.isSuccess ? sample.rttMs : nil,
                    maxRttMs: sample.isSuccess ? sample.rttMs : nil,
                    hasLoss: !sample.isSuccess,
                    sampleCount: 1
                )
            }
        }

        let bucketSize = Swift.max(1, Int(ceil(Double(count) / Double(maxBuckets))))
        var result: [PingChartPoint] = []
        result.reserveCapacity(maxBuckets + 1)

        var idx = 0
        while idx < count {
            let end = Swift.min(idx + bucketSize, count)
            let slice = self[idx..<end]
            let rtts = slice.compactMap { $0.isSuccess ? $0.rttMs : nil }
            let hasLoss = slice.contains { !$0.isSuccess }
            let midSample = slice[slice.index(slice.startIndex, offsetBy: slice.count / 2)]

            let avg = rtts.isEmpty ? nil : rtts.reduce(0, +) / Double(rtts.count)
            result.append(
                PingChartPoint(
                    id: midSample.id,
                    timestamp: midSample.timestamp,
                    sequence: midSample.sequence,
                    avgRttMs: avg,
                    minRttMs: rtts.min(),
                    maxRttMs: rtts.max(),
                    hasLoss: hasLoss,
                    sampleCount: slice.count
                )
            )
            idx = end
        }
        return result
    }
}

struct PingStatistics: Sendable {
    let sent: Int
    let received: Int
    let lost: Int
    let lossPercentage: Double
    let currentMs: Double?
    let minMs: Double?
    let avgMs: Double?
    let maxMs: Double?
    let jitterMs: Double?

    static let empty = PingStatistics(
        sent: 0,
        received: 0,
        lost: 0,
        lossPercentage: 0,
        currentMs: nil,
        minMs: nil,
        avgMs: nil,
        maxMs: nil,
        jitterMs: nil
    )

    static func compute(from samples: [PingSample]) -> PingStatistics {
        let sent = samples.count
        guard sent > 0 else { return .empty }

        let rtts = samples.compactMap(\.rttMs)
        let received = rtts.count
        let lost = sent - received
        let lossPct = (Double(lost) / Double(sent)) * 100.0

        let currentMs = samples.last?.rttMs
        let minMs = rtts.min()
        let maxMs = rtts.max()
        let avgMs = rtts.isEmpty ? nil : rtts.reduce(0, +) / Double(rtts.count)

        var jitterMs: Double?
        if rtts.count >= 2 {
            var diffs: Double = 0
            for i in 1..<rtts.count {
                diffs += abs(rtts[i] - rtts[i - 1])
            }
            jitterMs = diffs / Double(rtts.count - 1)
        }

        return PingStatistics(
            sent: sent,
            received: received,
            lost: lost,
            lossPercentage: lossPct,
            currentMs: currentMs,
            minMs: minMs,
            avgMs: avgMs,
            maxMs: maxMs,
            jitterMs: jitterMs
        )
    }
}
