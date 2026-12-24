import Darwin
import Foundation

enum WakeOnLAN {
    enum Error: Swift.Error, LocalizedError {
        case invalidMAC
        case socketFailed(Int32)

        var errorDescription: String? {
            switch self {
            case .invalidMAC:
                return "Endereço MAC inválido para Wake-on-LAN."
            case .socketFailed(let code):
                return "Não foi possível enviar o pacote Wake-on-LAN (erro \(code))."
            }
        }
    }

    /// Parses MAC address strings like "AA:BB:CC:DD:EE:FF", "AA-BB-CC-DD-EE-FF", or "AABBCCDDEEFF".
    static func parseMAC(_ macAddress: String) -> [UInt8]? {
        let cleaned = macAddress
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ".", with: "")

        guard cleaned.count == 12 else { return nil }

        var bytes: [UInt8] = []
        bytes.reserveCapacity(6)
        var index = cleaned.startIndex
        for _ in 0..<6 {
            let next = cleaned.index(index, offsetBy: 2)
            let pair = cleaned[index..<next]
            guard let byte = UInt8(pair, radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return bytes
    }

    /// Builds a standard 102-byte WoL magic packet: 6x 0xFF followed by 16 repetitions of the 6-byte MAC.
    static func makeMagicPacket(macAddress: String) -> Data? {
        guard let macBytes = parseMAC(macAddress) else { return nil }
        var packet = Data(repeating: 0xFF, count: 6)
        packet.reserveCapacity(102)
        for _ in 0..<16 {
            packet.append(contentsOf: macBytes)
        }
        return packet
    }

    /// Computes a /24 directed broadcast address from a LAN IPv4 (e.g. "192.168.1.42" -> "192.168.1.255").
    static func subnetBroadcast(for ipAddress: String?) -> String? {
        guard let ipAddress, LocalNetworkTLSDelegate.isPrivateLANIPv4(ipAddress) else { return nil }
        let parts = ipAddress.split(separator: ".")
        guard parts.count == 4 else { return nil }
        return "\(parts[0]).\(parts[1]).\(parts[2]).255"
    }

    /// The TV's own address comes first: iOS blocks broadcast without Apple's multicast entitlement,
    /// so on an iPhone the unicast copy is the one expected to go out.
    static func targets(for ipAddress: String?) -> [String] {
        var result: [String] = []
        if let ipAddress, LocalNetworkTLSDelegate.isPrivateLANIPv4(ipAddress) { result.append(ipAddress) }
        if let subnet = subnetBroadcast(for: ipAddress) { result.append(subnet) }
        result.append("255.255.255.255")
        return result
    }

    /// Sends the WoL magic packet via UDP to the TV itself and to the broadcast addresses.
    @discardableResult
    static func wake(macAddress: String, ipAddress: String? = nil, port: UInt16 = 9) throws -> Bool {
        guard let packet = makeMagicPacket(macAddress: macAddress) else {
            throw Error.invalidMAC
        }

        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else {
            throw Error.socketFailed(errno)
        }
        defer { close(fd) }

        var broadcastEnable: Int32 = 1
        let optResult = setsockopt(
            fd,
            SOL_SOCKET,
            SO_BROADCAST,
            &broadcastEnable,
            socklen_t(MemoryLayout<Int32>.size)
        )
        guard optResult >= 0 else {
            throw Error.socketFailed(errno)
        }

        var sentAny = false
        for target in targets(for: ipAddress) {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian

            guard inet_pton(AF_INET, target, &addr.sin_addr) == 1 else { continue }

            let sent = packet.withUnsafeBytes { rawBuf -> ssize_t in
                guard let base = rawBuf.baseAddress else { return -1 }
                return withUnsafePointer(to: &addr) { addrPtr in
                    addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                        sendto(fd, base, packet.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            if sent == packet.count {
                sentAny = true
            }
        }
        return sentAny
    }
}
