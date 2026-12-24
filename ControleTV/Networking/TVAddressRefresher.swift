import Foundation

/// Looks for a saved TV that changed IP (DHCP) by probing its last known address and then the local /24.
/// Matching is by MAC address when known, otherwise by the exact TV name (Samsung reports both).
enum TVAddressRefresher {
    static func locate(device: TVDevice) async -> TVDevice? {
        // 1. Same IP still answers?
        if device.hasLocalAddress, let current = await TVDiscoveryService.probeForRefresh(ip: device.ipAddress),
           isSameTV(device, current, strict: false) {
            return current
        }
        guard let localIP = await MainActor.run(body: { TVDiscoveryService.localWiFiIPv4() }) else { return nil }
        let parts = localIP.split(separator: ".")
        guard parts.count == 4 else { return nil }
        let prefix = "\(parts[0]).\(parts[1]).\(parts[2])"

        // 2. Nearby addresses first (DHCP usually keeps leases close), then the rest.
        let lastOctet = Int(device.ipAddress.split(separator: ".").last ?? "") ?? 0
        var order = Array(1...254)
        order.sort { abs($0 - lastOctet) < abs($1 - lastOctet) }

        return await withTaskGroup(of: TVDevice?.self) { group in
            var iterator = order.makeIterator()
            for _ in 0..<32 {
                if let o = iterator.next() {
                    let ip = "\(prefix).\(o)"
                    group.addTask { await TVDiscoveryService.probeForRefresh(ip: ip) }
                }
            }
            for await found in group {
                if Task.isCancelled { group.cancelAll(); return nil }
                if let found, isSameTV(device, found, strict: true) {
                    group.cancelAll()
                    return found
                }
                if let next = iterator.next() {
                    let ip = "\(prefix).\(next)"
                    group.addTask { await TVDiscoveryService.probeForRefresh(ip: ip) }
                }
            }
            return nil
        }
    }

    /// strict: used when scanning other hosts, requires MAC match or exact name match.
    static func isSameTV(_ saved: TVDevice, _ found: TVDevice, strict: Bool) -> Bool {
        guard saved.brand == found.brand else { return false }
        if MACAddress.matches(saved.macAddress, found.macAddress) { return true }
        if MACAddress.normalized(saved.macAddress) != nil, MACAddress.normalized(found.macAddress) != nil {
            return !strict && saved.ipAddress == found.ipAddress
        }
        let a = saved.name.trimmingCharacters(in: .whitespaces).lowercased()
        let b = found.name.trimmingCharacters(in: .whitespaces).lowercased()
        if !a.isEmpty, a == b, !b.hasPrefix("lg webos (") { return true }
        return false
    }
}
