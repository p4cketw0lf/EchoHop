import Foundation
import Observation

@MainActor
@Observable
final class PingTargetState: Identifiable, Hashable {
    let id: UUID
    var name: String
    var host: String
    var intervalSeconds: Double {
        didSet { PersistenceManager.shared.saveTarget(self) }
    }
    var highLatencyThresholdMs: Double {
        didSet { PersistenceManager.shared.saveTarget(self) }
    }
    var familyPreference: IPFamily {
        didSet { PersistenceManager.shared.saveTarget(self) }
    }
    var selectedWindow: PingTimeWindow = .fiveMinutes
    var isRunning: Bool = false
    var samples: [PingSample] = []
    var statistics: PingStatistics = .empty
    var lastError: String?

    private var worker: PingWorker?
    private var streamTask: Task<Void, Never>?

    // Cap in-memory samples to ~24h at 1s = 86,400 samples
    private let maxInMemorySamples = 90_000

    init(
        id: UUID = UUID(),
        name: String,
        host: String,
        intervalSeconds: Double = 1.0,
        highLatencyThresholdMs: Double = 100.0,
        familyPreference: IPFamily = .auto,
        initialSamples: [PingSample] = []
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.intervalSeconds = intervalSeconds
        self.highLatencyThresholdMs = highLatencyThresholdMs
        self.familyPreference = familyPreference
        self.samples = initialSamples
        self.statistics = PingStatistics.compute(from: samplesInSelectedWindow)
    }

    nonisolated static func == (lhs: PingTargetState, rhs: PingTargetState) -> Bool {
        lhs.id == rhs.id
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        lastError = nil

        let worker = PingWorker(
            host: host,
            interval: intervalSeconds,
            familyPreference: familyPreference
        )
        self.worker = worker

        let stream = worker.start()
        streamTask = Task { [weak self] in
            for await sample in stream {
                guard let self, !Task.isCancelled else { break }
                self.append(sample)
            }
            if let self {
                self.isRunning = false
                PersistenceManager.shared.flushPendingSamples()
            }
        }
    }

    func stop() {
        worker?.stop()
        worker = nil
        streamTask?.cancel()
        streamTask = nil
        isRunning = false
        PersistenceManager.shared.flushPendingSamples()
    }

    func clear() {
        samples.removeAll()
        statistics = .empty
        lastError = nil
        PersistenceManager.shared.deleteSamples(for: id)
    }

    private func append(_ sample: PingSample) {
        if let err = sample.errorMessage, !sample.isSuccess {
            lastError = err
        }
        samples.append(sample)
        if samples.count > maxInMemorySamples {
            samples.removeFirst(samples.count - maxInMemorySamples)
        }
        PersistenceManager.shared.enqueueSample(sample, for: id)
        statistics = PingStatistics.compute(from: samplesInSelectedWindow)
    }

    var samplesInSelectedWindow: [PingSample] {
        let cutoff = Date().addingTimeInterval(-selectedWindow.duration)
        return samples.filter { $0.timestamp >= cutoff }
    }

    func refreshWindowStatistics() {
        statistics = PingStatistics.compute(from: samplesInSelectedWindow)
    }
}

@MainActor
@Observable
final class AppState {
    var pingTargets: [PingTargetState] = []

    var tracerouteInput: String = "1.1.1.1"
    var tracerouteMaxHops: Int = 30
    var tracerouteFamily: IPFamily = .auto
    var currentTrace: TracerouteSession?
    var traceHistory: [TracerouteSession] = []

    private var tracerouteWorker: TracerouteWorker?
    private var traceTask: Task<Void, Never>?

    init() {
        let storedTargets = PersistenceManager.shared.loadTargets()
        if storedTargets.isEmpty {
            let defaults = [
                PingTargetState(name: "Cloudflare DNS", host: "1.1.1.1"),
                PingTargetState(name: "Google DNS", host: "8.8.8.8")
            ]
            defaults.forEach { PersistenceManager.shared.saveTarget($0) }
            self.pingTargets = defaults
        } else {
            self.pingTargets = storedTargets.map { stored in
                let recentSamples = PersistenceManager.shared.loadRecentSamples(for: stored.id)
                return PingTargetState(
                    id: stored.id,
                    name: stored.name,
                    host: stored.host,
                    intervalSeconds: stored.intervalSeconds,
                    highLatencyThresholdMs: stored.highLatencyThresholdMs,
                    familyPreference: IPFamily(rawValue: stored.familyRawValue) ?? .auto,
                    initialSamples: recentSamples
                )
            }
        }
        self.traceHistory = PersistenceManager.shared.loadTracerouteHistory()
    }

