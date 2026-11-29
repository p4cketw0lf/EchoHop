import Foundation
import Darwin

enum IPFamily: String, CaseIterable, Identifiable, Sendable {
    case auto = "Auto"
    case ipv4 = "IPv4"
    case ipv6 = "IPv6"

    var id: String { rawValue }
}

enum ICMPError: LocalizedError {
    case dnsResolutionFailed(String)
    case socketCreationFailed(Int32)
    case socketOptionFailed(Int32)
    case sendFailed(Int32)

    var errorDescription: String? {
        switch self {
        case .dnsResolutionFailed(let host):
            return "Could not resolve host '\(host)'."
        case .socketCreationFailed(let code):
            return "Failed to create ICMP socket (\(String(cString: strerror(code))))."
        case .socketOptionFailed(let code):
            return "Failed to configure socket option (\(String(cString: strerror(code))))."
        case .sendFailed(let code):
            return "Failed to send ICMP packet (\(String(cString: strerror(code))))."
        }
    }
}

struct ResolvedAddress: @unchecked Sendable {
    let storage: sockaddr_storage
    let length: socklen_t
    let family: Int32
    let ipString: String
}

enum ParsedICMPPacket: Sendable {
    case echoReply(sequence: UInt16, ttl: Int?, sourceIP: String)
    case timeExceeded(originalSequence: UInt16, sourceIP: String)
    case other
}

enum ICMPHelpers {
    static func resolveHost(_ host: String, preference: IPFamily = .auto) throws -> ResolvedAddress {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ICMPError.dnsResolutionFailed(host)
        }

        var hints = addrinfo()
        switch preference {
        case .auto:
            hints.ai_family = AF_UNSPEC
        case .ipv4:
            hints.ai_family = AF_INET
        case .ipv6:
            hints.ai_family = AF_INET6
        }
        hints.ai_socktype = SOCK_DGRAM

        var result: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(trimmed, nil, &hints, &result)
        guard status == 0, let first = result else {
            throw ICMPError.dnsResolutionFailed(trimmed)
        }
        defer { freeaddrinfo(result) }

        // Prefer IPv4 when .auto is selected and both IPv4/IPv6 exist, unless only IPv6 is returned.
        var chosen = first
        if preference == .auto {
            var cursor: UnsafeMutablePointer<addrinfo>? = first
            while let current = cursor {
                if current.pointee.ai_family == AF_INET {
                    chosen = current
                    break
                }
                cursor = current.pointee.ai_next
            }
        }

        var storage = sockaddr_storage()
        let addrLen = Int(chosen.pointee.ai_addrlen)
        guard addrLen <= MemoryLayout<sockaddr_storage>.size, let aiAddr = chosen.pointee.ai_addr else {
            throw ICMPError.dnsResolutionFailed(trimmed)
        }
        withUnsafeMutableBytes(of: &storage) { dst in
            dst.copyBytes(from: UnsafeRawBufferPointer(start: aiAddr, count: addrLen))
        }

