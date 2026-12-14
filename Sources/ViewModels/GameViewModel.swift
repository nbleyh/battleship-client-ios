import Foundation
import UIKit

/// Drives a single game screen. Combines what Android split across
/// `MasterGameActivity` (shared board/timer logic), `PlayerGameActivity`
/// (remote opponent via REST + push), `ComputerGameActivity` (local AI
/// opponent), and `OpponentThread` (the AI's delayed move) into one view
/// model parameterized by an opponent driver.
@MainActor
final class GameViewModel: ObservableObject {
    enum Driver {
        case computer(Computer)
        case remote
    }

    @Published private(set) var game: Game
    @Published var me: Player
    @Published var actionText = String(localized: "your_turn")
    @Published var actionIsRed = false
    @Published var showOverviewButton = false
    @Published var isTargetGridEnabled = false
    @Published var isTimerVisible = false
    /// 1.0 at turn start, ticking down to 0.0 over the 15s turn limit.
    @Published var timerFraction: Double = 1.0
    /// nil until the initial fetch resolves — the icon stays hidden rather
    /// than momentarily showing greyed-out-for-0 before the real balance loads.
    @Published private(set) var coins: Int?
    /// How many units of each power-up `me` currently owns — bought ahead of
    /// time via the Account tab's store. Gates whether a power-up can be
    /// selected at all (see `canDoubleShot`/`canTorpedo`/`canMegabomb`), in
    /// place of a coin-balance check.
    @Published private(set) var arsenal: [SpecialType: Int] = [:]
    /// Toggled by tapping the (enabled) double-shot icon — see `toggleDoubleShot()`.
    /// While selected: the icon gets a bold red border, and `tapTargetCell` lets the
    /// first of those 2 shots fall through without ending the turn. The running
    /// turn timer is left untouched. The arsenal unit is actually spent only once
    /// the turn that used it ends (see `spendSelectedPowerupIfAny()`) — not here,
    /// so toggling it back off before firing costs nothing.
    @Published var isDoubleShotSelected = false
    /// Toggled by tapping the torpedo icon — see `toggleTorpedo()`. Mutually
    /// exclusive with double-shot (selecting one clears the other): tapping a
    /// target cell while this is set fires `fireTorpedo` instead of a normal
    /// single shot, and always ends the turn immediately afterwards (unlike
    /// double-shot, there's no second tap to wait for).
    @Published var isTorpedoSelected = false
    /// Toggled by tapping the megabomb icon — see `toggleMegabomb()`. Mutually
    /// exclusive with double-shot and torpedo: tapping a target cell while
    /// this is set fires `fireMegabomb` instead, revealing the tapped cell
    /// plus its up to 8 surrounding cells, and always ends the turn
    /// immediately afterwards.
    @Published var isMegabombSelected = false
    private var shotsFiredThisTurn = 0
    /// True from the moment a fired shot's turn-ending PUT is dispatched
    /// until its response (or failure) is applied. A poll tick or push that
    /// lands inside that window would otherwise fetch/deliver the
    /// still-stale pre-PUT game (my turn, none of the just-fired turns) and
    /// `refresh(with:)` would unconditionally stomp the correct optimistic
    /// local state with it — reverting the turn and erasing the fired
    /// cells. Most likely to actually bite with megabomb, whose bigger
    /// payload and concurrent arsenal-consume call widen the race window.
    private var isAwaitingTurnResult = false

    /// Double-shot/torpedo/megabomb only make sense against a real opponent —
    /// a computer game never round-trips through the server to spend arsenal
    /// against.
    var isRemoteGame: Bool { if case .remote = driver { true } else { false } }
    /// Bottom-left icon: visible for the whole time it's actually my turn,
    /// in a remote game.
    var showDoubleShotIcon: Bool { isRemoteGame && isTargetGridEnabled }
    var showTorpedoIcon: Bool { isRemoteGame && isTargetGridEnabled }
    var showMegabombIcon: Bool { isRemoteGame && isTargetGridEnabled }
    var canDoubleShot: Bool { (arsenal[.doubleShot] ?? 0) > 0 }
    var canTorpedo: Bool { (arsenal[.torpedo] ?? 0) > 0 }
    var canMegabomb: Bool { (arsenal[.megabomb] ?? 0) > 0 }
    /// Drives the icon's greyed-out look — distinct from `canDoubleShot`
    /// (which only gates turning it *on*): once a shot's been fired this
    /// turn, `toggleDoubleShot()` no-ops either way, so the icon should look
    /// disabled even while still selected (bordered) for the second shot.
    var doubleShotIconEnabled: Bool { canDoubleShot && shotsFiredThisTurn == 0 }
    var torpedoIconEnabled: Bool { canTorpedo && shotsFiredThisTurn == 0 }
    var megabombIconEnabled: Bool { canMegabomb && shotsFiredThisTurn == 0 }

