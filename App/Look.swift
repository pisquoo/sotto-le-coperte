import SwiftUI

enum Look {
    static func hex(_ v: UInt32) -> Color {
        Color(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
    static let ground = hex(0x0D0B13)
    static let night = hex(0x060509)
    static let raised = hex(0x17131F)
    static let track = hex(0x1E1A26)
    static let line = hex(0x2A2433)
    static let button = hex(0x241E2D)
    static let text = hex(0xF6EEE9)
    static let soft = hex(0xB3A9B4)
    static let accent = hex(0xFF9F7A)
    static let accentText = hex(0xFFB698)
    static let accentPale = hex(0xFFC4AB)
    static let on = hex(0xE0683F)
    static let off = hex(0x3A3344)
    static let ink = hex(0x1A0D08)
    static let dimDone = hex(0xA85F45)
    static let dimLeft = hex(0x4B2F28)
}

extension Font {
    enum Cut: String { case light = "Outfit-Light", regular = "Outfit-Regular", medium = "Outfit-Medium", bold = "Outfit-SemiBold" }
    static func outfit(_ size: CGFloat, _ cut: Cut = .regular) -> Font { .custom(cut.rawValue, size: size) }
}

func clock(_ date: Date) -> String { clock(Planner.minuteOfDay(date)) }
func clock(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60 % 24, minute % 60) }
func hours(_ minutes: Int) -> String {
    minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(String(format: "%02d", minutes % 60))"
}

@MainActor
func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) { UIImpactFeedbackGenerator(style: style).impactOccurred() }

/// Archi su un quadrante di 12 ore, un pezzo per ogni ciclo.
struct Arcs: Shape {
    var from: Double            // minuti
    var length: Double
    var step: Double = 90
    var width: CGFloat
    var perTurn: Double = 720

    func path(in r: CGRect) -> Path {
        var p = Path()
        let radius = min(r.width, r.height) / 2 - width / 2
        var m = 0.0
        while m < length {
            let a = (from + m) / perTurn * 360 - 90 + 0.8
            let b = (from + min(length, m + step)) / perTurn * 360 - 90 - 0.8
            if b > a {
                p.move(to: CGPoint(x: r.midX + radius * cos(a * .pi / 180), y: r.midY + radius * sin(a * .pi / 180)))
                p.addArc(center: CGPoint(x: r.midX, y: r.midY), radius: radius,
                         startAngle: .degrees(a), endAngle: .degrees(b), clockwise: false)
            }
            m += step
        }
        return p.strokedPath(StrokeStyle(lineWidth: width))
    }
}

struct Switch: View {
    let title: String
    let detail: String
    @Binding var on: Bool

    var body: some View {
        Button { tap(); withAnimation(.snappy) { on.toggle() } } label: {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.outfit(18, .medium))
                    Text(detail).font(.outfit(15)).foregroundStyle(Look.soft)
                }
                Spacer(minLength: 0)
                Capsule().fill(on ? Look.on : Look.off).frame(width: 58, height: 34)
                    .overlay(alignment: on ? .trailing : .leading) { Circle().fill(Look.text).padding(4) }
            }
            .frame(minHeight: 76)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(title, isOn: $on) }
    }
}

struct Rule: View {
    var color = Look.line
    var body: some View { Rectangle().fill(color).frame(height: 1) }
}

struct Pill: View {
    let title: String
    var fill = Look.accent
    var text = Look.ink
    var height: CGFloat = 72
    let action: () -> Void

    var body: some View {
        Button { tap(.medium); action() } label: {
            Text(title).font(.outfit(height > 60 ? 20 : 17, .bold)).foregroundStyle(text)
                .frame(maxWidth: .infinity, minHeight: height)
                .background(fill, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct Fact: View {
    let value: String
    let label: String
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.outfit(24, .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.outfit(15)).foregroundStyle(Look.soft)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
