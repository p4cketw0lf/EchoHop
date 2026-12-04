import SwiftUI
import Charts
import UniformTypeIdentifiers

struct PingMonitorView: View {
    @Environment(\.colorScheme) private var colorScheme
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
        ZStack {
            TelemetryTheme.canvasBackground(colorScheme)
                .ignoresSafeArea()

            VStack(spacing: 14) {
                headerBar
                statsStrip
                chartCard
                packetLogCard
                    .frame(maxHeight: .infinity)
            }
            .padding(16)
            .frame(minWidth: 680, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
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
                        .font(.system(size: 11, weight: .bold))
                    Text(target.isRunning ? "Stop Ping" : "Start Ping")
                        .fontWeight(.semibold)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(minWidth: 102)
                .background(
                    Group {
                        if target.isRunning {
                            TelemetryTheme.coral
                        } else {
                            TelemetryTheme.brandGradient
                        }
                    }
                )
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(
                    color: (target.isRunning ? TelemetryTheme.coral : TelemetryTheme.cyan).opacity(0.35),
                    radius: 6,
                    y: 2
                )
            }
            .buttonStyle(.plain)

            Button {
                target.clear()
            } label: {
                Text("Clear")
                    .font(.subheadline)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.bordered)
            .disabled(target.samples.isEmpty)

            Divider().frame(height: 18)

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
        let health = TelemetryTheme.healthLabel(
            currentMs: stats.currentMs,
            lossPct: stats.lossPercentage,
            threshold: target.highLatencyThresholdMs
        )

        return HStack(spacing: 12) {
            // Hero Current Latency Card
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    PulseDot(color: target.isRunning ? health.1 : .secondary.opacity(0.45), isActive: target.isRunning)
                    Text("CURRENT")
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(health.0)
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.6)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(health.1.opacity(0.18))
                        .foregroundStyle(health.1)
                        .clipShape(Capsule())
                }