    let opponent: Player?

    private let driver: Driver
    private let api = BattleshipAPI.shared
    private var timerTask: Task<Void, Never>?
    private var updatesTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    /// Wired up post-init via `configure(appState:)`, since `@EnvironmentObject`
    /// isn't available inside a View's `init`.
    private var onGameFinished: (Player) -> Void = { _ in }
    private var onGamePersisted: (Game) -> Void = { _ in }

    init(game: Game, me: Player, driver: Driver) {
        var g = game
        g.calculateFieldValues()
        self.game = g
        self.me = me
        self.opponent = g.opponent(of: me)
        self.driver = driver
    }

    /// Reflects a finished game's updated play/win count and any freshly
    /// persisted game state back into the shared app-level state.
    func configure(appState: AppState) {
        onGameFinished = { [weak appState] updatedMe in
            appState?.player = updatedMe
        }
        onGamePersisted = { [weak appState] game in
            appState?.upsert(game)
        }
    }

    func start() {
        if game.isFinished {
            actionText = game.isPlayerWinner(me) ? String(localized: "you_won") : String(localized: "you_lost")
            showOverviewButton = true
            isTargetGridEnabled = false
        } else if game.isPlayerTurn(me) {
            isTargetGridEnabled = true
            beginTurnTimer()
        } else {
            actionText = String(format: NSLocalizedString("opponent_turn_in_progress", comment: ""), opponentName)
            actionIsRed = true
            isTargetGridEnabled = false
        }

        if case .remote = driver {
            subscribeToUpdates()
            beginPolling()
        }
        // Header shown for every game, not just remote ones — matches
        // MainTabView's "name: N Coins" bar (TabedActivity on Android).
        loadCoins()
        loadArsenal()
    }

    /// Refreshed whenever the turn flips back to me (see `refresh(with:)`)
    /// too, not just once at `start()` — the balance can change between
    /// turns (e.g. a purchase made from the Account tab between games).
    private func loadCoins() {
        Task { [weak self] in
            guard let self else { return }
            self.coins = try? await self.api.getCoins(for: self.me.name)
        }
    }

    /// Same idea as `loadCoins()`, for the arsenal counts that gate the
    /// power-up icons.
    private func loadArsenal() {
        Task { [weak self] in
            guard let self else { return }
            guard let fetched = try? await self.api.getArsenal(for: self.me.name) else { return }
            self.arsenal = Dictionary(uniqueKeysWithValues: fetched.compactMap { key, value in
                SpecialType(rawValue: key).map { ($0, value) }
            })
        }
    }

    func stop() {
        timerTask?.cancel()
        updatesTask?.cancel()
        pollTask?.cancel()
    }

    private var opponentName: String { opponent?.name ?? String(localized: "opponent_fallback_name") }

    // MARK: - Board rendering

    /// Image for one of "my" cells (my ships, hit by the opponent).
    func myGridImage(x: Int, y: Int) -> String {
        guard let opponent else {
            return game.ships(for: me).contains(Ship(x: x, y: y)) ? "Ship" : "Fog"
        }
        let opponentTurns = game.turns(for: opponent)
        guard let matching = opponentTurns.last(where: { $0.x == x && $0.y == y }) else {
            return game.ships(for: me).contains(Ship(x: x, y: y)) ? "Ship" : "Fog"
        }
        let value = game.isHit(matching, by: opponent)
        let isLast = opponentTurns.last?.x == x && opponentTurns.last?.y == y
        return Self.imageName(for: value, stroked: isLast)
    }

    /// Image for one of the opponent-facing target cells (my shots).
    func targetGridImage(x: Int, y: Int) -> String {
        let myTurns = game.turns(for: me)
        guard let matching = myTurns.last(where: { $0.x == x && $0.y == y }) else {
            return "Fog"
        }
        let value = game.isHit(matching, by: me)
        let isLast = myTurns.last?.x == x && myTurns.last?.y == y
        return Self.imageName(for: value, stroked: isLast)
    }

