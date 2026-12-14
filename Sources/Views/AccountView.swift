import SwiftUI

/// The Account tab: a store table (same visual design as `RankingView`) for
/// trading coins for arsenal units of each power-up, plus account deletion
/// (moved here from `HelpView`).
struct AccountView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var viewModel = AccountViewModel()

    private let horizontalPadding: CGFloat = 10
    private let cellInset: CGFloat = 4
    /// Gap on each side of the divider between every pair of the three
    /// sections (Specials table / Bonus Code / Delete Account) — kept
    /// identical everywhere via `sectionBoundary()` so none of the three
    /// gaps reads as smaller than the others.
    private let sectionSpacing: CGFloat = 20

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Account", name: appState.player?.name, coins: appState.coins)

            GeometryReader { geo in
                let columnWidth = (geo.size.width - horizontalPadding * 2) / 3

                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        header("account_header_special", width: columnWidth)
                        header("account_header_price", width: columnWidth)
                        header("account_header_arsenal", width: columnWidth)
                    }
                    .background(Theme.buttonBackground)

                    Rectangle().fill(Theme.divider).frame(height: 1)

                    // A `List` here (as `RankingView` uses) would auto-inset
                    // its row separators to start after this table's leading
                    // icon column, leaving the divider lines invisible under
                    // it — drawing them manually keeps every line full-width,
                    // the icon column included, same as `SectionDivider()`
                    // elsewhere.
                    ForEach(Array(SpecialType.allCases.enumerated()), id: \.element) { index, special in
                        HStack(spacing: 0) {
                            iconCell(special, width: columnWidth)
                            priceCell(special, width: columnWidth)
                            arsenalCell(special, width: columnWidth)
                        }
                        .padding(.vertical, 6)
                        if index < SpecialType.allCases.count - 1 {
                            Rectangle().fill(Theme.divider).frame(height: 1)
                        }
                    }

                    sectionBoundary

                    bonusCodeSection

                    sectionBoundary

                    deleteAccountButton

                    Spacer()
                }
                .padding(.horizontal, horizontalPadding)
            }

            SectionDivider()
        }
        .screenBackground()
        .task {
            viewModel.configure(appState: appState)
            await viewModel.refresh()
        }
        .confirmationDialog(
            "delete_account_confirm_title",
            isPresented: $viewModel.showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("delete_account_confirm_button", role: .destructive) {
                Task { await viewModel.deleteAccount() }
            }
            Button("cancel", role: .cancel) {}
        } message: {
            Text("delete_account_confirm_message")
        }
        .alert(
            "app_error",
            isPresented: Binding(
                get: { viewModel.deleteErrorMessage != nil },
                set: { if !$0 { viewModel.deleteErrorMessage = nil } }
            )
        ) {
            Button("ok") {}
        } message: {
            Text(viewModel.deleteErrorMessage ?? "")
        }
    }

    private func header(_ text: LocalizedStringKey, width: CGFloat) -> some View {
        Text(text)
            .bold()
            .foregroundColor(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.vertical, 6)
            .padding(.leading, cellInset)
            .frame(width: width, alignment: .leading)
    }

    @ViewBuilder
    private func icon(for special: SpecialType) -> some View {
        switch special {
        case .doubleShot:
            DoubleShotIcon()
                .frame(width: 32, height: 32)
        case .torpedo:
            TorpedoIcon()
                .frame(width: 32, height: 32)
        case .megabomb:
            MegabombIcon()
                .frame(width: 32, height: 32)
        }
    }

    private func iconCell(_ special: SpecialType, width: CGFloat) -> some View {
        icon(for: special)
            .padding(.leading, cellInset)
            .frame(width: width, alignment: .leading)
    }

    private func priceCell(_ special: SpecialType, width: CGFloat) -> some View {
        Text(special.priceLabel)
            .foregroundColor(.white)
            .padding(.leading, cellInset)
            .frame(width: width, alignment: .leading)
    }

    private func arsenalCell(_ special: SpecialType, width: CGFloat) -> some View {
        HStack(spacing: 8) {
            Button {
                Task { await viewModel.sell(special) }
            } label: {
                Image(systemName: "minus.circle.fill")
                    .foregroundColor(viewModel.canSell(special) ? .white : Theme.dimmedText)
            }
            .buttonStyle(.plain)
            .disabled(!viewModel.canSell(special))

            Text("\(viewModel.count(for: special))")
                .foregroundColor(.white)
                .frame(minWidth: 16)

            Button {
                Task { await viewModel.buy(special) }
            } label: {
                Image(systemName: "plus.circle.fill")
                    .foregroundColor(viewModel.canBuy(special) ? .white : Theme.dimmedText)
            }
            .buttonStyle(.plain)
            .disabled(!viewModel.canBuy(special))
        }
        .padding(.leading, cellInset)
        .frame(width: width, alignment: .leading)
    }

    /// Invite-a-friend section: your own code to share, a field to redeem
    /// someone else's, and a dedicated (always-present, so the layout below
    /// doesn't jump) row for the resulting error text.
    private var bonusCodeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("bonus_code_mine_label")
                    .foregroundColor(.white)
                Spacer()
                Text(viewModel.myBonusCode ?? "—")
                    .bold()
                    .foregroundColor(.white)
            }

            HStack {
                Text("bonus_code_redeem_label")
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                TextField("", text: $viewModel.bonusCodeInput)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 70)
                    .multilineTextAlignment(.center)
                    .textInputAutocapitalization(.characters)
                    .disableAutocorrection(true)
                    .disabled(viewModel.isRedeemingBonusCode)
                    .onChange(of: viewModel.bonusCodeInput) { newValue in
                        if newValue.count > 4 {
                            viewModel.bonusCodeInput = String(newValue.prefix(4))
                        }
                    }

                Button {
                    Task { await viewModel.redeemBonusCode() }
                } label: {
                    if viewModel.isRedeemingBonusCode {
                        ProgressView()
                    } else {
                        Text("bonus_code_submit_button")
                    }
                }
                .buttonStyle(BattleshipButtonStyle(isEnabled: !viewModel.isRedeemingBonusCode, horizontalPadding: 10))
                .disabled(viewModel.isRedeemingBonusCode)
            }

            Group {
                if let success = viewModel.bonusRedeemSuccessMessage {
                    Text(success).foregroundColor(.white)
                } else {
                    Text(viewModel.bonusRedeemErrorMessage ?? "").foregroundColor(.red)
                }
            }
            .font(.footnote)
        }
    }

    /// Gap-divider-gap, identical on every use — see `sectionSpacing`.
    private var sectionBoundary: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: sectionSpacing)
            Rectangle().fill(Theme.divider).frame(height: 1)
            Spacer().frame(height: sectionSpacing)
        }
    }

    private var deleteAccountButton: some View {
        Button(role: .destructive) {
            viewModel.showDeleteConfirmation = true
        } label: {
            if viewModel.isDeletingAccount {
                ProgressView()
            } else {
                Text("delete_account_button")
            }
        }
        .disabled(viewModel.isDeletingAccount)
    }
}
