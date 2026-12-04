import SwiftUI
import MapKit
import UniformTypeIdentifiers

enum TracerouteViewMode: String, CaseIterable, Identifiable {
    case split = "Split"
    case list = "List"
    case map = "Map"

    var id: String { rawValue }
}

struct TracerouteView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var appState: AppState
    @State private var viewMode: TracerouteViewMode = .split
    @State private var selectedHopID: UUID?
    @State private var cameraPosition: MapCameraPosition = .automatic

    var body: some View {
        ZStack {
            TelemetryTheme.canvasBackground(colorScheme)
                .ignoresSafeArea()

            HSplitView {
                mainTracePane
                    .frame(minWidth: 560)

                historyPane
                    .frame(minWidth: 215, idealWidth: 245, maxWidth: 300)
            }
            .padding(16)
        }
        .navigationTitle("Visual Traceroute")
    }

    private var mainTracePane: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Command bar
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Enter IP address or hostname (e.g., 1.1.1.1 or apple.com)", text: $appState.tracerouteInput)
                        .textFieldStyle(.plain)
                        .onSubmit {
                            selectedHopID = nil
                            appState.runTraceroute()
                        }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(TelemetryTheme.cardElevatedFill(colorScheme))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(TelemetryTheme.cardBorder(colorScheme), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                Picker("IP", selection: $appState.tracerouteFamily) {
                    ForEach(IPFamily.allCases) { family in
                        Text(family.rawValue).tag(family)
                    }
                }
                .labelsHidden()
                .frame(width: 78)

                Stepper("Max: \(appState.tracerouteMaxHops)", value: $appState.tracerouteMaxHops, in: 5...64)
                    .font(.caption.monospacedDigit())
                    .frame(width: 118)

                if appState.currentTrace?.isRunning == true {
                    Button {
                        appState.stopTraceroute()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text("Stop")
                                .fontWeight(.semibold)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(TelemetryTheme.coral)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        selectedHopID = nil
                        appState.runTraceroute()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                                .font(.system(size: 11, weight: .bold))
                            Text("Trace")
                                .fontWeight(.semibold)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(TelemetryTheme.brandGradient)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .shadow(color: TelemetryTheme.cyan.opacity(0.32), radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                    .disabled(appState.tracerouteInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .telemetryCard(cornerRadius: 12, padding: 10)

            if let trace = appState.currentTrace {
                HStack(spacing: 10) {
                    if trace.isRunning {
                        PulseDot(color: TelemetryTheme.cyan, isActive: true)
                    } else {
                        Image(systemName: trace.errorMessage == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(trace.errorMessage == nil ? TelemetryTheme.emerald : TelemetryTheme.coral)
                    }

                    Text(trace.target)
                        .font(.headline)

                    if !trace.resolvedIP.isEmpty && trace.resolvedIP != trace.target {
                        Text(trace.resolvedIP)
                            .font(.caption.monospaced())
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(TelemetryTheme.cardElevatedFill(colorScheme))
                            .foregroundStyle(.secondary)
                            .clipShape(Capsule())
                    }

                    Text("\(trace.hops.count) hops")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(TelemetryTheme.cyan.opacity(0.14))
                        .foregroundStyle(TelemetryTheme.cyan)
                        .clipShape(Capsule())

                    Spacer()

                    Picker("View", selection: $viewMode) {
                        ForEach(TracerouteViewMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()

                    Menu {
                        Button("Export CSV…") {
                            let csv = ExportHelpers.tracerouteToCSV(session: trace)
                            ExportHelpers.saveTextFile(
                                defaultName: "\(trace.target)-traceroute.csv",
                                contentType: .commaSeparatedText,
                                content: csv
                            )
                        }
                        Button("Export JSON…") {
                            let json = ExportHelpers.tracerouteToJSON(session: trace)
                            ExportHelpers.saveTextFile(
                                defaultName: "\(trace.target)-traceroute.json",
                                contentType: .json,
                                content: json
                            )
                        }
                    } label: {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                    .disabled(trace.hops.isEmpty)
                }

                if let error = trace.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(TelemetryTheme.coral)
                }

                Group {
                    switch viewMode {
                    case .split:
                        VSplitView {
                            hopMapView(hops: trace.hops)
                                .frame(minHeight: 220, idealHeight: 270)
                            hopTimelineView(hops: trace.hops)
                                .frame(minHeight: 210)
                        }
                    case .list:
                        hopTimelineView(hops: trace.hops)
                    case .map:
                        hopMapView(hops: trace.hops)
                    }
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.system(size: 40))
                        .foregroundStyle(TelemetryTheme.brandGradient)
                    Text("Ready to Trace")
                        .font(.title3.bold())
                    Text("Enter an IP address or hostname above to map every hop, TTL, ISP/ASN, and geographic route.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .telemetryCard()
            }
        }
        .padding(.trailing, 10)
    }

    private func hopTimelineView(hops: [TracerouteHop]) -> some View {
        let maxRtt = maxRTT(in: hops)

        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(hops.enumerated()), id: \.element.id) { index, hop in
                    TracerouteTimelineRow(
                        hop: hop,
                        isFirst: index == 0,
                        isLast: index == hops.count - 1,
                        isSelected: selectedHopID == hop.id,
                        maxRTTInTrace: maxRtt
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedHopID = hop.id
                        if let coord = hop.geoInfo?.coordinate {
                            withAnimation {
                                cameraPosition = .region(
                                    MKCoordinateRegion(
                                        center: coord,
                                        span: MKCoordinateSpan(latitudeDelta: 8, longitudeDelta: 8)
                                    )
                                )
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 6)
        }
        .telemetryCard(cornerRadius: 12, padding: 8)
    }

    private func hopMapView(hops: [TracerouteHop]) -> some View {
        let geoHops = hops.compactMap { hop -> (TracerouteHop, CLLocationCoordinate2D)? in
            guard let coord = hop.geoInfo?.coordinate else { return nil }
            return (hop, coord)
        }
        let coordinates = geoHops.map(\.1)
        let selectedHop = hops.first { $0.id == selectedHopID }

        return ZStack {
            Map(position: $cameraPosition, selection: $selectedHopID) {
                if coordinates.count >= 2 {
                    MapPolyline(coordinates: coordinates)
                        .stroke(TelemetryTheme.cyan.opacity(0.85), lineWidth: 2.5)
                }

                ForEach(geoHops, id: \.0.id) { hop, coord in
                    Annotation(
                        "#\(hop.hopNumber) \(hop.geoInfo?.city ?? hop.ipAddress ?? "")",
                        coordinate: coord
                    ) {
                        ZStack {
                            if hop.reachedDestination || selectedHopID == hop.id {
                                Circle()
                                    .fill(pinColor(for: hop).opacity(0.32))
                                    .frame(width: 34, height: 34)
                            }
                            Circle()
                                .fill(pinColor(for: hop))
                                .frame(width: selectedHopID == hop.id ? 26 : 22, height: selectedHopID == hop.id ? 26 : 22)
                                .overlay(
                                    Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.5)
                                )
                                .shadow(color: pinColor(for: hop).opacity(0.6), radius: 4)
                            Text("\(hop.hopNumber)")
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                        }
                    }
                    .tag(hop.id)
                }
            }
            .mapStyle(.standard(elevation: .realistic))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(TelemetryTheme.cardBorder(colorScheme), lineWidth: 1)
            )
            .onChange(of: geoHops.count) { _, _ in
                if selectedHopID == nil, !coordinates.isEmpty {
                    fitRoute(coordinates: coordinates)
                }
            }

            // Floating Map HUD Controls
            VStack {
                HStack {
                    Spacer()
                    if !coordinates.isEmpty {
                        Button {
                            selectedHopID = nil
                            fitRoute(coordinates: coordinates)
                        } label: {
                            Label("Fit Route", systemImage: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.ultraThinMaterial)
                                .overlay(
                                    Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                                )
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer()

                if let selectedHop {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("HOP \(selectedHop.hopNumber)")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(pinColor(for: selectedHop).opacity(0.22))
                                    .foregroundStyle(pinColor(for: selectedHop))
                                    .clipShape(Capsule())
                                Text(selectedHop.ipAddress ?? "Timeout")
                                    .font(.caption.monospaced().bold())
                                if let avg = selectedHop.averageRTTMs {
                                    Text(String(format: "%.1f ms", avg))
                                        .font(.caption.monospacedDigit().bold())
                                        .foregroundStyle(TelemetryTheme.emerald)
                                }
                            }
                            if let geo = selectedHop.geoInfo {
                                Text([geo.shortLocation, geo.isp, geo.asn].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(TelemetryTheme.cyan.opacity(0.35), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        Spacer()
                    }
                }
            }
            .padding(10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func fitRoute(coordinates: [CLLocationCoordinate2D]) {
        guard !coordinates.isEmpty else { return }
        if coordinates.count == 1, let only = coordinates.first {
            withAnimation {
                cameraPosition = .region(
                    MKCoordinateRegion(
                        center: only,
                        span: MKCoordinateSpan(latitudeDelta: 12, longitudeDelta: 12)
                    )
                )
            }
            return
        }

        var mapRect = MKMapRect.null
        for coord in coordinates {
            let point = MKMapPoint(coord)
            let pointRect = MKMapRect(x: point.x, y: point.y, width: 1, height: 1)
            mapRect = mapRect.union(pointRect)
        }
        let padded = mapRect.insetBy(
            dx: -max(mapRect.size.width * 0.18, 50_000),
            dy: -max(mapRect.size.height * 0.22, 50_000)
        )
        withAnimation {
            cameraPosition = .rect(padded)
        }
    }

    private var historyPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(TelemetryTheme.cyan)
                Text("Trace History")
                    .font(.headline)
            }

            if appState.traceHistory.isEmpty {
                Text("Completed traceroutes appear here for one-click inspection.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(appState.traceHistory) { session in
                            let isCurrent = appState.currentTrace?.id == session.id
                            Button {
                                selectedHopID = nil
                                cameraPosition = .automatic
                                appState.loadHistoricalTrace(session)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(session.target)
                                            .font(.subheadline.weight(.semibold))
                                            .lineLimit(1)
                                        Spacer()
                                        Text("\(session.hops.count) hops")
                                            .font(.caption2.monospacedDigit())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(TelemetryTheme.cyan.opacity(0.14))
                                            .foregroundStyle(TelemetryTheme.cyan)
                                            .clipShape(Capsule())
                                    }
                                    Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(TelemetryTheme.cardElevatedFill(colorScheme))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(
                                            isCurrent ? TelemetryTheme.cyan.opacity(0.55) : TelemetryTheme.cardBorder(colorScheme),
                                            lineWidth: 1
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .telemetryCard(cornerRadius: 12, padding: 12)
        .padding(.leading, 8)
    }

    private func maxRTT(in hops: [TracerouteHop]) -> Double {
        max(10.0, hops.compactMap(\.averageRTTMs).max() ?? 100.0)
    }

    private func pinColor(for hop: TracerouteHop) -> Color {
        if hop.reachedDestination { return TelemetryTheme.emerald }
        if selectedHopID == hop.id { return TelemetryTheme.amber }
        return TelemetryTheme.cyan
    }
}

private struct TracerouteTimelineRow: View {
    @Environment(\.colorScheme) private var colorScheme
    let hop: TracerouteHop
    let isFirst: Bool
    let isLast: Bool
    let isSelected: Bool
    let maxRTTInTrace: Double

    private var nodeColor: Color {
        if hop.reachedDestination { return TelemetryTheme.emerald }
        if hop.allTimedOut { return .secondary.opacity(0.45) }
        return TelemetryTheme.cyan
    }

    var body: some View {
        HStack(spacing: 12) {
            // Vertical connected route spine
            ZStack {
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(isFirst ? Color.clear : TelemetryTheme.cyan.opacity(0.35))
                        .frame(width: 2)
                    Rectangle()
                        .fill(isLast ? Color.clear : TelemetryTheme.cyan.opacity(0.35))
                        .frame(width: 2)
                }

                ZStack {
                    if hop.reachedDestination {
                        Circle()
                            .fill(TelemetryTheme.emerald.opacity(0.25))
                            .frame(width: 30, height: 30)
                    }
                    Circle()
                        .fill(nodeColor)
                        .frame(width: 22, height: 22)
                        .shadow(color: nodeColor.opacity(0.45), radius: 3)
                    Text("\(hop.hopNumber)")
                        .font(.caption2.monospacedDigit().bold())
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 32)

            // Hop content card
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    if let ip = hop.ipAddress {
                        HStack(spacing: 6) {
                            Text(ip)
                                .font(.callout.monospaced())
                                .fontWeight(hop.reachedDestination ? .bold : .semibold)

                            Text("TTL \(hop.ttl)")
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(TelemetryTheme.subtleDivider(colorScheme))
                                .foregroundStyle(.secondary)
                                .clipShape(Capsule())

                            if let asn = hop.geoInfo?.asn {
                                Text(asn)
                                    .font(.caption2.monospaced().weight(.medium))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(TelemetryTheme.cyan.opacity(0.14))
                                    .foregroundStyle(TelemetryTheme.cyan)
                                    .clipShape(Capsule())
                            }

                            if hop.reachedDestination {
                                Text("DESTINATION")
                                    .font(.system(size: 9, weight: .bold))
                                    .tracking(0.5)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(TelemetryTheme.emerald.opacity(0.18))
                                    .foregroundStyle(TelemetryTheme.emerald)
                                    .clipShape(Capsule())
                            }
                        }

                        if let host = hop.hostname {
                            Text(host)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        if let geo = hop.geoInfo {
                            let ispText = [geo.shortLocation, geo.isp].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                            if !ispText.isEmpty {
                                Text(ispText)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    } else {
                        HStack(spacing: 6) {
                            Text("* * *")
                                .font(.callout.monospaced().bold())
                                .foregroundStyle(.secondary)
                            Text("Request timed out (TTL \(hop.ttl))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(minWidth: 220, alignment: .leading)

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    if let avg = hop.averageRTTMs {
                        HStack(spacing: 8) {
                            GeometryReader { geo in
                                let ratio = min(1.0, max(0.06, avg / maxRTTInTrace))
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(TelemetryTheme.subtleDivider(colorScheme))
                                        .frame(height: 6)
                                    Capsule()
                                        .fill(barColor(avg))
                                        .frame(width: geo.size.width * ratio, height: 6)
                                }
                                .frame(maxHeight: .infinity, alignment: .center)
                            }
                            .frame(width: 96, height: 10)

                            Text(String(format: "%.1f ms", avg))
                                .font(.caption.monospacedDigit().bold())
                                .foregroundStyle(barColor(avg))
                                .frame(width: 60, alignment: .trailing)
                        }
                    }

                    HStack(spacing: 6) {
                        ForEach(Array(hop.probeRTTsMs.enumerated()), id: \.offset) { _, probe in
                            if let ms = probe {
                                Text(String(format: "%.1f", ms))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("*")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(TelemetryTheme.coral)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(TelemetryTheme.cardElevatedFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isSelected ? TelemetryTheme.cyan.opacity(0.6) : TelemetryTheme.cardBorder(colorScheme),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            )
            .padding(.vertical, 4)
        }
        .padding(.horizontal, 6)
    }

    private func barColor(_ ms: Double) -> Color {
        if ms < 35 { return TelemetryTheme.emerald }
        if ms < 100 { return TelemetryTheme.amber }
        return TelemetryTheme.coral
    }
}
