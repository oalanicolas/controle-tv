import Foundation

/// Resolves which app ID to launch for each streaming service, per TV brand.
/// Candidate order: cached working ID -> ID reported by the TV's installed apps -> known IDs (modern, then legacy).
enum StreamingAppResolver {

    // MARK: - Normalization & fuzzy matching

    /// Lowercased, accent-folded, punctuation collapsed to single spaces.
    static func normalize(_ raw: String) -> String {
        let folded = raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let mapped = folded.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        return String(mapped).split(separator: " ").joined(separator: " ")
    }

    private static func tokens(_ s: String) -> [String] {
        normalize(s).split(separator: " ").map(String.init)
    }

    /// True when the TV-reported app name/id refers to this streaming service.
    static func matches(service: StreamingApp, name: String, id: String? = nil) -> Bool {
        let n = normalize(name)
        let t = tokens(name)
        let lid = (id ?? "").lowercased()
        switch service.id {
        case "netflix":
            return t.contains("netflix") || lid == "netflix"
        case "youtube":
            let excluded = ["kids", "music", "tv"]
            if excluded.contains(where: { t.contains($0) }) { return false }
            return t.contains("youtube") || lid.hasPrefix("youtube")
        case "prime":
            if n.contains("prime video") || n.contains("primevideo") || n.contains("amazon prime") { return true }
            if lid == "amazon" { return true }
            return t.contains("prime") && !t.contains("music") && !t.contains("gaming")
        case "disney":
            return t.contains("disney") || lid.contains("disneyplus")
        case "appletv":
            return n == "apple tv" || n.hasPrefix("apple tv") || n == "appletv" || lid == "com.apple.appletv"
        case "max":
            if t.contains("music") { return false }
            if n == "max" || n == "hbo max" || n == "max hbo" || n.hasPrefix("max ") || n.hasSuffix(" max") { return true }
            if t.contains("hbomax") || n.contains("hbo max") { return true }
            return lid == "com.wbd.stream" || lid.contains("hbomax")
        default:
            return n == normalize(service.name)
        }
    }

    static func matchInstalled(service: StreamingApp, in apps: [TVInstalledApp]) -> TVInstalledApp? {
        // Prefer exact normalized name, then any fuzzy match.
        if let exact = apps.first(where: { normalize($0.name) == normalize(service.name) }) { return exact }
        return apps.first(where: { matches(service: service, name: $0.name, id: $0.id) })
    }

    // MARK: - Candidate IDs

    static func knownIDs(for service: StreamingApp, brand: TVBrand) -> [String] {
        switch (brand, service.id) {
        case (.samsung, "netflix"): return ["3201907018807", "11101200001"]
        case (.samsung, "youtube"): return ["111299001912", "3201606008310"]
        case (.samsung, "prime"): return ["3201910019365", "3201512006785"]
        case (.samsung, "disney"): return ["3201901017640"]
        case (.samsung, "appletv"): return ["3201807016597"]
        case (.samsung, "max"): return ["3202301029760", "3201601007230"]
        case (.lg, "netflix"): return ["netflix"]
        case (.lg, "youtube"): return ["youtube.leanback.v4", "youtube.leanback.v3"]
        case (.lg, "prime"): return ["amazon"]
        case (.lg, "disney"): return ["com.disney.disneyplus-prod"]
        case (.lg, "appletv"): return ["com.apple.appletv"]
        case (.lg, "max"): return ["com.wbd.stream", "com.hbo.hbomax", "com.hbo.hbonow"]
        default:
            return brand == .samsung ? [service.samsungAppId] : [service.lgAppId]
        }
    }

    /// Ordered, de-duplicated candidate IDs.
    static func candidates(
        for service: StreamingApp,
        brand: TVBrand,
        installed: [TVInstalledApp],
        cachedID: String?
    ) -> [String] {
        var out: [String] = []
        func add(_ id: String?) {
            guard let id, !id.isEmpty, !out.contains(id) else { return }
            out.append(id)
        }
        add(cachedID)
        if let m = matchInstalled(service: service, in: installed) { add(m.id) }
        if brand == .samsung { add(service.samsungAppId); add(service.samsungFallbackId) }
        knownIDs(for: service, brand: brand).forEach { add($0) }
        return out
    }

    // MARK: - Per-TV cache of the ID that actually launched

    static func cacheKey(tvId: UUID, serviceId: String) -> String {
        "resolvedApp." + tvId.uuidString + "." + serviceId
    }

    static func cachedID(tvId: UUID, serviceId: String) -> String? {
        guard let data = AppGroup.readSharedData(key: cacheKey(tvId: tvId, serviceId: serviceId)),
              let s = String(data: data, encoding: .utf8), !s.isEmpty else { return nil }
        return s
    }

    static func storeResolved(tvId: UUID, serviceId: String, appId: String) {
        AppGroup.writeSharedData(Data(appId.utf8), key: cacheKey(tvId: tvId, serviceId: serviceId))
    }
}
