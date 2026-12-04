import Foundation
import SwiftData

@Model
final class StoredPingTarget {
    @Attribute(.unique) var id: UUID
    var name: String
    var host: String
    var intervalSeconds: Double
    var highLatencyThresholdMs: Double
    var familyRawValue: String
    var createdAt: Date

    init(
        id: UUID,
        name: String,
        host: String,
        intervalSeconds: Double,
        highLatencyThresholdMs: Double,
        familyRawValue: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.intervalSeconds = intervalSeconds
        self.highLatencyThresholdMs = highLatencyThresholdMs
        self.familyRawValue = familyRawValue
        self.createdAt = createdAt
    }
}

@Model
final class StoredPingSample {
    var id: UUID
    var targetID: UUID
    var timestamp: Date
    var sequence: Int
    var ttl: Int?
    var rttMs: Double?
    var isSuccess: Bool
    var errorMessage: String?

    init(
        id: UUID,
        targetID: UUID,
        timestamp: Date,
        sequence: Int,
        ttl: Int?,
        rttMs: Double?,
        isSuccess: Bool,
        errorMessage: String?
    ) {
        self.id = id
        self.targetID = targetID
        self.timestamp = timestamp
        self.sequence = sequence
        self.ttl = ttl
        self.rttMs = rttMs
        self.isSuccess = isSuccess
        self.errorMessage = errorMessage
    }
}

@Model
final class StoredTracerouteSession {
    @Attribute(.unique) var id: UUID
    var target: String
    var resolvedIP: String
    var startedAt: Date
    var completedAt: Date?
    var hopsJSONData: Data
    var errorMessage: String?

    init(
        id: UUID,
        target: String,
        resolvedIP: String,
        startedAt: Date,
        completedAt: Date?,
        hopsJSONData: Data,
        errorMessage: String?
    ) {
        self.id = id
        self.target = target
        self.resolvedIP = resolvedIP
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.hopsJSONData = hopsJSONData
        self.errorMessage = errorMessage
    }
}

@MainActor
final class PersistenceManager {
    static let shared = PersistenceManager()

    let container: ModelContainer
    private var pendingSamples: [(UUID, PingSample)] = []
    private var flushTask: Task<Void, Never>?