    func addPingTarget(name: String, host: String, interval: Double, thresholdMs: Double) {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty else { return }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = PingTargetState(
            name: cleanName.isEmpty ? cleanHost : cleanName,
            host: cleanHost,
            intervalSeconds: interval,
            highLatencyThresholdMs: thresholdMs
        )
        PersistenceManager.shared.saveTarget(target)
        pingTargets.append(target)
    }

    func removePingTarget(_ target: PingTargetState) {
        target.stop()
        PersistenceManager.shared.deleteTarget(id: target.id)
        pingTargets.removeAll { $0.id == target.id }
    }

    func startAllPings() {
        for target in pingTargets where !target.isRunning {
            target.start()
        }
    }

    func stopAllPings() {
        for target in pingTargets where target.isRunning {
            target.stop()
        }
    }

    func runTraceroute() {
        let target = tracerouteInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }

        stopTraceroute()

        let session = TracerouteSession(target: target, isRunning: true)
        currentTrace = session

        let worker = TracerouteWorker(
            host: target,
            maxHops: tracerouteMaxHops,
            familyPreference: tracerouteFamily
        )
        tracerouteWorker = worker

        let stream = worker.start()
        traceTask = Task { [weak self] in
            for await event in stream {
                guard let self, !Task.isCancelled else { break }
                switch event {
                case .resolved(let ip):
                    self.currentTrace = TracerouteSession(
                        id: session.id,
                        target: target,
                        resolvedIP: ip,
                        startedAt: session.startedAt,
                        hops: self.currentTrace?.hops ?? [],
                        isRunning: true
                    )
                case .hop(let hop):
                    guard var trace = self.currentTrace else { continue }
                    trace.hops.append(hop)
                    self.currentTrace = trace
                    if let ip = hop.ipAddress {
                        self.enrichHopGeo(sessionID: trace.id, hopID: hop.id, ip: ip)
                    }
                case .completed:
                    guard var trace = self.currentTrace else { continue }
                    trace.isRunning = false
                    trace.completedAt = Date()
                    self.currentTrace = trace
                    self.traceHistory.insert(trace, at: 0)
                    PersistenceManager.shared.saveTraceroute(trace)
                case .failed(let message):
                    guard var trace = self.currentTrace else { continue }
                    trace.isRunning = false
                    trace.completedAt = Date()
                    trace.errorMessage = message
                    self.currentTrace = trace
                }
            }
        }
    }

    private func enrichHopGeo(sessionID: UUID, hopID: UUID, ip: String) {
        Task { [weak self] in
            let geo = await GeoIPLookupService.shared.lookup(ip: ip)
            guard let self else { return }
            if var current = self.currentTrace, current.id == sessionID,
               let idx = current.hops.firstIndex(where: { $0.id == hopID }) {
                current.hops[idx].geoInfo = geo
                self.currentTrace = current
                if !current.isRunning {
                    PersistenceManager.shared.saveTraceroute(current)
                }
            }
            if let histIdx = self.traceHistory.firstIndex(where: { $0.id == sessionID }),
               let hopIdx = self.traceHistory[histIdx].hops.firstIndex(where: { $0.id == hopID }) {
                self.traceHistory[histIdx].hops[hopIdx].geoInfo = geo
                PersistenceManager.shared.saveTraceroute(self.traceHistory[histIdx])
            }
        }
    }

    func stopTraceroute() {
        tracerouteWorker?.stop()
        tracerouteWorker = nil
        traceTask?.cancel()
        traceTask = nil
        if var trace = currentTrace, trace.isRunning {
            trace.isRunning = false
            trace.completedAt = Date()
            currentTrace = trace
        }
    }

    func loadHistoricalTrace(_ session: TracerouteSession) {
        stopTraceroute()
        currentTrace = session
        tracerouteInput = session.target
    }
}
