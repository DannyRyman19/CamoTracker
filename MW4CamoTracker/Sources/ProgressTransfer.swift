import Compression
import Foundation

/// Progress moved from the web tracker (camo-track.app/track): one game's
/// flat entries (the iCloud sync format) in a link, `mw4camo://import?d=…`,
/// merged into the app's own so nothing on either side is lost.
///
/// `d` is `{"v":1,"game":"bo7","values":{…}}`, deflated (raw, no zlib
/// header) and written as URL-safe Base64 without padding. Must match the
/// web's and Android's ProgressTransfer.kt.
enum ProgressTransfer {
    /// Raise when the layout changes in a way an older app would misread.
    static let version = 1

    struct Payload: Codable, Equatable {
        let v: Int
        let game: String
        let values: [String: Int]
    }

    /// The code in a web tracker QR link (`https://camo-track.app/move/<code>`,
    /// a universal link), or nil.
    static func moveCode(from url: URL) -> String? {
        guard url.scheme == "https", url.host == "camo-track.app" else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 2, parts[0] == "move",
              parts[1].count == 8, parts[1].allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return parts[1].uppercased()
    }

    /// The progress waiting on camo-track.app behind a QR's code; nil once it has expired (a day) or offline.
    static func collect(code: String) async -> Payload? {
        guard let url = URL(string: "https://camo-track.app/api/transfer/\(code)"),
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let packed = String(data: data, encoding: .utf8) else { return nil }
        return payload(packed: packed)
    }

    /// The progress in an import link, or nil when it isn't one this build reads.
    static func payload(from url: URL) -> Payload? {
        guard url.scheme == "mw4camo", url.host == "import",
              let packed = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "d" })?.value
        else { return nil }
        return payload(packed: packed)
    }

    /// A link's `d` read back.
    static func payload(packed: String) -> Payload? {
        guard let json = unpack(packed.trimmingCharacters(in: .whitespacesAndNewlines)),
              let payload = try? JSONDecoder().decode(Payload.self, from: json),
              (1...version).contains(payload.v) else { return nil }
        return payload
    }

    /// The JSON from a link's `d`, capped at 4 MB.
    static func unpack(_ text: String) -> Data? {
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard let packed = Data(base64Encoded: base64), !packed.isEmpty else { return nil }
        let capacity = 4_000_000
        var out = Data(count: capacity)
        // COMPRESSION_ZLIB is raw deflate (RFC 1951), as the web's CompressionStream("deflate-raw") writes
        let count = out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            packed.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                guard let d = dst.bindMemory(to: UInt8.self).baseAddress,
                      let s = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(d, capacity, s, packed.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard count > 0, count < capacity else { return nil }
        return out.prefix(count)
    }

    /// Both sides kept: each count and tick at its higher value, and each
    /// weapon's level and Prestige taken together from whichever is further
    /// on (Prestige first), so a P1 level 5 isn't mixed with a P0 level 40.
    static func merged(_ local: [String: Int], _ incoming: [String: Int]) -> [String: Int] {
        var out = local
        for (key, value) in incoming where !key.hasPrefix("l|") && !key.hasPrefix("p|") {
            out[key] = max(out[key] ?? 0, value)
        }
        let weapons = Set((Array(local.keys) + Array(incoming.keys))
            .filter { $0.hasPrefix("l|") || $0.hasPrefix("p|") }
            .map { String($0.dropFirst(2)) })
        for id in weapons {
            let mine = (local["p|\(id)"] ?? 0, local["l|\(id)"] ?? 0)
            let theirs = (incoming["p|\(id)"] ?? 0, incoming["l|\(id)"] ?? 0)
            let (prestige, level) = (theirs.0 > mine.0 || (theirs.0 == mine.0 && theirs.1 > mine.1)) ? theirs : mine
            out["p|\(id)"] = prestige > 0 ? prestige : nil
            out["l|\(id)"] = level > 0 ? level : nil
        }
        return out
    }
}