    private init() {
        let schema = Schema([
            StoredPingTarget.self,
            StoredPingSample.self,
            StoredTracerouteSession.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            self.container = try ModelContainer(for: schema, configurations: [config])
        } catch {
            // Fallback to in-memory store if disk store fails
            let memConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            self.container = try! ModelContainer(for: schema, configurations: [memConfig])
        }
        startPeriodicFlush()
    }

    private func startPeriodicFlush() {
        flushTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                self?.flushPendingSamples()
            }
        }
    }

    func loadTargets() -> [StoredPingTarget] {
        let descriptor = FetchDescriptor<StoredPingTarget>(
            sortBy: [SortDescriptor(\.createdAt, order: .forward)]
        )
        return (try? container.mainContext.fetch(descriptor)) ?? []
    }

    func saveTarget(_ target: PingTargetState) {
        let context = container.mainContext
        let targetID = target.id
        let descriptor = FetchDescriptor<StoredPingTarget>(
            predicate: #Predicate { $0.id == targetID }
        )
        if let existing = try? context.fetch(descriptor).first {
            existing.name = target.name
            existing.host = target.host
            existing.intervalSeconds = target.intervalSeconds
            existing.highLatencyThresholdMs = target.highLatencyThresholdMs
            existing.familyRawValue = target.familyPreference.rawValue
        } else {
            let stored = StoredPingTarget(
                id: target.id,
                name: target.name,
                host: target.host,
                intervalSeconds: target.intervalSeconds,
                highLatencyThresholdMs: target.highLatencyThresholdMs,
                familyRawValue: target.familyPreference.rawValue
            )
            context.insert(stored)
        }
        try? context.save()
    }

    func deleteTarget(id: UUID) {
        let context = container.mainContext
        let targetDescriptor = FetchDescriptor<StoredPingTarget>(
            predicate: #Predicate { $0.id == id }
        )
        if let targets = try? context.fetch(targetDescriptor) {
            targets.forEach { context.delete($0) }
        }
        deleteSamples(for: id)
    }

    func loadRecentSamples(for targetID: UUID, since cutoff: Date = Date().addingTimeInterval(-24 * 60 * 60)) -> [PingSample] {
        let context = container.mainContext
        let descriptor = FetchDescriptor<StoredPingSample>(
            predicate: #Predicate { $0.targetID == targetID && $0.timestamp >= cutoff },
            sortBy: [SortDescriptor(\.timestamp, order: .forward)]
        )
        let stored = (try? context.fetch(descriptor)) ?? []
        return stored.map {
            PingSample(
                id: $0.id,
                timestamp: $0.timestamp,
                sequence: UInt16(clamping: $0.sequence),
                ttl: $0.ttl,
                rttMs: $0.rttMs,
                isSuccess: $0.isSuccess,
                errorMessage: $0.errorMessage
            )
        }
    }

    func enqueueSample(_ sample: PingSample, for targetID: UUID) {
        pendingSamples.append((targetID, sample))
        if pendingSamples.count >= 25 {
            flushPendingSamples()
        }
    }

    func flushPendingSamples() {
        guard !pendingSamples.isEmpty else { return }
        let batch = pendingSamples
        pendingSamples.removeAll(keepingCapacity: true)
        let context = container.mainContext
        for (targetID, sample) in batch {
            context.insert(
                StoredPingSample(
                    id: sample.id,
                    targetID: targetID,
                    timestamp: sample.timestamp,
                    sequence: Int(sample.sequence),
                    ttl: sample.ttl,
                    rttMs: sample.rttMs,
                    isSuccess: sample.isSuccess,
                    errorMessage: sample.errorMessage
                )
            )
        }
        try? context.save()
    }

    func deleteSamples(for targetID: UUID) {
        pendingSamples.removeAll { $0.0 == targetID }
        let context = container.mainContext
        let descriptor = FetchDescriptor<StoredPingSample>(
            predicate: #Predicate { $0.targetID == targetID }
        )
        if let items = try? context.fetch(descriptor) {
            items.forEach { context.delete($0) }
            try? context.save()
        }
    }

    func saveTraceroute(_ session: TracerouteSession) {
        let context = container.mainContext
        let data = (try? JSONEncoder().encode(session.hops)) ?? Data()
        let sessionID = session.id
        let descriptor = FetchDescriptor<StoredTracerouteSession>(
            predicate: #Predicate { $0.id == sessionID }
        )
        if let existing = try? context.fetch(descriptor).first {
            existing.hopsJSONData = data
            existing.completedAt = session.completedAt
            existing.resolvedIP = session.resolvedIP
            existing.errorMessage = session.errorMessage
        } else {
            context.insert(
                StoredTracerouteSession(
                    id: session.id,
                    target: session.target,
                    resolvedIP: session.resolvedIP,
                    startedAt: session.startedAt,
                    completedAt: session.completedAt,
                    hopsJSONData: data,
                    errorMessage: session.errorMessage
                )
            )
        }
        try? context.save()
    }

    func loadTracerouteHistory(limit: Int = 50) -> [TracerouteSession] {
        let context = container.mainContext
        var descriptor = FetchDescriptor<StoredTracerouteSession>(
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        let items = (try? context.fetch(descriptor)) ?? []
        return items.map { item in
            let hops = (try? JSONDecoder().decode([TracerouteHop].self, from: item.hopsJSONData)) ?? []
            return TracerouteSession(
                id: item.id,
                target: item.target,
                resolvedIP: item.resolvedIP,
                startedAt: item.startedAt,
                completedAt: item.completedAt,
                hops: hops,
                isRunning: false,
                errorMessage: item.errorMessage
            )
        }
    }
}
