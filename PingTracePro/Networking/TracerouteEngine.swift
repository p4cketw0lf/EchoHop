import Foundation
import Darwin

final class TracerouteWorker: @unchecked Sendable {
    private let host: String
    private let maxHops: Int
    private let probesPerHop: Int
    private let timeout: TimeInterval
    private let familyPreference: IPFamily
    private var task: Task<Void, Never>?

    init(
        host: String,
        maxHops: Int = 30,
        probesPerHop: Int = 3,
        timeout: TimeInterval = 1.5,
        familyPreference: IPFamily = .auto
    ) {
        self.host = host
        self.maxHops = maxHops
        self.probesPerHop = probesPerHop
        self.timeout = timeout
        self.familyPreference = familyPreference
    }

    enum Event: Sendable {
        case resolved(ip: String)
        case hop(TracerouteHop)
        case completed
        case failed(String)
    }

    func start() -> AsyncStream<Event> {
        AsyncStream { continuation in
            let workerTask = Task.detached(priority: .userInitiated) { [host, maxHops, probesPerHop, timeout, familyPreference] in
                let resolved: ResolvedAddress
                do {
                    resolved = try ICMPHelpers.resolveHost(host, preference: familyPreference)
                } catch {
                    continuation.yield(.failed(error.localizedDescription))
                    continuation.finish()
                    return
                }

                continuation.yield(.resolved(ip: resolved.ipString))

                let proto = (resolved.family == AF_INET6) ? IPPROTO_ICMPV6 : IPPROTO_ICMP
                let fd = socket(resolved.family, SOCK_DGRAM, proto)
                guard fd >= 0 else {
                    continuation.yield(.failed(ICMPError.socketCreationFailed(errno).localizedDescription))
                    continuation.finish()
                    return
                }
                defer { close(fd) }

                let identifier = UInt16.random(in: 1...UInt16.max)
                var sequence: UInt16 = 0
                let clock = ContinuousClock()

                for hopNum in 1...maxHops {
                    if Task.isCancelled { break }

                    var ttlVal = Int32(hopNum)
                    let level = (resolved.family == AF_INET6) ? IPPROTO_IPV6 : IPPROTO_IP
                    let option = (resolved.family == AF_INET6) ? IPV6_UNICAST_HOPS : IP_TTL
                    let optStatus = setsockopt(fd, level, option, &ttlVal, socklen_t(MemoryLayout<Int32>.size))
                    if optStatus != 0 {
                        continuation.yield(.failed(ICMPError.socketOptionFailed(errno).localizedDescription))
                        break
                    }

                    var probeRTTs: [Double?] = []
                    var responderIP: String?
                    var responderStorage: sockaddr_storage?
                    var responderLen: socklen_t = 0
                    var reachedDest = false

                    for _ in 0..<probesPerHop {
                        if Task.isCancelled { break }
                        sequence &+= 1
                        let seq = sequence
                        let packet = ICMPHelpers.buildEchoRequest(
                            family: resolved.family,
                            identifier: identifier,
                            sequence: seq
                        )

                        let sendTime = clock.now
                        var addrCopy = resolved.storage
                        let sent = packet.withUnsafeBytes { buf in
                            withUnsafePointer(to: &addrCopy) { ptr in
                                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                                    sendto(fd, buf.baseAddress, packet.count, 0, saPtr, resolved.length)
                                }
                            }
                        }

                        if sent < 0 {
                            probeRTTs.append(nil)
                            continue
                        }

                        let probeResult = Self.waitForHopReply(
                            fd: fd,
                            family: resolved.family,
                            expectedSequence: seq,
                            sendTime: sendTime,
                            timeout: timeout,
                            clock: clock
                        )

                        probeRTTs.append(probeResult.rttMs)
                        if let ip = probeResult.sourceIP, responderIP == nil {
                            responderIP = ip
                            responderStorage = probeResult.storage
                            responderLen = probeResult.length
                        }
                        if probeResult.reachedDestination {
                            reachedDest = true
                        }
                    }

                    let hostname: String?
                    if let storage = responderStorage {
                        hostname = ICMPHelpers.reverseDNS(storage: storage, length: responderLen)
                    } else {
                        hostname = nil
                    }

                    let hop = TracerouteHop(
                        hopNumber: hopNum,
                        ttl: hopNum,
                        ipAddress: responderIP,
                        hostname: hostname,
                        probeRTTsMs: probeRTTs,
                        reachedDestination: reachedDest
                    )
                    continuation.yield(.hop(hop))

                    if reachedDest {
                        break
                    }
                }

                continuation.yield(.completed)
                continuation.finish()
            }

            self.task = workerTask
            continuation.onTermination = { _ in
                workerTask.cancel()
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    private struct HopProbeResult {
        let rttMs: Double?
        let sourceIP: String?
        let storage: sockaddr_storage?
        let length: socklen_t
        let reachedDestination: Bool
    }

    private static func waitForHopReply(
        fd: Int32,
        family: Int32,
        expectedSequence: UInt16,
        sendTime: ContinuousClock.Instant,
        timeout: TimeInterval,
        clock: ContinuousClock
    ) -> HopProbeResult {
        var buffer = [UInt8](repeating: 0, count: 1024)
        let deadline = sendTime.advanced(by: .seconds(timeout))

        while !Task.isCancelled {
            let remaining = clock.now.duration(to: deadline)
            let remainingMs = Int32(
                max(0, Double(remaining.components.seconds) * 1000.0 + Double(remaining.components.attoseconds) / 1e15)
            )
            if remainingMs <= 0 {
                return HopProbeResult(rttMs: nil, sourceIP: nil, storage: nil, length: 0, reachedDestination: false)
            }

            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pollResult = poll(&pfd, 1, remainingMs)
            if pollResult <= 0 {
                if pollResult < 0 && errno == EINTR { continue }
                return HopProbeResult(rttMs: nil, sourceIP: nil, storage: nil, length: 0, reachedDestination: false)
            }

            var srcStorage = sockaddr_storage()
            var srcLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let received = withUnsafeMutablePointer(to: &srcStorage) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    recvfrom(fd, &buffer, buffer.count, 0, saPtr, &srcLen)
                }
            }
            if received <= 0 { continue }

            let recvTime = clock.now
            let rttDuration = sendTime.duration(to: recvTime)
            let rttMs = Double(rttDuration.components.seconds) * 1000.0 + Double(rttDuration.components.attoseconds) / 1e15

            let srcIP = ICMPHelpers.formatIPAddress(storage: srcStorage, length: srcLen) ?? ""
            let data = Data(buffer[0..<received])
            let parsed = ICMPHelpers.parseResponse(data: data, family: family, sourceIP: srcIP)

            switch parsed {
            case .echoReply(let seq, _, let ip) where seq == expectedSequence:
                return HopProbeResult(rttMs: rttMs, sourceIP: ip, storage: srcStorage, length: srcLen, reachedDestination: true)
            case .timeExceeded(let origSeq, let ip) where origSeq == expectedSequence:
                return HopProbeResult(rttMs: rttMs, sourceIP: ip, storage: srcStorage, length: srcLen, reachedDestination: false)
            default:
                continue
            }
        }

        return HopProbeResult(rttMs: nil, sourceIP: nil, storage: nil, length: 0, reachedDestination: false)
    }
}
