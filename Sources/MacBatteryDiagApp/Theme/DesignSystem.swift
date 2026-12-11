import SwiftUI
import AppKit

enum AppTheme {
    // MARK: - Unified Cohesive Palette (Soft Slate-Teal brand family, desaturated & calm)

    /// Primary cohesive brand accent matching the emerald-teal app icon
    static let brand = Color(red: 0.15, green: 0.52, blue: 0.46)
    /// Soft muted icon ink (single cohesive slate-teal family across all normal UI icons)
    static let iconTone = Color(red: 0.24, green: 0.50, blue: 0.47)

    /// Refined, low-saturation semantic tones (never harsh neon!)
    static let positive = Color(red: 0.20, green: 0.58, blue: 0.44)
    static let warning = Color(red: 0.78, green: 0.52, blue: 0.20)
    static let critical = Color(red: 0.78, green: 0.31, blue: 0.32)
    static let sleepTone = Color(red: 0.38, green: 0.44, blue: 0.68)
    static let activeTone = Color(red: 0.24, green: 0.54, blue: 0.58)

    // MARK: - Surfaces

    static var canvasBackground: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                return NSColor(calibratedWhite: 0.105, alpha: 1.0)
            } else {
                return NSColor(calibratedRed: 0.957, green: 0.962, blue: 0.969, alpha: 1.0)
            }
        })
    }

    static var cardBackground: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                return NSColor(calibratedWhite: 0.155, alpha: 1.0)
            } else {
                return NSColor.white
            }
        })
    }

    static var subtleFill: Color {
        Color.primary.opacity(0.036)
    }

    static var hairline: Color {
        Color.primary.opacity(0.06)
    }
}

/// Borderless, airy elevated card (no heavy colored strokes, soft diffused shadow)
struct ElevatedCardModifier: ViewModifier {
    var padding: CGFloat = 18
    var cornerRadius: CGFloat = 16
    var tint: Color? = nil

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                ZStack {
                    AppTheme.cardBackground
                    if let tint {
                        tint.opacity(0.032)
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(color: Color.black.opacity(0.036), radius: 10, x: 0, y: 3)
            .shadow(color: Color.black.opacity(0.018), radius: 2, x: 0, y: 1)
    }
}

extension View {
    func elevatedCard(
        padding: CGFloat = 18,
        cornerRadius: CGFloat = 16,
        tint: Color? = nil
    ) -> some View {
        modifier(ElevatedCardModifier(
            padding: padding,
            cornerRadius: cornerRadius,
            tint: tint
        ))
    }
}

struct AppLogoView: View {
    var size: CGFloat = 34

    var body: some View {
        Group {
            if let img = loadBundleLogo() {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.10, green: 0.50, blue: 0.44), Color(red: 0.05, green: 0.28, blue: 0.26)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: size * 0.45, weight: .light))
                        .foregroundStyle(.white.opacity(0.92))
                }
            }
        }
        .frame(width: size, height: size)
    }

    private func loadBundleLogo() -> NSImage? {
        if let url = Bundle.main.url(forResource: "AppLogo", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        if let appIcon = NSApplication.shared.applicationIconImage, appIcon.size.width > 0 {
            return appIcon
        }
        return nil
    }
}

/// Understated soft pill badge
struct StatusPill: View {
    let text: String
    let color: Color
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .medium))
            }
            Text(text)
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 3.5)
        .background(color.opacity(0.10))
        .foregroundStyle(color)
        .clipShape(Capsule())
    }
}

/// Delicate, low-contrast single-family icon medallion (light-weight outline SF Symbols)
struct SoftIconBadge: View {
    let icon: String
    var color: Color = AppTheme.iconTone
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.085))
            Image(systemName: icon)
                .font(.system(size: size * 0.44, weight: .regular))
                .foregroundStyle(color.opacity(0.82))
        }
        .frame(width: size, height: size)
    }
}
