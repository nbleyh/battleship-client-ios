import Foundation

/// URLSession-based port of the Android `RetrofitClient` / `BattleshipServer`
/// interface. Talks to the same live REST backend, so the JSON wire format
/// (field names, date format) must match the Java `Gson` config exactly.
actor BattleshipAPI {
    static let shared = BattleshipAPI()

    private let baseURL = "https://www.echoshapes.com/battleship/rest/"
    private let session: URLSession
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(session: URLSession = BattleshipAPI.makeSession()) {
        self.session = session

        // Wire format only — the server pins its own timezone to UTC
        // (date_default_timezone_set('UTC')) and sends/expects naive
        // "yyyy-MM-dd HH:mm:ss" strings with no zone info, so this must
        // parse/format as UTC to match, not the device's zone. Converting to
        // the device's current zone for *display* happens separately,
        // downstream, wherever a date gets shown to the user (e.g.
        // GamesListView) — never here.
        let formatter = DateFormatter()
        formatter.dateFormat = Constants.dateFormat
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .formatted(formatter)
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .formatted(formatter)
        self.decoder = dec
    }

    func register(_ player: Player) async throws -> Player {
        try await perform("player", method: "POST", body: player)
    }

    func updatePlayer(_ player: Player) async throws -> Player {
        try await perform("player", method: "PUT", body: player)
    }

    func getPlayer(named name: String) async throws -> Player {
        try await perform("player/\(encodedPathComponent(name))", method: "GET")
    }

    func getPlayers() async throws -> [Player] {
        try await perform("player/list", method: "GET")
    }

    func getCoins(for playerName: String) async throws -> Int {
        let response: CoinsResponse = try await perform("player/\(encodedPathComponent(playerName))/coins", method: "GET")
        return response.coins
    }

    /// Negative to spend, positive to credit — mirrors Android's `processUpdateCoins`.
    func updateCoins(for playerName: String, delta: Int) async throws -> Int {
        struct Body: Encodable { let delta: Int }
        let response: CoinsResponse = try await perform("player/\(encodedPathComponent(playerName))/coins", method: "PUT", body: Body(delta: delta))
        return response.coins
    }

    /// App Store Guideline 5.1.1(v): account creation requires an in-app way
    /// to delete that account again.
    func deletePlayer(named name: String) async throws {
        let _: DeletedResponse = try await perform("player/\(encodedPathComponent(name))", method: "DELETE")
    }

    /// All three specials, defaulting to 0 for any the player's never bought.
    func getArsenal(for playerName: String) async throws -> [String: Int] {
        try await perform("player/\(encodedPathComponent(playerName))/arsenal", method: "GET")
    }

    /// `.buy`/`.sell` (Account tab) move coins and the arsenal count together;
    /// `.consume` (firing a power-up in a game) only decrements the count —
    /// the server is authoritative on both the price and which action is
    /// valid when (e.g. rejecting a buy without enough coins).
    func adjustArsenal(for playerName: String, special: SpecialType, action: ArsenalAction) async throws -> (coins: Int, count: Int) {
        struct Body: Encodable { let action: String }
        let response: ArsenalActionResponse = try await perform(
            "player/\(encodedPathComponent(playerName))/arsenal/\(special.rawValue)",
            method: "PUT",
            body: Body(action: action.rawValue)
        )
        return (response.coins, response.count)
    }

    func getBonusCode(for playerName: String) async throws -> String {
        let response: BonusCodeResponse = try await perform("player/\(encodedPathComponent(playerName))/bonus", method: "GET")
        return response.bonus_code
    }

    /// Returns the redeemer's new coin balance on success. On failure, inspect
    /// the thrown `APIError`'s `isSelfBonusRedeem`/`isBonusAlreadyRedeemed`/
    /// `isNotFound` to tell apart why (see `AccountViewModel.redeemBonusCode`).
    func redeemBonusCode(for playerName: String, code: String) async throws -> Int {
        struct Body: Encodable { let code: String }
        let response: CoinsResponse = try await perform(
            "player/\(encodedPathComponent(playerName))/bonus",
            method: "POST",
            body: Body(code: code)
        )
        return response.coins
    }

    func getGames(for playerName: String) async throws -> [Game] {
        try await perform("game/list/\(encodedPathComponent(playerName))", method: "GET")
    }

    func getGame(_ id: Int) async throws -> Game {
        try await perform("game/\(id)", method: "GET")
    }

    func startGame(_ game: Game) async throws -> Game {
        try await perform("game/", method: "POST", body: game)
    }

    func processTurn(_ game: Game) async throws -> Game {
        try await perform("game", method: "PUT", body: game)
    }

    private func encodedPathComponent(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    /// Defense in depth, not the fix for the Games-list staleness bug (that
    /// turned out to be `Game`'s `Equatable`/`Hashable` — see `Game.swift`).
    /// `URLSession.shared` carries `URLSessionConfiguration.default`'s
    /// `URLCache`; a dedicated session with `urlCache = nil` removes it
    /// outright rather than relying solely on each request's
    /// `.reloadIgnoringLocalCacheData`, in case a future response ever grows
    /// real cache-control headers server-side.
    private static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }

    private func perform<Response: Decodable>(_ path: String, method: String, body: Encodable? = nil) async throws -> Response {
        guard let url = URL(string: baseURL + path) else { throw APIError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // Belt-and-suspenders on top of `makeSession()`'s cache-less
        // `URLSessionConfiguration`: an explicit request-level bypass, plus
        // a `Cache-Control` header in case anything between here and the
        // server (a proxy, a CDN) is caching GETs despite the server itself
        // sending no cache-control/validator headers of its own.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do {
                request.httpBody = try encoder.encode(body)
            } catch {
                throw APIError.encoding(error)
            }
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw APIError.http(status: http.statusCode) }

        do {
            return try decoder.decode(Response.self, from: data)
        } catch {
            throw APIError.decoding(error)
        }
    }
}

/// Wire shape of GET/PUT .../coins: {"coins": N}.
private struct CoinsResponse: Decodable {
    let coins: Int
}

/// Wire shape of DELETE .../player/{name}: {"deleted": true}.
private struct DeletedResponse: Decodable {
    let deleted: Bool
}

/// Wire shape of PUT .../arsenal/{special}: {"coins": N, "count": N}.
private struct ArsenalActionResponse: Decodable {
    let coins: Int
    let count: Int
}

/// Wire shape of GET .../bonus: {"bonus_code": "AB12"}.
private struct BonusCodeResponse: Decodable {
    let bonus_code: String
}