                Text(formatMs(stats.currentMs))
                    .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(stats.currentMs == nil ? .secondary : health.1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(minWidth: 165, maxWidth: 210, alignment: .leading)
            .telemetryCard(
                cornerRadius: 12,
                padding: 12,
                accentBorder: target.isRunning ? health.1.opacity(0.4) : nil
            )

            // Secondary telemetry cards
            MetricCard(title: "MIN", icon: "arrow.down.to.line", value: formatMs(stats.minMs), accent: TelemetryTheme.cyan)
            MetricCard(title: "AVERAGE", icon: "chart.line.flattrend.xyaxis", value: formatMs(stats.avgMs), accent: TelemetryTheme.emerald)
            MetricCard(
                title: "MAX",
                icon: "arrow.up.to.line",
                value: formatMs(stats.maxMs),
                accent: TelemetryTheme.latencyColor(stats.maxMs, threshold: target.highLatencyThresholdMs)
            )
            MetricCard(title: "JITTER", icon: "waveform.path", value: formatMs(stats.jitterMs), accent: TelemetryTheme.amber)
            MetricCard(
                title: "PACKET LOSS",
                icon: stats.lost > 0 ? "exclamationmark.triangle.fill" : "checkmark.shield.fill",
                value: String(format: "%.1f%%", stats.lossPercentage),
                subtitle: "\(stats.lost)/\(stats.sent) lost",
                accent: stats.lost > 0 ? TelemetryTheme.coral : TelemetryTheme.emerald
            )
        }
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .foregroundStyle(TelemetryTheme.brandGradient)
                    Text("Latency Telemetry")
                        .font(.headline)
                    Text(target.selectedWindow.rawValue)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(TelemetryTheme.cyan.opacity(0.15))
                        .foregroundStyle(TelemetryTheme.cyan)
                        .clipShape(Capsule())
                }

                Spacer()

                Toggle("Scale to Threshold", isOn: $scaleToThreshold)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)

                Button {
                    showingThresholdPopover.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(TelemetryTheme.amber)
                            .frame(width: 6, height: 6)
                        Text("Threshold: \(Int(target.highLatencyThresholdMs)) ms")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(TelemetryTheme.cardElevatedFill(colorScheme))
                    .clipShape(Capsule())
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
                VStack(spacing: 8) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 30))
                        .foregroundStyle(TelemetryTheme.brandGradient.opacity(0.75))
                    Text("No Telemetry Data Yet")
                        .font(.subheadline.weight(.semibold))
                    Text("Click Start Ping to stream live latency from \(target.host).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 220, maxHeight: 220)
            } else {
                ZStack(alignment: .topLeading) {
                    Chart {
                        if target.highLatencyThresholdMs <= yAxisUpperBound {
                            RuleMark(y: .value("Threshold", target.highLatencyThresholdMs))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                                .foregroundStyle(TelemetryTheme.amber.opacity(0.75))
                        }

                        ForEach(chartPoints) { point in
                            if let avg = point.avgRttMs {
                                if point.sampleCount > 1, let minVal = point.minRttMs, let maxVal = point.maxRttMs {
                                    AreaMark(
                                        x: .value("Time", point.timestamp),
                                        yStart: .value("Min", minVal),
                                        yEnd: .value("Max", maxVal)
                                    )
                                    .foregroundStyle(TelemetryTheme.cyan.opacity(0.14))
                                }

                                LineMark(
                                    x: .value("Time", point.timestamp),
                                    y: .value("RTT (ms)", avg)
                                )
                                .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                                .foregroundStyle(TelemetryTheme.brandGradient)
                                .interpolationMethod(.monotone)

                                AreaMark(
                                    x: .value("Time", point.timestamp),
                                    y: .value("RTT (ms)", avg)
                                )
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [
                                            TelemetryTheme.cyan.opacity(0.28),
                                            TelemetryTheme.emerald.opacity(0.08),
                                            .clear
                                        ],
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
                                .symbolSize(70)
                                .foregroundStyle(TelemetryTheme.coral)
                            }
                        }

                        if let hovered = hoveredPoint {
                            RuleMark(x: .value("Hovered", hovered.timestamp))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                .foregroundStyle(TelemetryTheme.cyan.opacity(0.7))

                            if let avg = hovered.avgRttMs {
                                PointMark(
                                    x: .value("Hovered", hovered.timestamp),
                                    y: .value("RTT", avg)
                                )
                                .symbolSize(55)
                                .foregroundStyle(TelemetryTheme.emerald)
                            }
                        }
                    }
                    .chartYScale(domain: 0...yAxisUpperBound)
                    .chartYAxis {
                        AxisMarks(position: .trailing) { _ in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
                                .foregroundStyle(TelemetryTheme.subtleDivider(colorScheme))
                            AxisValueLabel()
                                .font(.caption2.monospacedDigit())
                        }
                    }
                    .chartXAxis {
                        AxisMarks { _ in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                                .foregroundStyle(TelemetryTheme.subtleDivider(colorScheme))
                            AxisValueLabel()
                                .font(.caption2.monospacedDigit())
                        }
                    }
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

                    // Floating glass HUD tooltip on hover
                    if let hovered = hoveredPoint {
                        HStack(spacing: 10) {
                            Text(hovered.timestamp.formatted(date: .omitted, time: .standard))
                                .foregroundStyle(.secondary)
                            if let avg = hovered.avgRttMs {
                                Text(String(format: "%.2f ms", avg))
                                    .bold()
                                    .foregroundStyle(avg > target.highLatencyThresholdMs ? TelemetryTheme.amber : TelemetryTheme.emerald)
                            } else {
                                Text("PACKET LOSS")
                                    .bold()
                                    .foregroundStyle(TelemetryTheme.coral)
                            }
                            if hovered.sampleCount > 1, let min = hovered.minRttMs, let max = hovered.maxRttMs {
                                Text(String(format: "min %.1f · max %.1f", min, max))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.caption.monospacedDigit())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial)
                        .overlay(
                            Capsule().strokeBorder(TelemetryTheme.cyan.opacity(0.35), lineWidth: 1)
                        )
                        .clipShape(Capsule())
                        .padding(6)
                        .allowsHitTesting(false)
                    }
                }
            }
        }
        .telemetryCard()
    }

    private var packetLogCard: some View {
        let maxBarMs = max(target.highLatencyThresholdMs, target.statistics.maxMs ?? 50.0)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "list.bullet.rectangle.portrait")
                    .foregroundStyle(TelemetryTheme.cyan)
                Text("Packet Log")
                    .font(.headline)
                Text("\(windowSamples.count) samples")
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(TelemetryTheme.cardElevatedFill(colorScheme))
                    .foregroundStyle(.secondary)
                    .clipShape(Capsule())
                Spacer()
                Toggle("Drops & Spikes Only", isOn: $showAnomaliesOnly)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            if logSamples.isEmpty {
                Text(showAnomaliesOnly ? "No packet drops or latency spikes recorded." : "Waiting for packets...")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(logSamples) { sample in
                            PacketLogRow(
                                sample: sample,
                                thresholdMs: target.highLatencyThresholdMs,
                                maxBarMs: maxBarMs
                            )
                        }
                    }
                }
                .frame(minHeight: 150)
            }
        }
        .telemetryCard()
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
}

