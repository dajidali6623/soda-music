import Foundation

struct Track: Identifiable, Hashable {
    let id: String
    var name: String
    var artists: String
    var album: String
    var coverURL: URL?
    var durationMs: Int
}

struct Playlist: Identifiable, Hashable {
    let id: String
    var title: String
    var coverURL: URL?
    var trackCount: Int
    var kind: String // 自建/收藏/系统
}

enum SodaError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
}

/// 宽松 JSON 取值（接口字段多变，原型阶段不做严格 Codable）
enum J {
    static func dict(_ v: Any?) -> [String: Any] { v as? [String: Any] ?? [:] }
    static func arr(_ v: Any?) -> [Any] { v as? [Any] ?? [] }
    static func str(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }
    static func int(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? Int(str(v)) ?? 0 }
    static func imageURL(_ v: Any?) -> URL? {
        if let s = v as? String { return URL(string: s) }
        let d = dict(v)
        let urls = arr(d["urls"]).compactMap { $0 as? String }
        var base = urls.first { $0.hasPrefix("https://") } ?? str(d["url"])
        guard base.hasPrefix("https://") else { return nil }
        let uri = str(d["uri"])
        if !uri.isEmpty && !base.contains(uri) {
            base = base.hasSuffix("/") ? base + String(uri.dropFirst()) : base + "/" + String(uri.dropFirst())
        }
        return URL(string: base)
    }
    static func track(_ raw: [String: Any]) -> Track? {
        let id = str(raw["id"])
        guard !id.isEmpty else { return nil }
        let artists = arr(raw["artists"]).map { str(dict($0)["name"]) }.filter { !$0.isEmpty }.joined(separator: " / ")
        let album = dict(raw["album"])
        return Track(id: id, name: str(raw["name"]).isEmpty ? "未命名歌曲" : str(raw["name"]),
                     artists: artists, album: str(album["name"]),
                     coverURL: imageURL(album["url_cover"]),
                     durationMs: int(raw["duration"] ?? raw["duration_ms"]))
    }
    static func tracks(fromItems items: [Any]) -> [Track] {
        var seen = Set<String>(); var out: [Track] = []
        for item in items {
            let row = dict(item)
            let entity = dict(row["entity"])
            let raw = [dict(dict(entity["track_wrapper"])["track"]), dict(entity["track"]), dict(row["track"])]
                .first { !$0.isEmpty } ?? [:]
            if let t = track(raw), seen.insert(t.id).inserted { out.append(t) }
        }
        return out
    }
}
