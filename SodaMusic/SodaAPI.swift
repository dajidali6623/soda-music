import Foundation
import CryptoKit

/// 汽水音乐非官方接口客户端（原型）。
/// 协议事实参考 MIT 开源插件 xTreeRoot/mygo-music-soda 的公开说明，代码为独立实现。
/// 接口随时可能变更或触发风控，见 README 风险说明。
final class SodaAPI {
    static let shared = SodaAPI()
    private let accountBase = "https://api.qishui.com"
    private let appID = "386088"
    private let clientVersion = "3.7.0"
    private let defaults = UserDefaults.standard

    // MARK: 设备注册（匿名实例，扫码登录与 PC 接口共用）
    var deviceID: String { defaults.string(forKey: "soda.deviceID") ?? "" }
    var installID: String { defaults.string(forKey: "soda.installID") ?? "" }
    var isRegistered: Bool { !deviceID.isEmpty && !installID.isEmpty }

    func registerDeviceIfNeeded() async throws {
        if isRegistered { return }
        let uuid = UUID().uuidString.lowercased()
        let query: [String: String] = [
            "aid": appID, "app_name": "luna_pc", "device_platform": "windows",
            "version_name": clientVersion, "version_code": "30070000",
            "cdid": uuid, "channel": "official",
        ]
        let data = try await rawRequest(path: "/service/2/desktop/device_register/", query: query,
                                        body: ["header": ["device_id": 0, "install_id": 0, "cdid": uuid] as [String: Any]] as [String: Any],
                                        cookies: [:])
        let device = J.dict(data["device_id"] != nil ? data : J.dict(data["data"]))
        let did = J.str(device["device_id"]); let iid = J.str(device["install_id"])
        guard !did.isEmpty, !iid.isEmpty else { throw SodaError.message("设备初始化失败，接口可能已变更") }
        defaults.set(did, forKey: "soda.deviceID")
        defaults.set(iid, forKey: "soda.installID")
    }

