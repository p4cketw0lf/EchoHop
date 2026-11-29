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
    @Bindable var appState: AppState
    @State private var viewMode: TracerouteViewMode = .split
    @State private var selectedHopID: UUID?
    @State private var cameraPosition: MapCameraPosition = .automatic

    var body: some View {
        HSplitView {
            mainTracePane
                .frame(minWidth: 540)

            historyPane
                .frame(minWidth: 210, idealWidth: 240, maxWidth: 300)
        }
        .padding(16)
        .navigationTitle("Visual Traceroute")
    }

    private var mainTracePane: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                TextField("Enter IP address or hostname (e.g., 1.1.1.1 or apple.com)", text: $appState.tracerouteInput)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        selectedHopID = nil
                        appState.runTraceroute()
                    }

                Picker("IP", selection: $appState.tracerouteFamily) {
                    ForEach(IPFamily.allCases) { family in
                        Text(family.rawValue).tag(family)
                    }
                }
                .frame(width: 90)

                Stepper("Max: \(appState.tracerouteMaxHops)", value: $appState.tracerouteMaxHops, in: 5...64)
                    .frame(width: 125)

                if appState.currentTrace?.isRunning == true {
                    Button("Stop") {
                        appState.stopTraceroute()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                } else {
                    Button("Trace") {
                        selectedHopID = nil
                        appState.runTraceroute()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(appState.tracerouteInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if let trace = appState.currentTrace {
                HStack(spacing: 12) {
                    if trace.isRunning {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text("Target: \(trace.target)")
                        .font(.headline)
                    if !trace.resolvedIP.isEmpty {
                        Text("(\(trace.resolvedIP))")
                            .font(.subheadline.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Text("\(trace.hops.count) hops")
                        .font(.caption)
                        .foregroundStyle(.secondary)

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
                        .foregroundStyle(.red)
                }

                Group {
                    switch viewMode {
                    case .split:
                        VSplitView {
                            hopMapView(hops: trace.hops)
                                .frame(minHeight: 210, idealHeight: 260)
                            hopListView(hops: trace.hops)
                                .frame(minHeight: 200)
                        }
                    case .list:
                        hopListView(hops: trace.hops)
                    case .map:
                        hopMapView(hops: trace.hops)
                    }
                }
            } else {
                ContentUnavailableView(
                    "Ready to Trace",
                    systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                    description: Text("Enter an IP address or hostname above to inspect every hop, TTL, ISP/ASN, and route on the map.")
                )
            }
        }
        .padding(.trailing, 8)
    }

    private func hopListView(hops: [TracerouteHop]) -> some View {
        List(hops, selection: $selectedHopID) { hop in
            TracerouteHopRow(hop: hop, maxRTTInTrace: maxRTT(in: hops))
                .tag(hop.id)
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
        .onChange(of: selectedHopID) { _, newID in
            guard let newID,
                  let hop = hops.first(where: { $0.id == newID }),
                  let coord = hop.geoInfo?.coordinate else { return }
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

    private func hopMapView(hops: [TracerouteHop]) -> some View {
        let geoHops = hops.compactMap { hop -> (TracerouteHop, CLLocationCoordinate2D)? in
            guard let coord = hop.geoInfo?.coordinate else { return nil }
            return (hop, coord)
        }
        let coordinates = geoHops.map(\.1)

        return ZStack(alignment: .topTrailing) {
            Map(position: $cameraPosition, selection: $selectedHopID) {
                if coordinates.count >= 2 {
                    MapPolyline(coordinates: coordinates)
                        .stroke(.blue.opacity(0.75), lineWidth: 2.5)
                }

                ForEach(geoHops, id: \.0.id) { hop, coord in
                    Annotation(
                        "#\(hop.hopNumber) \(hop.geoInfo?.city ?? hop.ipAddress ?? "")",
                        coordinate: coord
                    ) {
                        ZStack {
                            Circle()
                                .fill(pinColor(for: hop))
                                .frame(width: selectedHopID == hop.id ? 28 : 22, height: selectedHopID == hop.id ? 28 : 22)
                                .shadow(radius: 2)
                            Text("\(hop.hopNumber)")
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                        }
                    }
                    .tag(hop.id)
                }
            }
            .mapStyle(.standard(elevation: .realistic))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .onChange(of: geoHops.count) { _, _ in
                if selectedHopID == nil, !coordinates.isEmpty {
                    fitRoute(coordinates: coordinates)
                }
            }

            if !coordinates.isEmpty {
                Button {
                    selectedHopID = nil
                    fitRoute(coordinates: coordinates)
                } label: {
                    Label("Fit Route", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .padding(8)
            }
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
        VStack(alignment: .leading, spacing: 8) {
            Text("Trace History")
                .font(.headline)

            if appState.traceHistory.isEmpty {
                Text("Completed traceroutes will appear here for quick re-checks.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                List(appState.traceHistory) { session in
                    Button {
                        selectedHopID = nil
                        cameraPosition = .automatic
                        appState.loadHistoricalTrace(session)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(session.target)
                                    .font(.subheadline.bold())
                                Spacer()
                                Text("\(session.hops.count) hops")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.plain)
            }
        }
        .padding(.leading, 8)
    }

    private func maxRTT(in hops: [TracerouteHop]) -> Double {
        max(10.0, hops.compactMap(\.averageRTTMs).max() ?? 100.0)
    }

    private func pinColor(for hop: TracerouteHop) -> Color {
        if hop.reachedDestination { return .green }
        if selectedHopID == hop.id { return .orange }
        return .blue
    }
}

private struct TracerouteHopRow: View {
    let hop: TracerouteHop
    let maxRTTInTrace: Double

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 1) {
                Text("\(hop.hopNumber)")
                    .font(.headline.monospacedDigit())
                Text("TTL \(hop.ttl)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(width: 48)
            .padding(.vertical, 4)
            .background(hop.reachedDestination ? Color.green.opacity(0.18) : Color.secondary.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                if let ip = hop.ipAddress {
                    HStack(spacing: 6) {
                        Text(ip)
                            .font(.body.monospaced())
                            .fontWeight(hop.reachedDestination ? .bold : .regular)
                        if let asn = hop.geoInfo?.asn {
                            Text(asn)
                                .font(.caption2.monospaced())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.blue.opacity(0.12))
                                .foregroundStyle(.blue)
                                .clipShape(Capsule())
                        }
                    }

                    if let host = hop.hostname {
                        Text(host)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let geo = hop.geoInfo {
                        let ispText = [geo.shortLocation, geo.isp].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " • ")
                        if !ispText.isEmpty {
                            Text(ispText)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("* * * (Request timed out)")
                        .font(.body.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 220, alignment: .leading)

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                if let avg = hop.averageRTTMs {
                    HStack(spacing: 8) {
                        GeometryReader { geo in
                            let ratio = min(1.0, max(0.05, avg / maxRTTInTrace))
                            RoundedRectangle(cornerRadius: 3)
                                .fill(barColor(avg))
                                .frame(width: geo.size.width * ratio, height: 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(width: 100, height: 8)

                        Text(String(format: "%.1f ms", avg))
                            .font(.caption.monospacedDigit().bold())
                            .frame(width: 64, alignment: .trailing)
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
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func barColor(_ ms: Double) -> Color {
        if ms < 30 { return .green }
        if ms < 100 { return .orange }
        return .red
    }
}
