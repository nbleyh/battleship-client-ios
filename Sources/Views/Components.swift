import SwiftUI

struct BattleshipButtonStyle: ButtonStyle {
    var isEnabled: Bool = true
    /// Narrower for buttons sitting right next to their own label/field (e.g.
    /// the bonus code "Abschicken"), where the standalone-button default
    /// makes the button much wider than it needs to be.
    var horizontalPadding: CGFloat = 20

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(isEnabled ? .white : .gray)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 10)
            .background(Theme.buttonBackground)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct SectionDivider: View {
    var body: some View {
        Rectangle().fill(Theme.divider).frame(height: 2)
    }
}

/// Combines a tab's big title with the "name: N Coins" line on the same
/// row (title leading, coins trailing) — used by the Games/Ranking/Help
/// tabs in place of `.navigationTitle` + a separate `CoinsHeader` row, so
/// the two read as one header instead of stacking vertically. The title
/// shows immediately; coins fade in once `AppState.coins` has loaded.
struct ScreenHeader: View {
    let title: LocalizedStringKey
    let name: String?
    let coins: Int?

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.largeTitle)
                    .bold()
                    .foregroundColor(.white)
                Spacer()
                if let name, let coins {
                    Text(String(format: NSLocalizedString("coins_header", comment: ""), name, coins))
                        .foregroundColor(.white)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 8)

            SectionDivider()
        }
    }
}

/// Right-aligned "name: N Coins" bar — shown atop the game screen (sourced
/// from `GameViewModel.coins`, which also drives double-shot eligibility).
/// `GameView` has no page title of its own to merge this into (unlike the
/// three main tabs, which use `ScreenHeader` instead), so it keeps this
/// standalone bar, including the dividers above/below.
struct CoinsHeader: View {
    let name: String
    let coins: Int

    var body: some View {
        VStack(spacing: 0) {
            SectionDivider()
            Text(String(format: NSLocalizedString("coins_header", comment: ""), name, coins))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Theme.background)
            SectionDivider()
        }
    }
}

/// Double-shot's power-up icon — two overlapping reticle crosshairs. Drawn
/// in code, replacing a PNG asset that (unlike `TorpedoIcon`/`MegabombIcon`)
/// baked in its own grey background square and dark crosshairs —
/// inconsistent with the other two icons' plain white-on-transparent look.
struct DoubleShotIcon: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                reticle(w: w, h: h, cx: 0.36, cy: 0.56)
                reticle(w: w, h: h, cx: 0.64, cy: 0.56)
            }
        }
    }

    private func reticle(w: CGFloat, h: CGFloat, cx: CGFloat, cy: CGFloat) -> some View {
        let d = min(w, h) * 0.48
        let lineWidth = max(1.5, d * 0.1)
        return ZStack {
            Circle()
                .stroke(Color.white, lineWidth: lineWidth)
                .frame(width: d, height: d)
            Rectangle()
                .fill(Color.white)
                .frame(width: d * 1.3, height: lineWidth)
            Rectangle()
                .fill(Color.white)
                .frame(width: lineWidth, height: d * 1.3)
        }
        .position(x: w * cx, y: h * cy)
    }
}

/// Torpedo's power-up icon, drawn in code rather than as an image asset so
/// its "fires left-to-right" direction (pointed nose trailing motion lines)
/// is guaranteed legible at any size/appearance, instead of depending on a
/// hand-authored PNG. Sized and recolored by the caller the same way
/// `DoubleShotIcon` is (`.frame`, `.grayscale`, `.opacity`).
struct TorpedoIcon: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                TorpedoFins()
                    .fill(Color.white)
                    .frame(width: w * 0.34, height: h * 0.6)
                    .position(x: w * 0.22, y: h * 0.5)

                Ellipse()
                    .fill(Color.white)
                    .frame(width: w * 0.08, height: h * 0.22)
                    .position(x: w * 0.04, y: h * 0.5)

                Capsule()
                    .fill(Color.white)
                    .frame(width: w * 0.58, height: h * 0.34)
                    .position(x: w * 0.56, y: h * 0.5)

                // Thin gaps "cut" through the body/fins to suggest
                // segment lines, mirroring the reference torpedo image's
                // white divider lines on a black body.
                Group {
                    Rectangle()
                        .frame(width: w * 0.035, height: h * 0.34)
                        .position(x: w * 0.46, y: h * 0.5)
                    Rectangle()
                        .frame(width: w * 0.035, height: h * 0.34)
                        .position(x: w * 0.64, y: h * 0.5)
                }
                .blendMode(.destinationOut)
            }
            .compositingGroup()
        }
    }
}

