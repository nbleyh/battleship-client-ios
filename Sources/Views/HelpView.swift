import SwiftUI

/// Port of `HelpActivity` / help.xml (static rules text, verbatim).
struct HelpView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Help", name: appState.player?.name, coins: appState.coins)

            helpScrollContent
        }
        .screenBackground()
    }

    private var helpScrollContent: some View {
        ScrollView {
            VStack(spacing: 16) {
                sectionHeader("help_section_1_title")

                Text("help_text")
                .foregroundColor(.white)
                .padding(.horizontal, 12)

                HStack(spacing: 10) {
                    Image("Help1").resizable().aspectRatio(contentMode: .fit)
                    Image("Help2").resizable().aspectRatio(contentMode: .fit)
                }
                .padding(.horizontal, 10)

                SectionDivider()

                sectionHeader("help_section_2_title")

                Text("help_coins_text")
                .foregroundColor(.white)
                .padding(.horizontal, 12)

                HStack(spacing: 12) {
                    DoubleShotIcon()
                        .frame(width: 40, height: 40)
                    Text("help_double_shot_label")
                        .foregroundColor(.white)
                    Spacer()
                }
                .padding(.horizontal, 12)

                HStack(spacing: 12) {
                    TorpedoIcon()
                        .frame(width: 40, height: 40)
                    Text("help_torpedo_label")
                        .foregroundColor(.white)
                    Spacer()
                }
                .padding(.horizontal, 12)

                HStack(spacing: 12) {
                    MegabombIcon()
                        .frame(width: 40, height: 40)
                    Text("help_megabomb_label")
                        .foregroundColor(.white)
                    Spacer()
                }
                .padding(.horizontal, 12)

                SectionDivider()

                sectionHeader("help_section_3_title")

                Text("help_bonus_code_text")
                .foregroundColor(.white)
                .padding(.horizontal, 12)
            }
            .padding(.vertical, 12)
        }
    }

    private func sectionHeader(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(.title3)
            .bold()
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
    }
}
