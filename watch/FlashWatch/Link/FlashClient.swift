import Foundation

/// What went wrong talking to Flash, said the way the watch says it.
enum LinkError: LocalizedError, Equatable {
    case badAddress
    case badCode
    case unreachable(String)
    case signedOut
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .badAddress:
            return "That address doesn't look right. It's shown under Watch in Flash on your computer."
        case .badCode:
            return "A pairing code is six digits."
        case .unreachable(let host):
            return "Can't reach Flash at \(host). Is it running, with the network on?"
        case .signedOut:
            return "This watch was signed out of Flash."
        case .refused(let why):
            return why
        }
    }
}

/// A computer running Flash, and this watch's key to it. A watch can be
/// paired with several; it talks to one at a time.
struct Pairing: Equatable, Codable, Identifiable {
    /// Its own, so it stays the same one when its addresses change.
    var id = UUID().uuidString
    /// The address that answered last: tried first.
    var address: String
    /// Every address Flash is known at: on the Wi-Fi, and its public link.
    var addresses: [String]
    var key: String
    // Optional so existing pairings decode unchanged.
    var tunnelAddress: String? = nil
}

/// Requests to Flash's own web API, as a signed-in device.
///
/// The watch sends its key in a header of its own, since it keeps no
/// cookies, and the same JSON the web page sends.
struct FlashClient {
    /// What the list of signed-in devices on the computer names it by.
    static let agent = "FlashDevice/1.0 watchOS"
    static let defaultPort = 7433

    let base: String
    let key: String
    /// How long a request may take before the address counts as down.
    var timeout: TimeInterval = 10

    init(base: String, key: String = "", timeout: TimeInterval = 10) {
        self.base = base
        self.key = key
        self.timeout = timeout
    }

    /// The same, for a request that takes its time, such as starting
    /// the computer's tunnel.
    var slow: FlashClient { FlashClient(base: base, key: key, timeout: 150) }

    static func hostOf(_ address: String) -> String {
        URLComponents(string: address)?.host ?? address
    }

    /// Show the port when a Funnel had to use 8443 or 10000.
    static func displayAddress(_ address: String) -> String {
        guard let parts = URLComponents(string: address), let host = parts.host else { return address }
        return parts.port.map { "\(host):\($0)" } ?? host
    }

    /// Cellular radio startup, DNS and a new TLS connection often need more
    /// than the short local Wi-Fi probe. Never give a known tunnel only 3s.
    static func probeTimeout(_ address: String, tunnel: String?) -> TimeInterval {
        if address == tunnel { return 15 }
        return address.hasPrefix("https://") ? 10 : 3
    }

    /// Whether ADDRESS is on the network here, rather than the internet.
    static func isLocal(_ address: String) -> Bool {
        !isTailnet(address) && onNetwork(hostOf(address))
    }

