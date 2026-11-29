import SwiftUI
import Charts
import UniformTypeIdentifiers

struct PingMonitorView: View {
    @Bindable var target: PingTargetState
    @State private var showAnomaliesOnly = false
    @State private var scaleToThreshold = false
    @State private var showingThresholdPopover = false
    @State private var hoveredPoint: PingChartPoint?

    private var windowSamples: [PingSample] {
        target.samplesInSelectedWindow
    }

    private var chartPoints: [PingChartPoint] {
        windowSamples.downsampledForChart(maxBuckets: 180)
    }

    private var yAxisUpperBound: Double {
        let maxData = chartPoints.compactMap { $0.maxRttMs ?? $0.avgRttMs }.max() ?? 25.0
        let autoBound = max(30.0, ceil(maxData * 1.35 / 10.0) * 10.0)
        if scaleToThreshold {
            return max(autoBound, target.highLatencyThresholdMs * 1.1)
        }
        return autoBound
    }

    private var logSamples: [PingSample] {
        let base = windowSamples.reversed()
        if showAnomaliesOnly {
            return Array(base.filter { !$0.isSuccess || ($0.rttMs ?? 0) > target.highLatencyThresholdMs }.prefix(500))
        }
        return Array(base.prefix(500))
    }

    var body: some View {
        VStack(spacing: 16) {
            headerBar
            statsStrip
            chartCard
            packetLogCard
                .frame(maxHeight: .infinity)
        }
        .padding(16)
        .frame(minWidth: 660, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .navigationTitle(target.name)
        .navigationSubtitle(target.name == target.host ? "" : target.host)
        .onChange(of: target.selectedWindow) { _, _ in
            target.refreshWindowStatistics()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Button {
                target.isRunning ? target.stop() : target.start()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: target.isRunning ? "stop.fill" : "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text(target.isRunning ? "Stop Ping" : "Start Ping")
                }
                .frame(minWidth: 88)
            }
            .buttonStyle(.borderedProminent)
            .tint(target.isRunning ? .red : .accentColor)

            Button("Clear") {
                target.clear()
            }
            .disabled(target.samples.isEmpty)

            Divider().frame(height: 20)

            HStack(spacing: 6) {
                Text("Interval")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Interval", selection: $target.intervalSeconds) {
                    Text("0.5s").tag(0.5)
                    Text("1s").tag(1.0)
                    Text("2s").tag(2.0)
                    Text("5s").tag(5.0)
                    Text("10s").tag(10.0)
                }
                .labelsHidden()
                .frame(width: 72)
                .disabled(target.isRunning)
            }

            Menu {
                Button("Export CSV…") {
                    let csv = ExportHelpers.pingSamplesToCSV(target: target.host, samples: windowSamples)
                    ExportHelpers.saveTextFile(
                        defaultName: "\(target.host)-ping.csv",
                        contentType: .commaSeparatedText,
                        content: csv
                    )
                }
                Button("Export JSON…") {
                    let json = ExportHelpers.pingSamplesToJSON(samples: windowSamples)
                    ExportHelpers.saveTextFile(
                        defaultName: "\(target.host)-ping.json",
                        contentType: .json,
                        content: json
                    )
                }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .disabled(windowSamples.isEmpty)

            Spacer()

            Picker("Window", selection: $target.selectedWindow) {
                ForEach(PingTimeWindow.allCases) { window in
                    Text(window.rawValue).tag(window)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
        }
    }

    private var statsStrip: some View {
        let stats = target.statistics
        return HStack(spacing: 12) {
            StatCard(title: "Current", value: formatMs(stats.currentMs), color: latencyColor(stats.currentMs))
            StatCard(title: "Min", value: formatMs(stats.minMs))
            StatCard(title: "Average", value: formatMs(stats.avgMs))
            StatCard(title: "Max", value: formatMs(stats.maxMs), color: latencyColor(stats.maxMs))
            StatCard(title: "Jitter", value: formatMs(stats.jitterMs))
            StatCard(
                title: "Packet Loss",
                value: String(format: "%.1f%% (%d/%d)", stats.lossPercentage, stats.lost, stats.sent),
                color: stats.lost > 0 ? .red : .green
            )
        }
    }

    private var chartCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Text("Latency Over Time (\(target.selectedWindow.rawValue))")
                        .font(.headline)

                    if let hovered = hoveredPoint {
                        HStack(spacing: 8) {
                            Text(hovered.timestamp.formatted(date: .omitted, time: .standard))
                                .foregroundStyle(.secondary)
                            if let avg = hovered.avgRttMs {
                                Text(String(format: "%.2f ms", avg))
                                    .bold()
                                    .foregroundStyle(avg > target.highLatencyThresholdMs ? .orange : .blue)
                            } else {
                                Text("Packet Loss")
                                    .bold()
                                    .foregroundStyle(.red)
                            }
                            if hovered.sampleCount > 1, let min = hovered.minRttMs, let max = hovered.maxRttMs {
                                Text(String(format: "(min %.1f / max %.1f)", min, max))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.caption.monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.12))
                        .clipShape(Capsule())
                    }

                    Spacer()

                    Toggle("Scale to Threshold", isOn: $scaleToThreshold)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)

                    Button {
                        showingThresholdPopover.toggle()
                    } label: {
                        Text("Threshold: \(Int(target.highLatencyThresholdMs)) ms")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showingThresholdPopover) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("High Latency Threshold (ms)")
                                .font(.caption.bold())
                            HStack {
                                TextField("ms", value: $target.highLatencyThresholdMs, format: .number)
                                    .frame(width: 80)
                                    .textFieldStyle(.roundedBorder)
                                Text("ms")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(12)
                    }
                }
                .frame(height: 24)

