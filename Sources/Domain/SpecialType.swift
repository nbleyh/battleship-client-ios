import Foundation

/// The three power-ups the Account tab's store, GameView's icons, and
/// HelpView's descriptions all key off of — `rawValue` is the wire value
/// shared with the server's `arsenal` table (sent as the `special` path
/// segment, and the key names returned by GET .../arsenal).
enum SpecialType: String, CaseIterable, Identifiable {
    case doubleShot = "double_shot"
    case torpedo
    case megabomb

    var id: String { rawValue }

    /// Coin cost of one unit — both what the Account tab's buy/sell moves
    /// between the player's coin balance and arsenal count, and (via
    /// `ArsenalAction.consume` on the server) already paid for by the time a
    /// unit is fired in a game.
    var price: Int {
        switch self {
        case .doubleShot: return 1
        case .torpedo: return 4
        case .megabomb: return 8
        }
    }

    var priceLabel: String {
        switch self {
        case .doubleShot: return String(localized: "price_double_shot")
        case .torpedo: return String(localized: "price_torpedo")
        case .megabomb: return String(localized: "price_megabomb")
        }
    }
}

/// The three operations `BattleshipAPI.adjustArsenal` can send. "buy"/"sell"
/// move coins and arsenal count together (Account tab's store); "consume"
/// only decrements the arsenal count, used when a power-up is actually fired
/// in a game.
enum ArsenalAction: String {
    case buy
    case sell
    case consume
}
