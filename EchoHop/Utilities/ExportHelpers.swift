import AppKit
import Foundation
import UniformTypeIdentifiers

enum ExportHelpers {
    @MainActor
    static func saveTextFile(defaultName: String, contentType: UTType, content: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultName
        panel.allowedContentTypes = [contentType]
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let url = panel.url {
            try? content.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    static func pingSamplesToCSV(target: String, samples: [PingSample]) -> String {
        let iso = ISO8601DateFormatter()
        var lines = ["target,timestamp,sequence,ttl,rtt_ms,status,error"]
        lines.reserveCapacity(samples.count + 1)

        for sample in samples {
            let ts = iso.string(from: sample.timestamp)
            let ttl = sample.ttl.map(String.init) ?? ""
            let rtt = sample.rttMs.map { String(format: "%.3f", $0) } ?? ""
            let status = sample.isSuccess ? "ok" : "loss"
            let err = (sample.errorMessage ?? "").replacingOccurrences(of: "\"", with: "\"\"")
            lines.append("\"\(target)\",\(ts),\(sample.sequence),\(ttl),\(rtt),\(status),\"\(err)\"")
        }
        return lines.joined(separator: "\n")
    }

    static func pingSamplesToJSON(samples: [PingSample]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(samples),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }

    static func tracerouteToCSV(session: TracerouteSession) -> String {
        var lines = ["hop,ttl,ip,hostname,avg_ms,min_ms,max_ms,location,isp,asn,reached_destination"]
        for hop in session.hops {
            let ip = hop.ipAddress ?? "*"
            let host = (hop.hostname ?? "").replacingOccurrences(of: "\"", with: "\"\"")
            let avg = hop.averageRTTMs.map { String(format: "%.2f", $0) } ?? ""
            let min = hop.minRTTMs.map { String(format: "%.2f", $0) } ?? ""
            let max = hop.maxRTTMs.map { String(format: "%.2f", $0) } ?? ""
            let loc = (hop.geoInfo?.shortLocation ?? "").replacingOccurrences(of: "\"", with: "\"\"")
            let isp = (hop.geoInfo?.isp ?? "").replacingOccurrences(of: "\"", with: "\"\"")
            let asn = hop.geoInfo?.asn ?? ""
            lines.append("\(hop.hopNumber),\(hop.ttl),\"\(ip)\",\"\(host)\",\(avg),\(min),\(max),\"\(loc)\",\"\(isp)\",\"\(asn)\",\(hop.reachedDestination)")
        }
        return lines.joined(separator: "\n")
    }

    static func tracerouteToJSON(session: TracerouteSession) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(session),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }
}
