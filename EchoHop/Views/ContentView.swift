import SwiftUI

enum SidebarItem: Hashable {
    case pingTarget(UUID)
    case traceroute
}

struct ContentView: View {
    @Environment(\.openURL) private var openURL
    @Bindable var appState: AppState
    @Bindable var updateChecker: UpdateChecker
    @AppStorage("appearanceMode") private var appearanceModeRaw: String = AppearanceMode.system.rawValue
    @State private var selection: SidebarItem? = .traceroute
    @State private var showingAddTarget = false

    private static let buyMeACoffeeURL = URL(string: "https://buymeacoffee.com/thomasjohnston")!

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("Ping Monitors") {
                    ForEach(appState.pingTargets) { target in
                        NavigationLink(value: SidebarItem.pingTarget(target.id)) {
                            PingSidebarRow(target: target)
                        }
                        .contextMenu {
                            Button(target.isRunning ? "Stop" : "Start") {
                                target.isRunning ? target.stop() : target.start()
                            }
                            Divider()
                            Button("Remove", role: .destructive) {
                                if selection == .pingTarget(target.id) {
                                    selection = .traceroute
                                }
                                appState.removePingTarget(target)
                            }
                        }
                    }
                }

                Section("Diagnostics") {
                    NavigationLink(value: SidebarItem.traceroute) {
                        HStack(spacing: 10) {
                            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(TelemetryTheme.brandGradient)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Visual Traceroute")
                                    .font(.subheadline.weight(.semibold))
                                Text("Hop path & GeoIP map")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 245, ideal: 270)
            .toolbar {
                ToolbarItemGroup {
                    Button {
                        showingAddTarget = true
                    } label: {
                        Label("Add Target", systemImage: "plus")
                    }
                    .help("Add a new ping target")

                    Button {
                        let anyRunning = appState.pingTargets.contains(where: \.isRunning)
                        anyRunning ? appState.stopAllPings() : appState.startAllPings()
                    } label: {
                        let anyRunning = appState.pingTargets.contains(where: \.isRunning)
                        Label(
                            anyRunning ? "Stop All" : "Start All",
                            systemImage: anyRunning ? "stop.circle" : "play.circle"
                        )
                    }
                    .help("Start or stop all ping monitors")
                }
            }
        } detail: {
            Group {
                switch selection {
                case .pingTarget(let id):
                    if let target = appState.pingTargets.first(where: { $0.id == id }) {
                        PingMonitorView(target: target)
                    } else {
                        ContentUnavailableView("Target Not Found", systemImage: "network.slash")
                    }
                case .traceroute, .none:
                    TracerouteView(appState: appState)
                }
            }
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button {
                        updateChecker.presentAndCheck()
                    } label: {
                        Image(systemName: "arrow.down.circle")
                    }
                    .help("Check for Updates")
                    .accessibilityLabel("Check for Updates")
                }

                ToolbarItem(placement: .automatic) {
                    Button {
                        openURL(Self.buyMeACoffeeURL)
                    } label: {
                        Image(systemName: "cup.and.saucer.fill")
                            .foregroundStyle(TelemetryTheme.amber)
                    }
                    .help("Buy me a coffee")
                    .accessibilityLabel("Buy me a coffee")
                }

                ToolbarItem(placement: .automatic) {
                    Picker("Appearance", selection: $appearanceModeRaw) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Label(mode.label, systemImage: mode.systemImage)
                                .tag(mode.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .help("Switch between System, Light, and Dark appearance")
                }
            }
        }
        .onAppear {
            if let first = appState.pingTargets.first {
                selection = .pingTarget(first.id)
            }
        }
        .sheet(isPresented: $showingAddTarget) {
            AddPingTargetSheet { name, host, interval, threshold in
                appState.addPingTarget(name: name, host: host, interval: interval, thresholdMs: threshold)
                if let newest = appState.pingTargets.last {
                    selection = .pingTarget(newest.id)
                    newest.start()
                }
            }
        }
        .sheet(isPresented: $updateChecker.isSheetPresented) {
            UpdateSheetView(updater: updateChecker)
        }
    }
}

private struct PingSidebarRow: View {
    let target: PingTargetState
    @State private var isHovering = false

    private var recentRTTs: [Double] {
        target.samples.suffix(24).compactMap { $0.isSuccess ? $0.rttMs : nil }
    }

    var body: some View {
        HStack(spacing: 8) {
            PulseDot(color: statusColor, isActive: target.isRunning)

            VStack(alignment: .leading, spacing: 2) {
                Text(target.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if target.name != target.host {
                    Text(target.host)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            if isHovering {
                Button {
                    target.isRunning ? target.stop() : target.start()
                } label: {
                    Image(systemName: target.isRunning ? "stop.circle.fill" : "play.circle.fill")
                        .foregroundStyle(target.isRunning ? TelemetryTheme.coral : TelemetryTheme.cyan)
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .help(target.isRunning ? "Stop Ping" : "Start Ping")
            } else {
                HStack(spacing: 8) {
                    if recentRTTs.count >= 2 {
                        MiniSparkline(values: recentRTTs, color: statusColor)
                            .frame(width: 36, height: 16)
                    }

                    VStack(alignment: .trailing, spacing: 1) {
                        if let ms = target.statistics.currentMs {
                            Text(String(format: "%.1f ms", ms))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(statusColor)
                        } else if target.isRunning {
                            Text("—")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if target.statistics.sent > 0 {
                            Text(String(format: "%.0f%% loss", target.statistics.lossPercentage))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(target.statistics.lossPercentage > 0 ? TelemetryTheme.coral : .secondary)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .onHover { hovering in
            isHovering = hovering
        }
    }

    private var statusColor: Color {
        guard target.isRunning else { return .secondary.opacity(0.45) }
        guard let last = target.samples.last else { return TelemetryTheme.amber }
        if !last.isSuccess { return TelemetryTheme.coral }
        if let ms = last.rttMs, ms > target.highLatencyThresholdMs { return TelemetryTheme.amber }
        return TelemetryTheme.emerald
    }
}

private struct AddPingTargetSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var host = ""
    @State private var interval: Double = 1.0
    @State private var thresholdMs: Double = 100.0

    let onAdd: (String, String, Double, Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.path.ecg")
                    .font(.title2)
                    .foregroundStyle(TelemetryTheme.brandGradient)
                Text("Add Ping Target")
                    .font(.title2.bold())
            }

            Form {
                TextField("Display Name (optional)", text: $name)
                TextField("IP Address or Hostname", text: $host)
                Picker("Interval", selection: $interval) {
                    Text("0.5s").tag(0.5)
                    Text("1s").tag(1.0)
                    Text("2s").tag(2.0)
                    Text("5s").tag(5.0)
                    Text("10s").tag(10.0)
                }
                HStack {
                    Text("High Latency Threshold")
                    Spacer()
                    TextField("ms", value: $thresholdMs, format: .number)
                        .frame(width: 80)
                        .multilineTextAlignment(.trailing)
                    Text("ms")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add & Start") {
                    onAdd(name, host, interval, thresholdMs)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