    /// 100.64/10 and .ts.net need a tailnet client, unless the host has
    /// explicitly confirmed an HTTPS Funnel. A DNS name is not proof.
    static func isTailnet(_ address: String) -> Bool {
        let host = hostOf(address).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if host.hasSuffix(".ts.net") { return true }
        let parts = host.split(separator: ".")
        guard parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }),
              parts[0] == "100", let second = UInt8(parts[1]) else { return false }
        return (64...127).contains(second)
    }

    /// The iPhone's Tailscale badge marks a saved tailnet route. A Watch
    /// cannot infer that it can use a private route from the name alone.
    /// Explicitly confirmed Funnel routes are distinguished in the label.
    static func tailnetBadgeLabel(_ pairing: Pairing) -> String? {
        let routes = ([pairing.address] + pairing.addresses).filter(isTailnet)
        guard !routes.isEmpty else { return nil }
        if let tunnel = pairing.tunnelAddress, routes.contains(tunnel) {
            return "Tailscale Funnel configured; cellular access not verified"
        }
        return "Tailscale address saved; a private route requires Tailscale"
    }

    static func routeLabel(_ address: String, tunnel: String?) -> String {
        if address == tunnel { return "Flash tunnel" }
        if isTailnet(address) {
            return address.hasPrefix("https://") ? "Tailscale (Funnel not verified)" : "Private Tailscale"
        }
        if isLocal(address) { return "On your Wi-Fi" }
        return "HTTPS address (not verified)"
    }

    /// Last answering route first; then the managed tunnel, rather than
    /// waiting through every stale/private address before reaching it.
    static func routeOrder(_ pairing: Pairing) -> [String] {
        var order: [String] = []
        for address in [pairing.address] + [pairing.tunnelAddress].compactMap({ $0 }) + pairing.addresses {
            if !address.isEmpty && !order.contains(address) { order.append(address) }
        }
        return order
    }

    private static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 150
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        return config
    }

    private static let session = URLSession(configuration: configuration())
    private static let probeSession: URLSession = {
        let config = configuration()
        config.timeoutIntervalForResource = 22
        config.timeoutIntervalForRequest = 20
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    /// The host's routine state refresh can signal a newly opened or closed
    /// tunnel immediately. Fetch the authoritative addresses, don't treat
    /// a state hint from an older host as proof of a public endpoint.
    static func tunnelHint(_ state: JSON) -> String? {
        let tunnel = state["status"]["tunnel"]
        guard !tunnel.object.isEmpty else { return nil }
        let status = tunnel["state"].string
        guard status == "on" else {
            return ["off", "failed"].contains(status) ? "" : nil
        }
        guard let address = try? normalized(tunnel["url"].string),
              address.hasPrefix("https://") else { return nil }
        return address
    }

    /// Where Flash is, from what was typed: "192.168.1.20", a name, or
    /// the whole link. Plain addresses on the network get Flash's own
    /// port; a name on the internet is the tunnel, over HTTPS.
    static func normalized(_ typed: String) throws -> String {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
        guard !text.isEmpty else { throw LinkError.badAddress }
        if !text.contains("://") {
            let host = text.split(separator: "/").first.map(String.init) ?? text
            let name = host.split(separator: ":").first.map(String.init) ?? host
            text = (onNetwork(name) ? "http://" : "https://") + text
        }
        guard var parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty
        else { throw LinkError.badAddress }
        if scheme == "http", parts.port == nil, onNetwork(host) {
            parts.port = defaultPort
        }
        parts.path = ""
        parts.query = nil
        parts.fragment = nil
        guard let url = parts.string else { throw LinkError.badAddress }
        return url
    }

    /// Whether HOST is a machine on this network rather than the internet.
    static func onNetwork(_ host: String) -> Bool {
        let name = host.lowercased()
        if name.hasSuffix(".local") || !name.contains(".") { return true }
        let numbers = name.split(separator: ".")
        return numbers.count == 4 && numbers.allSatisfy { UInt8($0) != nil }
    }

    /// The six digits in what was typed or dictated.
    static func code(_ typed: String) throws -> String {
        let digits = typed.filter { $0.isASCII && $0.isNumber }
        guard digits.count == 6 else { throw LinkError.badCode }
        return digits
    }

    // Requests -------------------------------------------------------

    /// The same real, authenticated API request used by the app, never
    /// a generic TCP reachability guess (watchOS restricts such probes).
    func probe() async throws {
        let state = try await call("/api/state?lite=1", body: nil, probing: true)
        guard !state["status"].object.isEmpty else {
            throw LinkError.refused("The address answered, but didn't return Flash's state.")
        }
    }

    func get(_ path: String) async throws -> JSON {
        try await call(path, body: nil)
    }

    func post(_ path: String, _ body: [String: Any]) async throws -> JSON {
        try await call(path, body: body)
    }

    /// One of the page's own commands, as the web page sends it.
    func command(_ name: String, arg: String = "", chat: String = "",
                 _ extra: [String: Any] = [:]) async throws -> JSON {
        var body: [String: Any] = ["name": name, "arg": arg]
        if !chat.isEmpty { body["chat"] = chat }
        body.merge(extra) { _, new in new }
        return try await post("/api/command", body)
    }

    /// Trades a pairing code for this watch's own key.
    func pair(code: String, name: String) async throws -> String {
        let answer = try await post("/api/pair", ["code": code, "name": name])
        let key = answer["key"].string
        guard !key.isEmpty else { throw LinkError.refused("Flash didn't give this watch a key.") }
        return key
    }

    private func call(_ path: String, body: [String: Any]?, probing: Bool = false) async throws -> JSON {
        guard let url = URL(string: base + path) else { throw LinkError.badAddress }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue(Self.agent, forHTTPHeaderField: "User-Agent")
        if !key.isEmpty {
            request.setValue(key, forHTTPHeaderField: "X-Flash-Device")
        }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await (probing ? Self.probeSession : Self.session).data(for: request)
        } catch let error as URLError {
            let endpoint = Self.displayAddress(base)
            let detail: String
            switch error.code {
            case .timedOut: detail = "timed out"
            case .cannotFindHost, .dnsLookupFailed: detail = "DNS lookup failed"
            case .notConnectedToInternet, .networkConnectionLost:
                detail = "network disconnected"
            case .cannotConnectToHost: detail = "connection refused"
            case .secureConnectionFailed, .serverCertificateUntrusted,
                 .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot:
                detail = "HTTPS certificate or secure connection failed"
            default: detail = "network error \(error.code.rawValue)"
            }
            throw LinkError.unreachable("\(endpoint) (\(detail))")
        } catch {
            throw LinkError.unreachable(Self.displayAddress(base))
        }
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        let json = JSON.parse(data)
        // Flash answers in JSON. Anything else came from something in
        // between, such as a tunnel's own page: never a sign-out, which
        // would make the watch forget its key.
        let fromFlash = (http?.value(forHTTPHeaderField: "Content-Type") ?? "")
            .lowercased().contains("json")
        let host = Self.displayAddress(base)
        guard fromFlash else {
            throw LinkError.refused(
                "Something other than Flash answered at \(host) (\(status)). If it's a tunnel, check that it points at Flash on your computer.")
        }
        if status == 403, json["error"].string == "forbidden" {
            if key.isEmpty {
                throw LinkError.refused("Flash turned this watch away. Check the address.")
            }
            throw LinkError.signedOut
        }
        guard (200..<300).contains(status) else {
            let said = json["error"].string
            throw LinkError.refused(said.isEmpty ? "Flash answered with an error (\(status))." : said)
        }
        return json
    }
}
