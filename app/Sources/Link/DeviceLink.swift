import Foundation

/// The app as the AVO BOP Max device's link (docs/LINK.md): Live filters SysEx, so the device talks to the BopPad
/// over OSC on localhost. The app already holds the pad's CoreMIDI ports, so while it runs the device shows the pad
/// as connected without the separate AVO BOP Link helper. Same messages and ports as link/main.swift; when that
/// helper already owns the listen port, `init` fails and the helper keeps serving the device.
/// Sendable by hand: all state lives on `queue`.
final class DeviceLink: @unchecked Sendable {
    /// Sends one SysEx message to the pad; false when the pad is not connected.
    private let toPad: ([UInt8]) -> Bool
    private let fd: Int32
    private let reply: sockaddr_in
    private let queue = DispatchQueue(label: "avobop.devicelink")
    private var fragments = SysexFragments()
    private var connected = false
    private var port = ""
    private var timer: DispatchSourceTimer?

    /// Binds the listen port and starts the status beat.
    /// - Parameter toPad: sends a SysEx message to the pad (MidiIO.sendToPad)
    /// - Returns: nil when the port is taken (the AVO BOP Link helper is running)
    init?(toPad: @escaping ([UInt8]) -> Bool) {
        self.toPad = toPad
        let sock = socket(AF_INET, SOCK_DGRAM, 0)
        guard sock >= 0 else { return nil }
        var addr = DeviceLink.loopback(AppConstants.Link.listenPort)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else { close(sock); return nil }
        fd = sock
        reply = DeviceLink.loopback(AppConstants.Link.replyPort)
        receive()
        let beat = DispatchSource.makeTimerSource(queue: queue)
        beat.schedule(deadline: .now(), repeating: AppConstants.Link.statusSeconds)
        beat.setEventHandler { [weak self] in self?.sendStatus() }
        beat.resume()
        timer = beat
    }

    /// Tells the device whether the pad is there (sent at once when it changes, else with the beat).
    /// - Parameters:
    ///   - padConnected: both pad ports found
    ///   - padPort: the pad's port name
    func update(padConnected: Bool, padPort: String?) {
        queue.async {
            guard padConnected != self.connected || (padPort ?? "") != self.port else { return }
            self.connected = padConnected
            self.port = padPort ?? ""
            self.sendStatus()
        }
    }

    /// Passes a SysEx message from the pad on to the device.
    func fromPad(_ message: [UInt8]) {
        queue.async { OSC.sysexDatagrams(message, bytes: AppConstants.Link.fragmentBytes).forEach(self.send) }
    }

    private func sendStatus() {
        send(OSC.encode("/status", [.int(connected ? 1 : 0), .string(port)]))
    }

    private func command(_ datagram: [UInt8]) {
        guard let (address, ints) = OSC.decode(datagram) else { return }
        if address == "/hello" { sendStatus(); return }
        guard address == "/sysex", let message = fragments.feed(ints) else { return }
        _ = toPad(message)
    }

    private func send(_ bytes: [UInt8]) {
        var to = reply
        _ = bytes.withUnsafeBytes { buf in
            withUnsafePointer(to: &to) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, buf.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    /// Reads datagrams for the app's lifetime on a background thread and handles them on `queue`.
    private func receive() {
        Thread.detachNewThread { [fd, weak self] in
            var buf = [UInt8](repeating: 0, count: 65536)
            while true {
                let n = recv(fd, &buf, buf.count, 0)
                guard n > 0 else { continue }
                let datagram = Array(buf[0..<n])
                self?.queue.async { self?.command(datagram) }
            }
        }
    }

    private static func loopback(_ port: UInt16) -> sockaddr_in {
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        return a
    }
}