    private static func imageName(for value: Int, stroked: Bool) -> String {
        if value == 9 { return stroked ? "ShipHitStroke" : "ShipHit" }
        return stroked ? "Waterdrop\(value)Stroke" : "Waterdrop\(value)"
    }

    // MARK: - Player actions

    func tapTargetCell(x: Int, y: Int) {
        guard isTargetGridEnabled else { return }
        guard !game.turns(for: me).contains(where: { $0.x == x && $0.y == y }) else { return }

        if isTorpedoSelected {
            fireTorpedo(row: x, startColumn: y)
            return
        }

        if isMegabombSelected {
            fireMegabomb(centerX: x, centerY: y)
            return
        }

        let turn = Turn(x: x, y: y)
        let value = game.fire(turn, by: me)
        if value == 9 {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        }

        if game.hits(for: me) == Constants.numShips {
            game.setWinner(me)
            finishGame(winner: me)
        } else if shouldEndTurnAfterShot() {
            endMyTurn()
        }
        // else: double-shot's first of 2 shots — this shot's visual update
        // above already happened; leave the grid (and timer) running for
        // the second one instead of ending the turn.
    }

    /// Torpedo: sweeps rightward along `row`, starting at (and including)
    /// `startColumn`, revealing each field until one is a ship hit (that
    /// field is revealed too, then the sweep stops there) or the row's right
    /// edge is reached. If nothing was hit going right, the rest of the row
    /// (the fields to the left of `startColumn`) is revealed too, so a
    /// torpedo that finds nothing always ends up revealing the complete row.
    /// Always ends the turn immediately — unlike double-shot, there's no
    /// second tap to wait for.
    private func fireTorpedo(row: Int, startColumn: Int) {
        var hitShip = false
        for column in startColumn..<Constants.numFields {
            if fireOrPeekCell(x: row, y: column) == 9 {
                hitShip = true
                break
            }
        }
        if !hitShip {
            for column in 0..<startColumn {
                fireOrPeekCell(x: row, y: column)
            }
        }
        if hitShip {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        }

        if game.hits(for: me) == Constants.numShips {
            game.setWinner(me)
            finishGame(winner: me)
        } else {
            endMyTurn()
        }
    }

    /// Megabomb: reveals the tapped cell plus its up to 8 surrounding cells
    /// (a 3x3 block centered on the tap, clipped at the board's edges/corners —
    /// hence "up to 8", not always exactly 8). Always ends the turn immediately,
    /// same as torpedo.
    private func fireMegabomb(centerX: Int, centerY: Int) {
        var hitShip = false
        for x in (centerX - 1)...(centerX + 1) {
            for y in (centerY - 1)...(centerY + 1) {
                guard x >= 0, x < Constants.numFields, y >= 0, y < Constants.numFields else { continue }
                if fireOrPeekCell(x: x, y: y) == 9 {
                    hitShip = true
                }
            }
        }
        if hitShip {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        }

        if game.hits(for: me) == Constants.numShips {
            game.setWinner(me)
            finishGame(winner: me)
        } else {
            endMyTurn()
        }
    }

    /// Fires a fresh shot at (x, y), unless it's already been fired at this
    /// game (by an earlier normal shot, or an earlier cell of this same
    /// torpedo sweep/megabomb blast) — in which case it's just read back
    /// without recording a duplicate `Turn` (which would otherwise double-count
    /// in `Game.hits(for:)`). Either way, returns the field's value (9 = ship).
    @discardableResult
    private func fireOrPeekCell(x: Int, y: Int) -> Int {
        if game.turns(for: me).contains(where: { $0.x == x && $0.y == y }) {
            return game.isHit(Turn(x: x, y: y), by: me)
        }
        return game.fire(Turn(x: x, y: y), by: me)
    }

    /// Whether firing at the cell just hit/missed should end the turn.
    /// Always true for one shot per turn — false after the first of 2 when
    /// double-shot is selected, so the turn continues for a second tap.
    private func shouldEndTurnAfterShot() -> Bool {
        shotsFiredThisTurn += 1
        return !isDoubleShotSelected || shotsFiredThisTurn >= 2
    }

