import Foundation
import Darwin

final class PingWorker: @unchecked Sendable {
    private let host: String
    private let interval: TimeInterval
    private let timeout: TimeInterval
    private let familyPreference: IPFamily
    private var task: Task<Void, Never>?

    init(
        host: String,
        interval: TimeInterval = 1.0,
        timeout: TimeInterval = 2.0,
        familyPreference: IPFamily = .auto
    ) {
        self.host = host
        self.interval = interval
        self.timeout = timeout
        self.familyPreference = familyPreference
    }

    func start() -> AsyncStream<PingSample> {
        AsyncStream { continuation in
            let workerTask = Task.detached(priority: .userInitiated) { [host, interval, timeout, familyPreference] in
                let resolved: ResolvedAddress
                do {
                    resolved = try ICMPHelpers.resolveHost(host, preference: familyPreference)
                } catch {
                    continuation.yield(
                        PingSample(
                            sequence: 0,
                            isSuccess: false,
                            errorMessage: error.localizedDescription
                        )
                    )
                    continuation.finish()
                    return
                }

                let proto = (resolved.family == AF_INET6) ? IPPROTO_ICMPV6 : IPPROTO_ICMP
                let fd = socket(resolved.family, SOCK_DGRAM, proto)
                guard fd >= 0 else {
                    continuation.yield(
                        PingSample(
                            sequence: 0,
                            isSuccess: false,
                            errorMessage: ICMPError.socketCreationFailed(errno).localizedDescription
                        )
                    )
                    continuation.finish()
                    return
                }
                defer { close(fd) }

                let identifier = UInt16.random(in: 1...UInt16.max)
                var sequence: UInt16 = 0
                let clock = ContinuousClock()

                while !Task.isCancelled {
                    sequence &+= 1
                    let seq = sequence
                    let packet = ICMPHelpers.buildEchoRequest(
                        family: resolved.family,
                        identifier: identifier,
                        sequence: seq
                    )

                    let sendTime = clock.now
                    var addrCopy = resolved.storage
                    let sentBytes = packet.withUnsafeBytes { buf in
                        withUnsafePointer(to: &addrCopy) { ptr in
                            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                                sendto(fd, buf.baseAddress, packet.count, 0, saPtr, resolved.length)
                            }
                        }
                    }

                    if sentBytes < 0 {
                        continuation.yield(
                            PingSample(
                                sequence: seq,
                                isSuccess: false,
                                errorMessage: ICMPError.sendFailed(errno).localizedDescription
                            )
                        )
                    } else {
                        let sample = Self.waitForReply(
                            fd: fd,
                            family: resolved.family,
                            expectedSequence: seq,
                            sendTime: sendTime,
                            timeout: timeout,
                            clock: clock
                        )
                        continuation.yield(sample)
                    }

                    let elapsed = sendTime.duration(to: clock.now)
                    let elapsedSec = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                    let remaining = max(0.05, interval - elapsedSec)
                    try? await Task.sleep(for: .seconds(remaining))
                }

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

    private static func waitForReply(
        fd: Int32,
        family: Int32,
        expectedSequence: UInt16,
        sendTime: ContinuousClock.Instant,
        timeout: TimeInterval,
        clock: ContinuousClock
    ) -> PingSample {
        var buffer = [UInt8](repeating: 0, count: 1024)
        let deadline = sendTime.advanced(by: .seconds(timeout))

        while !Task.isCancelled {
            let remaining = clock.now.duration(to: deadline)
            let remainingMs = Int32(
                max(0, Double(remaining.components.seconds) * 1000.0 + Double(remaining.components.attoseconds) / 1e15)
            )
            if remainingMs <= 0 {
                return PingSample(sequence: expectedSequence, isSuccess: false, errorMessage: "Request timeout")
            }

            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pollResult = poll(&pfd, 1, remainingMs)
            if pollResult == 0 {
                return PingSample(sequence: expectedSequence, isSuccess: false, errorMessage: "Request timeout")
            } else if pollResult < 0 {
                if errno == EINTR { continue }
                return PingSample(
                    sequence: expectedSequence,
                    isSuccess: false,
                    errorMessage: String(cString: strerror(errno))
                )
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

            if case .echoReply(let seq, let ttl, _) = parsed, seq == expectedSequence {
                return PingSample(
                    timestamp: Date(),
                    sequence: expectedSequence,
                    ttl: ttl,
                    rttMs: rttMs,
                    isSuccess: true
                )
            }
        }

        return PingSample(sequence: expectedSequence, isSuccess: false, errorMessage: "Cancelled")
    }
}
