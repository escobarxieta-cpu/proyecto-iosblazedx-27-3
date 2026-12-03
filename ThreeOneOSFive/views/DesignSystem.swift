import SwiftUI

/// Shared red-on-black neon palette used across the app.
enum AppTheme {
    static let accent = Color(red: 1.00, green: 0.13, blue: 0.22)
    static let accentSoft = Color(red: 1.00, green: 0.28, blue: 0.34)
    static let pageBackground = Color(red: 0.025, green: 0.025, blue: 0.035)
    static let consoleBackground = Color(red: 0.065, green: 0.055, blue: 0.070)
    static let glass = Color(red: 0.12, green: 0.075, blue: 0.09).opacity(0.78)
    static let edge = accent.opacity(0.42)
    static let glow = accent.opacity(0.30)
    static let pageInset: CGFloat = 16
    static let rowIconSize: CGFloat = 17
    static let rowIconFrame: CGFloat = 28
    static let fileRowIconSize: CGFloat = 17
    static let fileRowIconFrame: CGFloat = 30
    static let fileRowHeight: CGFloat = 60
    static let appIconSize: CGFloat = 32
    static let emptyIconSize: CGFloat = 30
    static let selectionIconSize: CGFloat = 18
}

struct NeonBackdrop: View {
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                AppTheme.pageBackground
                RadialGradient(
                    colors: [AppTheme.accent.opacity(0.19), .clear],
                    center: UnitPoint(x: 0.92, y: 0.08),
                    startRadius: 2,
                    endRadius: max(proxy.size.width, proxy.size.height) * 0.78
                )
                RadialGradient(
                    colors: [Color(red: 0.34, green: 0.015, blue: 0.07).opacity(0.45), .clear],
                    center: UnitPoint(x: 0.05, y: 0.80),
                    startRadius: 1,
                    endRadius: max(proxy.size.width, proxy.size.height) * 0.62
                )
            }
            .ignoresSafeArea()
        }
        .accessibilityHidden(true)
    }
}

struct FallingRedParticlesBackdrop: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let time = timeline.date.timeIntervalSinceReferenceDate
                let cycle = Double(size.height + 24)

                for particle in 0..<34 {
                    let xFraction = Double((particle * 47 + 13) % 101) / 101
                    let x = size.width * CGFloat(xFraction)
                    let speed = 16 + Double(particle % 7) * 6
                    let phase = Double((particle * 71) % 127) / 127 * cycle
                    let y = CGFloat((time * speed + phase).truncatingRemainder(dividingBy: cycle)) - 12
                    let diameter: CGFloat = particle.isMultiple(of: 5) ? 3.4 : 2.1
                    let dot = CGRect(x: x, y: y, width: diameter, height: diameter)
                    context.fill(
                        Path(ellipseIn: dot),
                        with: .color(AppTheme.accent.opacity(particle.isMultiple(of: 3) ? 0.58 : 0.34))
                    )

                    if particle.isMultiple(of: 6) {
                        var trail = Path()
                        trail.move(to: CGPoint(x: x + diameter / 2, y: y + diameter))
                        trail.addLine(to: CGPoint(x: x + diameter / 2, y: y + diameter + 8))
                        context.stroke(trail, with: .color(AppTheme.accent.opacity(0.19)), lineWidth: 0.8)
                    }
                }
            }
        }
        .shadow(color: AppTheme.accent.opacity(0.30), radius: 5)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .ignoresSafeArea()
    }
}

struct RedGlassPanel: ViewModifier {
    var radius: CGFloat = 18
    var glow: Bool = true

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(AppTheme.glass)
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(AppTheme.edge, lineWidth: 0.8)
            }
            .shadow(color: glow ? AppTheme.glow : .clear, radius: glow ? 14 : 0, y: 0)
    }
}

extension View {
    func redGlassPanel(radius: CGFloat = 18, glow: Bool = true) -> some View {
        modifier(RedGlassPanel(radius: radius, glow: glow))
    }

    func settingsOptionRow() -> some View {
        self
            .listRowBackground(SettingsOptionCardSurface())
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
    }

    func settingsOptionCardContent() -> some View {
        self
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { SettingsOptionCardSurface() }
    }
}

struct SettingsOptionCardSurface: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.black.opacity(0.92))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(
                        colors: [AppTheme.accent.opacity(0.24), AppTheme.pageBackground.opacity(0.35), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(AppTheme.accent.opacity(0.72), lineWidth: 0.9)
            }
            .shadow(color: AppTheme.accent.opacity(0.32), radius: 9)
    }
}

struct RedPulseButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 14

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.965 : 1)
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(AppTheme.accent.opacity(configuration.isPressed ? 0.9 : 0.25), lineWidth: 1)
                    .shadow(color: AppTheme.accent.opacity(configuration.isPressed ? 0.7 : 0.16), radius: configuration.isPressed ? 13 : 5)
                    .allowsHitTesting(false)
            }
            .animation(.spring(response: 0.24, dampingFraction: 0.60), value: configuration.isPressed)
    }
}

struct AppRowIcon: View {
    let systemName: String
    var tint: Color = AppTheme.accent
    var symbolSize: CGFloat = AppTheme.rowIconSize
    var frameSize: CGFloat = AppTheme.rowIconFrame

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(tint.opacity(0.14))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(tint.opacity(0.34), lineWidth: 0.7)
                }
            Image(systemName: systemName)
                .font(.system(size: symbolSize, weight: .medium))
                .foregroundStyle(tint)
        }
        .frame(width: frameSize, height: frameSize)
        .accessibilityHidden(true)
    }
}

struct AppSearchField: View {
    @Binding var text: String
    let prompt: String
    let clearLabel: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(AppTheme.accentSoft)
                .accessibilityHidden(true)

            TextField(prompt, text: $text)
                .font(.body)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(clearLabel)
            }
        }
        .padding(.horizontal, 11)
        .frame(minHeight: 40)
        .redGlassPanel(radius: 12, glow: false)
        .padding(.horizontal, AppTheme.pageInset)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

struct AppLogo: View {
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let icon = UIImage(named: "BrandSamurai") {
                Image(uiImage: icon)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "slider.horizontal.3")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppTheme.accent)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .strokeBorder(AppTheme.accent.opacity(0.55), lineWidth: 0.8)
        }
        .shadow(color: AppTheme.glow, radius: 10)
        .accessibilityHidden(true)
    }
}

struct BrandHeaderView: View {
    var logoSize: CGFloat = 62
    var subtitle: String? = nil

    var body: some View {
        HStack(spacing: 14) {
            AppLogo(size: logoSize)
            VStack(alignment: .leading, spacing: 4) {
                PulsingBrandTitle()
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .redGlassPanel(radius: 16)
    }
}

private struct PulsingBrandTitle: View {
    @State private var isGlowing = false

    var body: some View {
        Text("EXTERNAL BLAZED X")
            .font(.headline.weight(.heavy))
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .foregroundStyle(LinearGradient(
                colors: [.white, AppTheme.accentSoft, .white],
                startPoint: .leading,
                endPoint: .trailing
            ))
            .shadow(color: AppTheme.accent.opacity(isGlowing ? 0.85 : 0.28), radius: isGlowing ? 15 : 5)
            .opacity(isGlowing ? 1 : 0.78)
            .onAppear {
                withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                    isGlowing = true
                }
            }
    }
}