    /// Toggled by tapping the double-shot icon. Turning it ON requires
    /// `canDoubleShot` and that no shot has been fired yet this turn; turning
    /// it back OFF is always allowed under the same "no shot fired yet" guard.
    /// The running turn timer is left untouched — toggling the icon doesn't
    /// reset or extend it. Selecting double-shot deselects torpedo — only one
    /// power-up can be active for a given turn.
    func toggleDoubleShot() {
        guard isTargetGridEnabled, shotsFiredThisTurn == 0 else { return }
        guard isDoubleShotSelected || canDoubleShot else { return }
        isDoubleShotSelected.toggle()
        if isDoubleShotSelected {
            isTorpedoSelected = false
            isMegabombSelected = false
        }
    }

    /// Same idea as `toggleDoubleShot()`, for the torpedo icon.
    func toggleTorpedo() {
        guard isTargetGridEnabled, shotsFiredThisTurn == 0 else { return }
        guard isTorpedoSelected || canTorpedo else { return }
        isTorpedoSelected.toggle()
        if isTorpedoSelected {
            isDoubleShotSelected = false
            isMegabombSelected = false
        }
    }

    /// Same idea as `toggleDoubleShot()`, for the megabomb icon.
    func toggleMegabomb() {
        guard isTargetGridEnabled, shotsFiredThisTurn == 0 else { return }
        guard isMegabombSelected || canMegabomb else { return }
        isMegabombSelected.toggle()
        if isMegabombSelected {
            isDoubleShotSelected = false
            isTorpedoSelected = false
        }
    }

    /// Consumes one arsenal unit of whichever power-up this turn used
    /// (mutually exclusive, so at most one of these ever actually fires —
    /// already paid for in coins when it was bought via the Account tab),
    /// then resets all selections for the next turn. Mirrors Android's
    /// `spendDoubleShotIfSelected()`, called from the same two places.
    private func spendSelectedPowerupIfAny() {
        let used: SpecialType?
        if isDoubleShotSelected {
            used = .doubleShot
        } else if isTorpedoSelected {
            used = .torpedo
        } else if isMegabombSelected {
            used = .megabomb
        } else {
            used = nil
        }

        if let used {
            // Optimistic local decrement so the icon's greyed-out state is
            // correct immediately, without waiting on the round-trip below.
            arsenal[used] = max(0, (arsenal[used] ?? 0) - 1)
            Task { [weak self] in
                guard let self else { return }
                _ = try? await self.api.adjustArsenal(for: self.me.name, special: used, action: .consume)
            }
        }
        isDoubleShotSelected = false
        isTorpedoSelected = false
        isMegabombSelected = false
        shotsFiredThisTurn = 0
    }

    /// Ends the local player's turn — either because they fired, or because
    /// the turn timer ran out (Android auto-ends the turn either way).
    private func endMyTurn() {
        cancelTurnTimer()
        spendSelectedPowerupIfAny()
        showOverviewButton = true
        isTargetGridEnabled = false
        actionText = String(format: NSLocalizedString("opponent_turn_in_progress", comment: ""), opponentName)
        actionIsRed = true

        switch driver {
        case .computer(let computer):
            Task {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await runComputerTurn(computer)
            }
        case .remote:
            if let opponent {
                game.setTurnStatus(opponent)
            }
            // Reflect the turn change in the Games list right away — waiting
            // for the PUT below to round-trip (or silently failing it) is
            // what left the list stuck showing "Your turn!" after firing.
            onGamePersisted(game)
            isAwaitingTurnResult = true
            Task {
                if let updated = try? await api.processTurn(game) {
                    var g = updated
                    g.calculateFieldValues()
                    game = g
                    onGamePersisted(game)
                }
                isAwaitingTurnResult = false
            }
        }
    }

    private func runComputerTurn(_ computer: Computer) async {
        let turn = computer.nextTurn()
        let value = game.fire(turn, by: computer.player)
        computer.update(x: turn.x, y: turn.y, value: value)
        if value == 9 {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        }

        if game.hits(for: computer.player) == Constants.numShips {
            game.setWinner(computer.player)
            finishGame(winner: computer.player)
        } else {
            isTargetGridEnabled = true
            actionText = String(localized: "your_turn")
            actionIsRed = false
            beginTurnTimer()
        }
    }