    // MARK: 会话 Cookie（扫码登录后由 WKWebView 交回，存 Keychain 更佳，原型存 UserDefaults 并注明）
    var cookies: [String: String] {
        get { defaults.dictionary(forKey: "soda.cookies") as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: "soda.cookies") }
    }
    var isLoggedIn: Bool { cookies["sessionid"] != nil || cookies["sessionid_ss"] != nil }
    func logout() { cookies = [:] }

    // MARK: 基础请求
    private func rawRequest(path: String, query: [String: String], body: [String: Any]?,
                            cookies jar: [String: String], extraHeaders: [String: String] = [:]) async throws -> [String: Any] {
        var comps = URLComponents(string: accountBase + path)!
        comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = body == nil ? "GET" : "POST"
        req.setValue("LunaPC/3.7.0(452316191)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if !jar.isEmpty {
            req.setValue(jar.map { "\($0.key)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        }
        for (k, v) in extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw SodaError.message("汽水请求失败：HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        // 16 位以上整数转字符串，避免 ID 精度丢失
        let text = String(decoding: data, as: UTF8.self)
        let fixed = text.replacingOccurrences(of: #"(?<![\d".])(\d{16,})(?![\d.])"#,
                                              with: "\"$1\"", options: .regularExpression)
        guard let obj = try JSONSerialization.jsonObject(with: Data(fixed.utf8)) as? [String: Any] else {
            throw SodaError.message("汽水响应格式无效")
        }
        let codes = [obj["status_code"], J.dict(obj["status_info"])["status_code"],
                     J.dict(obj["status_info"])["code"], obj["error_code"]].map { J.int($0) }
        if codes.contains(1000016) { throw SodaError.message("登录已过期，请重新扫码登录") }
        if codes.contains(2046) { throw SodaError.message("汽水要求额外安全验证，请先在官方 App 完成验证") }
        if let code = codes.first(where: { $0 != 0 }) {
            throw SodaError.message("汽水拒绝了本次请求（错误码 \(code)）")
        }
        return obj
    }

    /// PC 客户端合同：查询参数 + 正文 MD5 摘要头
    private func pcRequest(path: String, body: [String: Any]) async throws -> [String: Any] {
        try await registerDeviceIfNeeded()
        let query: [String: String] = [
            "aid": appID, "app_name": "luna_pc", "region": "cn", "geo_region": "cn",
            "os_region": "cn", "device_id": deviceID, "iid": installID, "fp": deviceID,
            "version_name": clientVersion, "version_code": "30070000", "channel": "official",
            "build_mode": "master", "ac": "wifi", "tz_name": "Asia/Shanghai",
            "device_platform": "windows", "device_type": "Windows", "os_version": "Windows 10",
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: body)
        let stub = Insecure.MD5.hash(data: bodyData).map { String(format: "%02X", $0) }.joined()
        return try await rawRequest(path: path, query: query, body: body, cookies: cookies, extraHeaders: [
            "X-SS-STUB": stub, "X-Luna-Background-Type": "foreground",
            "X-Luna-Is-Background-Req": "0", "X-Luna-Is-Local-User": "0",
        ])
    }

    // MARK: 推荐（播放推荐 / 熟悉 / 新鲜）
    private var feedCount = 0
    private var playedIDs: [String] = []
    func recommendedTracks(mode: String?) async throws -> [Track] {
        guard isLoggedIn else { throw SodaError.message("请先扫码登录") }
        var body: [String: Any] = [
            "played_media": playedIDs.map { ["type": "track", "media_id": $0, "duration": 0, "played_mills": -1] },
            "is_first_request": feedCount == 0, "is_did_first_request": false,
            "feed_counts": ["mix_session_count": feedCount + 1],
        ]
        if let mode { body["feed_preference"] = ["preference_mode": mode] }
        let data = try await pcRequest(path: "/luna/pc/feed/song-tab", body: body)
        feedCount += 1
        let tracks = J.tracks(fromItems: J.arr(data["items"]))
        playedIDs = Array((playedIDs + tracks.map(\.id)).suffix(30))
        return tracks
    }

    // MARK: 我的歌单（自建/收藏/系统，含喜欢）
    func myPlaylists() async throws -> [Playlist] {
        guard isLoggedIn else { throw SodaError.message("请先扫码登录") }
        let data = try await pcRequest(path: "/luna/pc/me/playlist", body: ["count": 100])
        let rows = J.arr(data["playlists"] ?? data["items"] ?? J.dict(data["data"])["playlists"])
        return rows.compactMap { item in
            let p = J.dict(J.dict(item)["playlist"].map { $0 } ?? item)
            let id = J.str(p["id"]); guard !id.isEmpty else { return nil }
            let type = J.int(p["type"])
            let kind = [2, 3, 11].contains(type) ? "自建" : (type == 1 ? "系统" : "收藏")
            return Playlist(id: id, title: J.str(p["title"]).isEmpty ? J.str(p["name"]) : J.str(p["title"]),
                            coverURL: J.imageURL(p["url_cover"] ?? p["cover"]),
                            trackCount: J.int(p["count_tracks"]), kind: kind)
        }
    }

    func playlistTracks(id: String) async throws -> [Track] {
        let data = try await pcRequest(path: "/luna/pc/playlist/detail",
                                       body: ["playlist_id": id, "count": 100])
        let items = J.arr(data["media_resources"] ?? data["items"] ?? J.dict(data["playlist"])["media_resources"])
        return J.tracks(fromItems: items)
    }

    func setLiked(trackID: String, on: Bool) async throws {
        _ = try await pcRequest(path: "/luna/pc/me/collection/media" + (on ? "" : "/delete"),
                                body: ["media": [["id": trackID, "type": "track"]]])
    }

    // MARK: 播放授权
    struct Playback { let url: URL; let encrypted: Bool; let contentKeyHex: String?; let isTrial: Bool }
    func playback(track: Track) async throws -> Playback {
        let data = try await rawRequest(path: "/luna/track",
            query: ["aid": appID, "track_id": track.id, "media_type": "track", "device_platform": "web"],
            body: nil, cookies: cookies)
        let modelText = J.str(J.dict(data["track_player"])["video_model"])
        guard let model = (try? JSONSerialization.jsonObject(with: Data(modelText.utf8))) as? [String: Any] else {
            throw SodaError.message("汽水没有返回播放信息")
        }
        let fullMs = track.durationMs
        let modelMs = J.int(model["video_duration"]) * 1000
        let isTrial = fullMs > 0 && modelMs > 0 && modelMs + 2000 < fullMs
        let variants = J.dict(model["video_list"]).values.map { J.dict($0) }.filter { row in
            let meta = J.dict(row["video_meta"])
            return J.str(meta["codec_type"]) == "aac" && J.str(row["main_url"]).hasPrefix("https://")
        }.sorted { J.int(J.dict($0["video_meta"])["bitrate"]) < J.int(J.dict($1["video_meta"])["bitrate"]) }
        guard let best = variants.last, let url = URL(string: J.str(best["main_url"])) else {
            throw SodaError.message("这首歌暂时没有可用的 AAC 音频")
        }
        let encrypt = J.dict(best["encrypt_info"])
        let encrypted = (encrypt["encrypt"] as? Bool) == true
        return Playback(url: url, encrypted: encrypted,
                        contentKeyHex: encrypted ? Self.decodeContentKey(J.str(encrypt["spade_a"])) : nil,
                        isTrial: isTrial)
    }

    /// spade_a 内容密钥解封装（算法事实参考 MIT 插件说明，独立实现）
    static func decodeContentKey(_ value: String) -> String? {
        guard let data = Data(base64Encoded: value), data.count >= 4 else { return nil }
        let bytes = [UInt8](data)
        let padding = Int(bytes[0] ^ bytes[1] ^ bytes[2]) - 48
        guard padding >= 0, padding + 2 < bytes.count else { return nil }
        let payload = Array(bytes[1..<(bytes.count - padding)])
        var plain = ""
        for (index, byte) in payload.enumerated() {
            let bits = index.nonzeroBitCount
            var decoded = Int(byte ^ (index < 2 ? [250, 85][index] : payload[index - 2])) - bits - 21
            while decoded < 0 { decoded += 255 }
            plain.append(Character(UnicodeScalar(UInt8(decoded % 256))))
        }
        guard let first = plain.first, let skip = Int(String(first), radix: 36),
              plain.count > skip + 1 else { return nil }
        let key = String(plain.dropFirst().dropLast(skip))
        return key.count == 32 ? key.lowercased() : nil
    }
}