        let ip = formatIPAddress(storage: storage, length: socklen_t(addrLen)) ?? trimmed
        return ResolvedAddress(
            storage: storage,
            length: socklen_t(addrLen),
            family: chosen.pointee.ai_family,
            ipString: ip
        )
    }

    static func formatIPAddress(storage: sockaddr_storage, length: socklen_t) -> String? {
        var copy = storage
        var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let result = withUnsafePointer(to: &copy) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                getnameinfo(saPtr, length, &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST)
            }
        }
        guard result == 0 else { return nil }
        return String(cString: hostBuffer)
    }

    static func reverseDNS(storage: sockaddr_storage, length: socklen_t) -> String? {
        var copy = storage
        var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let result = withUnsafePointer(to: &copy) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                getnameinfo(saPtr, length, &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NAMEREQD)
            }
        }
        guard result == 0 else { return nil }
        return String(cString: hostBuffer)
    }

    static func checksum(_ data: Data) -> UInt16 {
        var sum: UInt32 = 0
        var index = 0
        let count = data.count

        while index + 1 < count {
            let word = (UInt32(data[index]) << 8) | UInt32(data[index + 1])
            sum &+= word
            index += 2
        }

        if index < count {
            sum &+= UInt32(data[index]) << 8
        }

        while (sum >> 16) != 0 {
            sum = (sum & 0xFFFF) &+ (sum >> 16)
        }

        return ~UInt16(sum & 0xFFFF)
    }

    static func buildEchoRequest(family: Int32, identifier: UInt16, sequence: UInt16, payloadSize: Int = 56) -> Data {
        var packet = Data(count: 8 + payloadSize)
        let isIPv6 = (family == AF_INET6)

        // Type: 8 for ICMPv4 Echo Request, 128 for ICMPv6 Echo Request
        packet[0] = isIPv6 ? 128 : 8
        packet[1] = 0 // Code
        packet[2] = 0 // Checksum placeholder
        packet[3] = 0
        packet[4] = UInt8(identifier >> 8)
        packet[5] = UInt8(identifier & 0xFF)
        packet[6] = UInt8(sequence >> 8)
        packet[7] = UInt8(sequence & 0xFF)

        // Fill payload with deterministic pattern
        for i in 0..<payloadSize {
            packet[8 + i] = UInt8((i &+ Int(sequence)) & 0xFF)
        }

        if !isIPv6 {
            let csum = checksum(packet)
            packet[2] = UInt8(csum >> 8)
            packet[3] = UInt8(csum & 0xFF)
        }

        return packet
    }

    static func parseResponse(data: Data, family: Int32, sourceIP: String) -> ParsedICMPPacket {
        if family == AF_INET6 {
            return parseICMPv6(data: data, sourceIP: sourceIP)
        } else {
            return parseICMPv4(data: data, sourceIP: sourceIP)
        }
    }

    private static func parseICMPv4(data: Data, sourceIP: String) -> ParsedICMPPacket {
        // On Darwin, SOCK_DGRAM IPPROTO_ICMP includes the outer IPv4 header.
        guard data.count >= 20 else { return .other }
        let ihl = Int(data[0] & 0x0F) * 4
        let ttl = Int(data[8])
        guard ihl >= 20, data.count >= ihl + 8 else { return .other }

        let icmpType = data[ihl]
        if icmpType == 0 { // Echo Reply
            let seq = (UInt16(data[ihl + 6]) << 8) | UInt16(data[ihl + 7])
            return .echoReply(sequence: seq, ttl: ttl, sourceIP: sourceIP)
        } else if icmpType == 11 { // Time Exceeded
            let innerIPStart = ihl + 8
            guard data.count >= innerIPStart + 20 else { return .other }
            let innerIHL = Int(data[innerIPStart] & 0x0F) * 4
            let innerICMPStart = innerIPStart + innerIHL
            guard innerIHL >= 20, data.count >= innerICMPStart + 8 else { return .other }
            let origSeq = (UInt16(data[innerICMPStart + 6]) << 8) | UInt16(data[innerICMPStart + 7])
            return .timeExceeded(originalSequence: origSeq, sourceIP: sourceIP)
        }

        return .other
    }

    private static func parseICMPv6(data: Data, sourceIP: String) -> ParsedICMPPacket {
        // On Darwin, SOCK_DGRAM IPPROTO_ICMPV6 strips the outer IPv6 header.
        guard data.count >= 8 else { return .other }
        let icmpType = data[0]

        if icmpType == 129 { // Echo Reply
            let seq = (UInt16(data[6]) << 8) | UInt16(data[7])
            return .echoReply(sequence: seq, ttl: nil, sourceIP: sourceIP)
        } else if icmpType == 3 { // Time Exceeded
            let innerIPStart = 8
            // IPv6 header is 40 bytes
            let innerICMPStart = innerIPStart + 40
            guard data.count >= innerICMPStart + 8 else { return .other }
            let origSeq = (UInt16(data[innerICMPStart + 6]) << 8) | UInt16(data[innerICMPStart + 7])
            return .timeExceeded(originalSequence: origSeq, sourceIP: sourceIP)
        }

        return .other
    }
}