/// The tail fins of `TorpedoIcon`: two swept wings meeting the body, with the
/// propeller drawn separately as an `Ellipse` past the fins' outer tip.
private struct TorpedoFins: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var path = Path()

        path.move(to: CGPoint(x: rect.maxX, y: rect.minY + h * 0.18))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.55, y: rect.midY))
        path.closeSubpath()

        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - h * 0.18))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.55, y: rect.midY))
        path.closeSubpath()

        return path
    }
}

/// Megabomb's power-up icon — a classic mushroom-cloud silhouette: a wide,
/// cauliflower-shaped cap (a cluster of overlapping circles), a neck ring
/// below it, a stem, and a bumpy ground cloud at the base. Same
/// white-on-transparent styling as `TorpedoIcon`/`DoubleShotIcon`.
struct MegabombIcon: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                // Cauliflower-shaped cap: a cluster of overlapping circles.
                bump(w: w, h: h, d: 0.2664, x: 0.48, y: 0.4856)
                bump(w: w, h: h, d: 0.2516, x: 0.48, y: 0.3524)
                bump(w: w, h: h, d: 0.2072, x: 0.3394, y: 0.3968)
                bump(w: w, h: h, d: 0.2072, x: 0.6206, y: 0.3968)
                bump(w: w, h: h, d: 0.1924, x: 0.258, y: 0.4708)
                bump(w: w, h: h, d: 0.1924, x: 0.702, y: 0.4708)
                bump(w: w, h: h, d: 0.1776, x: 0.3542, y: 0.53)
                bump(w: w, h: h, d: 0.1776, x: 0.6058, y: 0.53)

                // Neck ring around the top of the stem.
                ZStack {
                    Ellipse()
                        .fill(Color.white)
                        .frame(width: w * 0.3552, height: h * 0.0888)
                        .position(x: w * 0.48, y: h * 0.5892)
                    Ellipse()
                        .fill(Color.white)
                        .frame(width: w * 0.222, height: h * 0.0444)
                        .position(x: w * 0.48, y: h * 0.5892)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()

                MushroomStem()
                    .fill(Color.white)
                    .frame(width: w * 0.3108, height: h * 0.222)
                    .position(x: w * 0.48, y: h * 0.6928)

                // Bumpy ground cloud at the base.
                bump(w: w, h: h, d: 0.2072, x: 0.48, y: 0.826)
                bump(w: w, h: h, d: 0.148, x: 0.3468, y: 0.8408)
                bump(w: w, h: h, d: 0.148, x: 0.6132, y: 0.8408)
            }
        }
    }

    /// One circle of the cap/ground-cloud cluster, `d` and position given as
    /// fractions of the icon's width/height.
    private func bump(w: CGFloat, h: CGFloat, d: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        Circle()
            .fill(Color.white)
            .frame(width: w * d, height: w * d)
            .position(x: w * x, y: h * y)
    }
}

/// `MegabombIcon`'s stem: a trapezoid, narrow where it meets the cap, flaring
/// out to a wide base.
private struct MushroomStem: Shape {
    func path(in rect: CGRect) -> Path {
        let topWidth = rect.width * 0.34
        var path = Path()
        path.move(to: CGPoint(x: rect.midX - topWidth / 2, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX + topWidth / 2, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

struct ScreenBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background.ignoresSafeArea())
    }
}

extension View {
    func screenBackground() -> some View {
        modifier(ScreenBackground())
    }
}
