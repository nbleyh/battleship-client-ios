import Foundation

/// Drives the Account tab: the arsenal store table (buy/sell coins <->
/// specials) and account deletion (moved here from HelpView).
@MainActor
final class AccountViewModel: ObservableObject {
    @Published private(set) var arsenal: [SpecialType: Int] = [:]
    @Published var errorMessage: String?

    @Published var showDeleteConfirmation = false
    @Published var isDeletingAccount = false
    @Published var deleteErrorMessage: String?

    @Published private(set) var myBonusCode: String?
    @Published var bonusCodeInput: String = ""
    @Published var isRedeemingBonusCode = false
    @Published var bonusRedeemErrorMessage: String?
    @Published var bonusRedeemSuccessMessage: String?

    private let api = BattleshipAPI.shared
    private weak var appState: AppState?

    func configure(appState: AppState) {
        self.appState = appState
    }

    func refresh() async {
        guard let name = appState?.player?.name else { return }
        guard let fetched = try? await api.getArsenal(for: name) else { return }
        arsenal = Dictionary(uniqueKeysWithValues: fetched.compactMap { key, value in
            SpecialType(rawValue: key).map { ($0, value) }
        })
        myBonusCode = try? await api.getBonusCode(for: name)
    }

    func redeemBonusCode() async {
        guard let name = appState?.player?.name else { return }
        let code = bonusCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.count == 4 else {
            bonusRedeemErrorMessage = String(localized: "bonus_code_invalid_length_error")
            return
        }
        isRedeemingBonusCode = true
        bonusRedeemErrorMessage = nil
        bonusRedeemSuccessMessage = nil
        do {
            let newCoins = try await api.redeemBonusCode(for: name, code: code)
            appState?.setCoins(newCoins)
            bonusCodeInput = ""
            bonusRedeemSuccessMessage = String(localized: "bonus_code_redeemed_success")
        } catch let error as APIError where error.isSelfBonusRedeem {
            bonusRedeemErrorMessage = String(localized: "bonus_code_self_error")
        } catch let error as APIError where error.isBonusAlreadyRedeemed {
            bonusRedeemErrorMessage = String(localized: "bonus_code_already_redeemed_error")
        } catch let error as APIError where error.isNotFound {
            bonusRedeemErrorMessage = String(localized: "bonus_code_not_found_error")
        } catch {
            bonusRedeemErrorMessage = String(localized: "app_error")
        }
        isRedeemingBonusCode = false
    }

    func count(for special: SpecialType) -> Int {
        arsenal[special] ?? 0
    }

    func canBuy(_ special: SpecialType) -> Bool {
        (appState?.coins ?? 0) >= special.price
    }

    func canSell(_ special: SpecialType) -> Bool {
        count(for: special) > 0
    }

    func buy(_ special: SpecialType) async {
        guard canBuy(special), let name = appState?.player?.name else { return }
        await adjust(special, name: name, action: .buy)
    }

    func sell(_ special: SpecialType) async {
        guard canSell(special), let name = appState?.player?.name else { return }
        await adjust(special, name: name, action: .sell)
    }

    private func adjust(_ special: SpecialType, name: String, action: ArsenalAction) async {
        guard let result = try? await api.adjustArsenal(for: name, special: special, action: action) else {
            errorMessage = String(localized: "app_error")
            return
        }
        arsenal[special] = result.count
        appState?.setCoins(result.coins)
    }

    func deleteAccount() async {
        isDeletingAccount = true
        do {
            try await appState?.deleteAccount()
        } catch {
            deleteErrorMessage = String(localized: "app_error")
        }
        isDeletingAccount = false
    }
}