    private func finishGame(winner: Player) {
        showOverviewButton = true
        isTargetGridEnabled = false
        cancelTurnTimer()
        spendSelectedPowerupIfAny()
        if winner.name == me.name {
            actionText = String(localized: "congratulations_won")
            me.played += 1
            me.won += 1
        } else {
            actionText = String(localized: "you_lost")
            me.played += 1
        }
        onGameFinished(me)
        if case .remote = driver {
            // Same as endMyTurn: update the Games list immediately rather than
            // only after the PUT below completes (or fails silently).
            onGamePersisted(game)
            isAwaitingTurnResult = true
            Task {
                if let updated = try? await api.processTurn(game) {
                    onGamePersisted(updated)
                }
                isAwaitingTurnResult = false
                // The server credits the winner's coin as a side effect of the
                // processTurn PUT above — only safe to re-fetch the balance
                // once that's actually landed, or this would just re-read the
                // pre-win count. Without this, the header stays stale until
                // the screen is reopened.
                loadCoins()
            }
        }
    }

    // MARK: - Turn timer (15s per turn, matching GameCountDownTimer)

    private func beginTurnTimer() {
        isTimerVisible = true
        timerFraction = 1.0
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            let totalSteps = 600 // 15000ms / 25ms, matching the Android tick frequency
            for step in 1...totalSteps {
                try? await Task.sleep(nanoseconds: 25_000_000)
                if Task.isCancelled { return }
                self?.timerFraction = 1.0 - Double(step) / Double(totalSteps)
            }
            if !Task.isCancelled {
                self?.endMyTurn()
            }
        }
    }

    private func cancelTurnTimer() {
        timerTask?.cancel()
        timerTask = nil
        isTimerVisible = false
        timerFraction = 1.0
    }

    // MARK: - Remote updates (replaces UpdatedGameReceiver + push handling)

    private func subscribeToUpdates() {
        updatesTask = Task { [weak self] in
            for await updated in GameUpdateCenter.updates {
                guard let self, updated.gameId == self.game.gameId else { continue }
                self.refresh(with: updated)
            }
        }
    }

    /// Push is the fast path, but it depends on Firebase being configured and
    /// on APNs/FCM actually delivering to this device — neither is guaranteed.
    /// Without a fallback, an open game screen can be stuck forever showing
    /// "opponent's turn" even after the opponent has moved server-side. This
    /// re-fetches periodically so the screen catches up regardless of push.
    private func beginPolling() {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { return }
                guard let self else { return }
                if let updated = try? await self.api.getGame(self.game.gameId) {
                    // Only feed a genuinely-changed game into refresh(): it
                    // unconditionally re-applies the opponent's last turn
                    // (including a hit vibration), so calling it on every
                    // unchanged poll tick would re-vibrate/re-render
                    // needlessly — mirrors Android's PlayerGameActivity.pollCallback.
                    if let opponent,
                       updated.status != self.game.status
                        || updated.turns(for: opponent).count != self.game.turns(for: opponent).count {
                        self.refresh(with: updated)
                    }
                }
            }
        }
    }

    private func refresh(with updated: Game) {
        guard !game.isFinished else { return }
        // A poll/push landing while our own just-fired turn is still in
        // flight would otherwise deliver the pre-PUT game and stomp the
        // correct optimistic local state with stale data — see
        // `isAwaitingTurnResult`.
        guard !isAwaitingTurnResult else { return }
        // Now that this can be driven by polling and not just a "your turn"
        // push, an update may report no actual change (still the opponent's
        // turn) — only react to a turn change, or repeated polls would keep
        // stomping "Your turn!" and restarting the timer over the opponent's turn.
        let wasMyTurn = game.isPlayerTurn(me)
        var g = updated
        g.calculateFieldValues()
        game = g
        // Keep the Games list in sync while this screen is open — previously
        // only `finishGame` below did this, so an opponent's move that just
        // flipped the turn back to you (without ending the game) updated
        // this screen but left the list showing "opponent's turn" until the
        // next unrelated refresh caught up.
        onGamePersisted(g)

        if let opponent, let lastOpponentTurn = g.turns(for: opponent).last {
            let value = g.isHit(lastOpponentTurn, by: opponent)
            if value == 9 {
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            }
        }

        if g.isFinished {
            finishGame(winner: g.isPlayerWinner(me) ? me : (opponent ?? me))
        } else if !wasMyTurn && g.isPlayerTurn(me) {
            isTargetGridEnabled = true
            actionText = String(localized: "your_turn")
            actionIsRed = false
            showOverviewButton = true
            beginTurnTimer()
            loadCoins()
            loadArsenal()
        }
    }
}