private struct MetricCard: View {
    let title: String
    let icon: String
    let value: String
    var subtitle: String? = nil
    var accent: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(accent.opacity(0.85))
                Text(title)
                    .font(.caption2.weight(.bold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Text(value)
                .font(.title3.monospacedDigit().bold())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            if let subtitle {
                Text(subtitle)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .telemetryCard(cornerRadius: 12, padding: 12)
    }
}

private struct PacketLogRow: View {
    @Environment(\.colorScheme) private var colorScheme
    let sample: PingSample
    let thresholdMs: Double
    let maxBarMs: Double

    private var statusColor: Color {
        guard sample.isSuccess else { return TelemetryTheme.coral }
        if let rtt = sample.rttMs, rtt > thresholdMs { return TelemetryTheme.amber }
        return TelemetryTheme.emerald
    }

    private var badgeText: String {
        guard sample.isSuccess else { return "TIMEOUT" }
        if let rtt = sample.rttMs, rtt > thresholdMs { return "SPIKE" }
        return "OK"
    }

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(statusColor)
                .frame(width: 7, height: 7)

            Text(sample.timestamp.formatted(date: .omitted, time: .standard))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 78, alignment: .leading)

            Text("seq=\(sample.sequence)")
                .font(.caption.monospaced())
                .frame(width: 68, alignment: .leading)

            if let ttl = sample.ttl {
                Text("ttl=\(ttl)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .leading)
            }

            if let rtt = sample.rttMs, sample.isSuccess {
                Text(String(format: "%.2f ms", rtt))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(rtt > thresholdMs ? TelemetryTheme.amber : .primary)
                    .frame(width: 74, alignment: .trailing)

                GeometryReader { geo in
                    let ratio = min(1.0, max(0.04, rtt / max(1, maxBarMs)))
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(TelemetryTheme.subtleDivider(colorScheme))
                            .frame(height: 5)
                        Capsule()
                            .fill(statusColor.opacity(0.85))
                            .frame(width: geo.size.width * ratio, height: 5)
                    }
                    .frame(maxHeight: .infinity, alignment: .center)
                }
                .frame(maxWidth: 140, maxHeight: 14)
            } else {
                Text(sample.errorMessage ?? "Request timeout")
                    .font(.caption)
                    .foregroundStyle(TelemetryTheme.coral)
            }

            Spacer()

            Text(badgeText)
                .font(.system(size: 9, weight: .bold))
                .tracking(0.5)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(statusColor.opacity(0.15))
                .foregroundStyle(statusColor)
                .clipShape(Capsule())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(TelemetryTheme.cardElevatedFill(colorScheme).opacity(0.75))
        )
    }
}