                if chartPoints.isEmpty {
                    ContentUnavailableView(
                        "No Ping Data Yet",
                        systemImage: "waveform.path.ecg",
                        description: Text("Click Start Ping to begin monitoring \(target.host).")
                    )
                    .frame(height: 220)
                } else {
                    Chart {
                        if target.highLatencyThresholdMs <= yAxisUpperBound {
                            RuleMark(y: .value("Threshold", target.highLatencyThresholdMs))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                                .foregroundStyle(.orange.opacity(0.75))
                        }

                        ForEach(chartPoints) { point in
                            if let avg = point.avgRttMs {
                                if point.sampleCount > 1, let minVal = point.minRttMs, let maxVal = point.maxRttMs {
                                    AreaMark(
                                        x: .value("Time", point.timestamp),
                                        yStart: .value("Min", minVal),
                                        yEnd: .value("Max", maxVal)
                                    )
                                    .foregroundStyle(.blue.opacity(0.15))
                                }

                                LineMark(
                                    x: .value("Time", point.timestamp),
                                    y: .value("RTT (ms)", avg)
                                )
                                .foregroundStyle(.blue)
                                .interpolationMethod(.monotone)

                                AreaMark(
                                    x: .value("Time", point.timestamp),
                                    y: .value("RTT (ms)", avg)
                                )
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [.blue.opacity(0.22), .blue.opacity(0.02)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .interpolationMethod(.monotone)
                            }

                            if point.hasLoss {
                                PointMark(
                                    x: .value("Time", point.timestamp),
                                    y: .value("Loss", 0)
                                )
                                .symbol(.cross)
                                .symbolSize(60)
                                .foregroundStyle(.red)
                            }
                        }

                        if let hovered = hoveredPoint {
                            RuleMark(x: .value("Hovered", hovered.timestamp))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                                .foregroundStyle(.secondary.opacity(0.6))
                        }
                    }
                    .chartYScale(domain: 0...yAxisUpperBound)
                    .chartYAxisLabel("ms")
                    .transaction { $0.animation = nil }
                    .chartPlotStyle { plotArea in
                        plotArea.clipped()
                    }
                    .chartOverlay { proxy in
                        GeometryReader { geo in
                            Rectangle()
                                .fill(.clear)
                                .contentShape(Rectangle())
                                .onContinuousHover { phase in
                                    switch phase {
                                    case .active(let location):
                                        if let plotFrame = proxy.plotFrame {
                                            let origin = geo[plotFrame].origin
                                            let xPos = location.x - origin.x
                                            if let date: Date = proxy.value(atX: xPos) {
                                                hoveredPoint = nearestPoint(to: date)
                                            }
                                        }
                                    case .ended:
                                        hoveredPoint = nil
                                    }
                                }
                        }
                    }
                    .frame(height: 220)
                }
            }
            .padding(6)
        }
    }

    private var packetLogCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Packet Log")
                        .font(.headline)
                    Text("(\(windowSamples.count) samples)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Toggle("Drops & Spikes Only", isOn: $showAnomaliesOnly)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                if logSamples.isEmpty {
                    Text(showAnomaliesOnly ? "No packet drops or latency spikes recorded." : "Waiting for packets...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
                } else {
                    List(logSamples) { sample in
                        HStack(spacing: 12) {
                            Image(systemName: sample.isSuccess ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                .foregroundStyle(statusColor(for: sample))

                            Text(sample.timestamp.formatted(date: .omitted, time: .standard))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)

                            Text("seq=\(sample.sequence)")
                                .font(.caption.monospaced())
                                .frame(width: 72, alignment: .leading)

                            if let ttl = sample.ttl {
                                Text("ttl=\(ttl)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 56, alignment: .leading)
                            }

                            if let rtt = sample.rttMs, sample.isSuccess {
                                Text(String(format: "%.2f ms", rtt))
                                    .font(.caption.monospacedDigit())
                                    .fontWeight(rtt > target.highLatencyThresholdMs ? .bold : .regular)
                                    .foregroundStyle(rtt > target.highLatencyThresholdMs ? .orange : .primary)
                            } else {
                                Text(sample.errorMessage ?? "Request timeout")
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }

                            Spacer()

                            Text(statusBadgeText(for: sample))
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(statusColor(for: sample).opacity(0.15))
                                .foregroundStyle(statusColor(for: sample))
                                .clipShape(Capsule())
                        }
                    }
                    .listStyle(.plain)
                    .frame(minHeight: 160)
                }
            }
            .padding(6)
        }
    }

    private func nearestPoint(to date: Date) -> PingChartPoint? {
        chartPoints.min {
            abs($0.timestamp.timeIntervalSince(date)) < abs($1.timestamp.timeIntervalSince(date))
        }
    }

    private func formatMs(_ val: Double?) -> String {
        guard let val else { return "—" }
        return String(format: "%.1f ms", val)
    }

    private func latencyColor(_ val: Double?) -> Color {
        guard let val else { return .primary }
        if val > target.highLatencyThresholdMs { return .orange }
        return .green
    }

    private func statusColor(for sample: PingSample) -> Color {
        guard sample.isSuccess else { return .red }
        if let rtt = sample.rttMs, rtt > target.highLatencyThresholdMs { return .orange }
        return .green
    }

    private func statusBadgeText(for sample: PingSample) -> String {
        guard sample.isSuccess else { return "TIMEOUT" }
        if let rtt = sample.rttMs, rtt > target.highLatencyThresholdMs { return "SPIKE" }
        return "OK"
    }
}

private struct StatCard: View {
    let title: String
    let value: String
    var color: Color = .primary

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.title3.monospacedDigit().bold())
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
