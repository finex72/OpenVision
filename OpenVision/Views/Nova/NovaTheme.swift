// Nova - NovaTheme.swift
// Gestaltung nach dem Vorbild der Ronie-Go-App: schwarze Seite, fast schwarze Karten mit weichem farbigem Glühen,
// große helle Überschriften, kleine Monospace-Großbuchstaben-Labels, weiße Pillen mit rundem Knopf.

import SwiftUI

extension Color {
    init(novaHex hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

extension Color {
    /// Dunkel/hell je nach Darstellung (System, Dunkel oder Hell aus den Einstellungen).
    init(novaDark dark: UInt32, light: UInt32) {
        self.init(UIColor { trait in
            let hex = trait.userInterfaceStyle == .light ? light : dark
            return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

enum NovaInk {
    static let page = Color(novaDark: 0x000000, light: 0xF2F2F6)
    static let card = Color(novaDark: 0x111113, light: 0xFFFFFF)
    static let raised = Color(novaDark: 0x1C1C1F, light: 0xE9E9EF)
    static let line = Color(novaDark: 0x26262A, light: 0xD4D4DC)
    static let text = Color(novaDark: 0xF5F5F7, light: 0x111113)
    static let text2 = Color(novaDark: 0xA1A1A8, light: 0x55555C)
    static let text3 = Color(novaDark: 0x6B6B72, light: 0x85858C)
    /// Schrift auf einer Fläche in der Textfarbe (weißer Knopf im Dunkeln, schwarzer im Hellen).
    static let onText = Color(novaDark: 0x0A0A0B, light: 0xF5F5F7)
    static let tick = Color(novaHex: 0xD9F55B)
    static let ok = Color(novaDark: 0x6EE0A8, light: 0x14864F)
    static let warn = Color(novaDark: 0xF5C25B, light: 0x9A6A00)
    static let bad = Color(novaDark: 0xFF7A5C, light: 0xC2381A)
    /// Abdunkelnde Folie (im Hellen aufhellend), z. B. hinter Symbolen auf Glühkarten.
    static func veil(_ opacity: Double) -> Color { Color(novaDark: 0x000000, light: 0xFFFFFF).opacity(opacity) }
}

struct NovaGlow {
    let core: Color
    let edge: Color
    static let magenta = NovaGlow(core: Color(novaHex: 0xF062C8), edge: Color(novaHex: 0x6E1A5C))
    static let violet = NovaGlow(core: Color(novaHex: 0x6B6BFF), edge: Color(novaHex: 0x231C6E))
    static let coral = NovaGlow(core: Color(novaHex: 0xFF6A3D), edge: Color(novaHex: 0x6E2414))
    static let mint = NovaGlow(core: Color(novaHex: 0x8FD8BE), edge: Color(novaHex: 0x1D4F45))
    static let rose = NovaGlow(core: Color(novaHex: 0xE88AA8), edge: Color(novaHex: 0x5A2236))
    static let ice = NovaGlow(core: Color(novaHex: 0x9CC9FF), edge: Color(novaHex: 0x1C3756))
}

extension Font {
    static var novaMono: Font { novaSystem(size: 11, weight: .medium, design: .monospaced) }
    static func novaLight(_ size: CGFloat) -> Font { novaSystem(size: size, weight: .light) }

    /// Wächst mit der Schriftgröße aus den iOS-Einstellungen (Dynamic Type), höchstens auf das 1,6-fache.
    /// Die Oberfläche wird bei einer Änderung neu aufgebaut (NovaRootView, .id(dynamicTypeSize)).
    static func novaSystem(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: min(UIFontMetrics.default.scaledValue(for: size), size * 1.6), weight: weight, design: design)
    }
}

// MARK: - Karte mit Glühen

struct NovaGlowCard<Content: View>: View {
    let glow: NovaGlow?
    let from: UnitPoint
    let strength: Double
    let selected: Bool
    let padding: CGFloat
    let minHeight: CGFloat?
    let reach: CGFloat
    let content: Content
    @Environment(\.colorScheme) private var scheme

    init(glow: NovaGlow? = nil, from: UnitPoint = .top, strength: Double = 1, selected: Bool = false,
         padding: CGFloat = 20, minHeight: CGFloat? = nil, reach: CGFloat = 0.95,
         @ViewBuilder content: () -> Content) {
        self.glow = glow
        self.from = from
        self.strength = strength
        self.selected = selected
        self.padding = padding
        self.minHeight = minHeight
        self.reach = reach
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
            .background(glowBackground)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(selected ? NovaInk.text : NovaInk.line.opacity(0.6), lineWidth: selected ? 1.5 : 1)
            )
    }

    private var glowBackground: some View {
        ZStack {
            NovaInk.card
            if let glow {
                GeometryReader { g in
                    RadialGradient(
                        stops: [
                            Gradient.Stop(color: glow.core.opacity(0.95 * strength * (scheme == .light ? 0.4 : 1)), location: 0),
                            Gradient.Stop(color: glow.edge.opacity(0.85 * strength * (scheme == .light ? 0.3 : 1)), location: 0.38),
                            Gradient.Stop(color: Color.clear, location: 1)
                        ],
                        center: from, startRadius: 0,
                        endRadius: max(g.size.width, g.size.height) * reach)
                }
            }
        }
    }
}

struct NovaPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Kleine Bausteine

struct NovaMonoLabel: View {
    let text: String
    var icon: String?
    var color: Color = NovaInk.text2

    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.novaSystem(size: 12, weight: .medium)) }
            Text(text.uppercased()).font(.novaMono).tracking(1.1)
        }
        .foregroundColor(color)
    }
}

struct NovaStatusPill: View {
    enum Kind { case ok, warn, off, bad }
    let text: String
    var kind: Kind = .ok

    private var dot: Color {
        switch kind {
        case .ok: return NovaInk.ok
        case .warn: return NovaInk.warn
        case .off: return NovaInk.text3
        case .bad: return NovaInk.bad
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(dot).frame(width: 6, height: 6)
            Text(text.uppercased()).font(.novaMono).tracking(1).foregroundColor(NovaInk.text)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(NovaInk.veil(0.35)))
        .overlay(Capsule().stroke(NovaInk.line, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

struct NovaIconBadge: View {
    let systemName: String
    var size: CGFloat = 44
    var background: Color = NovaInk.raised

    var body: some View {
        ZStack {
            Circle().fill(background)
            Image(systemName: systemName)
                .font(.system(size: size * 0.42, weight: .regular))
                .foregroundColor(NovaInk.text)
        }
        .frame(width: size, height: size)
    }
}

/// Weiße Pille mit rundem Knopf rechts (oder dunkel, wenn `light` aus ist).
struct NovaPillButton: View {
    let title: String
    var icon: String = "arrow.right"
    var light = false
    var enabled = true
    var loading = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Text(title)
                    .font(.novaSystem(size: 16, weight: .medium))
                    .foregroundColor(light ? NovaInk.onText : NovaInk.text)
                Spacer(minLength: 8)
                ZStack {
                    Circle().fill(light ? NovaInk.onText : NovaInk.text)
                    if loading {
                        ProgressView().tint(light ? NovaInk.text : NovaInk.onText)
                    } else {
                        Image(systemName: icon)
                            .font(.novaSystem(size: 17, weight: .semibold))
                            .foregroundColor(light ? NovaInk.text : NovaInk.onText)
                    }
                }
                .frame(width: 44, height: 44)
            }
            .padding(.leading, 22)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .background(Capsule().fill(light ? NovaInk.text : NovaInk.raised.opacity(0.92)))
            .overlay(Capsule().stroke(light ? Color.clear : NovaInk.line, lineWidth: 1))
        }
        .buttonStyle(NovaPressStyle())
        .disabled(!enabled || loading)
        .opacity(enabled ? 1 : 0.5)
    }
}

struct NovaGhostPill: View {
    let title: String
    var icon: String?
    var destructive = false
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).font(.novaSystem(size: 15, weight: .medium)) }
                Text(title).font(.novaSystem(size: 15, weight: .medium))
            }
            .foregroundColor(destructive ? NovaInk.bad : NovaInk.text)
            .padding(.horizontal, 18)
            .frame(minHeight: 46)
            .frame(maxWidth: .infinity)
            .overlay(Capsule().stroke(NovaInk.line, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(NovaPressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}

struct NovaRoundIcon: View {
    let systemName: String
    let label: String
    var selected = false
    var size: CGFloat = 48
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(selected ? NovaInk.text : NovaInk.raised)
                Circle().stroke(selected ? Color.clear : NovaInk.line, lineWidth: 1)
                Image(systemName: systemName)
                    .font(.system(size: size * 0.38, weight: .medium))
                    .foregroundColor(selected ? NovaInk.onText : NovaInk.text)
            }
            .frame(width: size, height: size)
        }
        .buttonStyle(NovaPressStyle())
        .accessibilityLabel(label)
    }
}

struct NovaChip: View {
    let text: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.novaSystem(size: 15, weight: .medium))
                .foregroundColor(selected ? NovaInk.onText : NovaInk.text)
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(minHeight: 40)
                .background(Capsule().fill(selected ? NovaInk.text : Color.clear))
                .overlay(Capsule().stroke(selected ? Color.clear : NovaInk.line, lineWidth: 1))
        }
        .buttonStyle(NovaPressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct NovaToggle: View {
    @Binding var isOn: Bool
    var body: some View {
        Toggle("", isOn: $isOn).labelsHidden().tint(NovaInk.tick)
    }
}

struct NovaSettingRow<Trailing: View>: View {
    let icon: String
    let title: String
    var detail: String?
    let trailing: Trailing

    init(icon: String, title: String, detail: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.icon = icon
        self.title = title
        self.detail = detail
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 14) {
            NovaIconBadge(systemName: icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.novaSystem(size: 16, weight: .medium)).foregroundColor(NovaInk.text)
                if let detail {
                    Text(detail).font(.novaSystem(size: 13)).foregroundColor(NovaInk.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 4)
    }
}

struct NovaField: View {
    let placeholder: String
    @Binding var text: String
    var icon: String?

    var body: some View {
        HStack(spacing: 10) {
            if let icon { Image(systemName: icon).foregroundColor(NovaInk.text2) }
            TextField("", text: $text, prompt: Text(placeholder).foregroundColor(NovaInk.text3))
                .foregroundColor(NovaInk.text)
                .font(.novaSystem(size: 16))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(NovaInk.raised))
    }
}

struct NovaScreenTitle: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.novaLight(40)).tracking(-1.2).foregroundColor(NovaInk.text)
            if let subtitle {
                Text(subtitle).font(.novaSystem(size: 15)).foregroundColor(NovaInk.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
}

struct NovaSectionLabel: View {
    let text: String
    var action: String?
    var onAction: (() -> Void)?

    var body: some View {
        HStack {
            NovaMonoLabel(text: text)
            Spacer()
            if let action, let onAction {
                Button(action: onAction) {
                    Text(action.uppercased()).font(.novaMono).tracking(1).foregroundColor(NovaInk.text)
                        .padding(.horizontal, 10).padding(.vertical, 8)
                }
            }
        }
        .padding(.top, 12)
        .padding(.horizontal, 4)
    }
}

// MARK: - Seitenrahmen

struct NovaHeader: View {
    let online: Bool

    var body: some View {
        HStack {
            (Text("Nova").foregroundColor(NovaInk.text) + Text(".").foregroundColor(NovaGlow.magenta.core))
                .font(.novaLight(34))
                .tracking(-0.8)
            Spacer()
            NovaStatusPill(text: online ? "Online" : "Offline", kind: online ? .ok : .bad)
        }
        .padding(.top, 4)
    }
}

struct NovaPage<Content: View>: View {
    @EnvironmentObject var store: NovaStore
    let title: String?
    let subtitle: String?
    let refresh: (() async -> Void)?
    let content: Content

    init(title: String? = nil, subtitle: String? = nil, refresh: (() async -> Void)? = nil,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.refresh = refresh
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                NovaHeader(online: store.online)
                if let title { NovaScreenTitle(title: title, subtitle: subtitle) }
                content
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 130)   // Platz für die schwebende Leiste
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await refresh?() }
    }
}

// MARK: - Punktmatrix-Zahl (zählt beim Erscheinen hoch)

struct NovaDotNumber: View {
    let value: Int
    var dot: CGFloat = 5
    @State private var shown = 0

    private static let glyphs: [Character: [String]] = [
        "0": [".###.", "#...#", "#..##", "#.#.#", "##..#", "#...#", ".###."],
        "1": ["..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."],
        "2": [".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"],
        "3": [".###.", "#...#", "....#", "..##.", "....#", "#...#", ".###."],
        "4": ["...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."],
        "5": ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."],
        "6": ["..##.", ".#...", "#....", "####.", "#...#", "#...#", ".###."],
        "7": ["#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..."],
        "8": [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."],
        "9": [".###.", "#...#", "#...#", ".####", "....#", "...#.", ".##.."]
    ]

    private var glyphs: [[String]] { String(shown).compactMap { Self.glyphs[$0] } }

    var body: some View {
        let g = glyphs
        let pitch = dot * 1.55
        let cols = g.reduce(0) { $0 + $1[0].count } + max(0, g.count - 1)
        Canvas { ctx, _ in
            var x0: CGFloat = 0
            for glyph in g {
                for (row, line) in glyph.enumerated() {
                    for (col, c) in line.enumerated() {
                        let cx = x0 + CGFloat(col) * pitch + pitch / 2
                        let cy = CGFloat(row) * pitch + pitch / 2
                        let on = c == "#"
                        let r = on ? dot / 2 : dot * 0.3
                        let rect = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
                        ctx.fill(Path(ellipseIn: rect), with: .color(on ? NovaInk.text : NovaInk.text.opacity(0.07)))
                    }
                }
                x0 += CGFloat(glyph[0].count + 1) * pitch
            }
        }
        .frame(width: pitch * CGFloat(cols), height: pitch * 7)
        .accessibilityElement()
        .accessibilityLabel("\(value)")
        .task(id: value) {
            let start = shown
            let steps = 24
            for i in 1...steps {
                try? await Task.sleep(nanoseconds: 30_000_000)
                if Task.isCancelled { return }
                shown = start + (value - start) * i / steps
            }
            shown = value
        }
    }
}

// MARK: - Sprachlinie

struct NovaVoiceLine: View {
    let active: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active)) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSinceReferenceDate
                let amp = active ? size.height * 0.28 : size.height * 0.03
                let mid = size.height / 2
                var path = Path()
                var first = true
                for x in stride(from: CGFloat(0), through: size.width, by: 2) {
                    let u = Double(x / size.width)
                    let env = sin(u * Double.pi)
                    let wave = sin(u * 9 + t * 3) * 0.6 + sin(u * 17 - t * 5) * 0.4
                    let y = mid + CGFloat(wave * env) * amp
                    if first { path.move(to: CGPoint(x: x, y: y)); first = false }
                    else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
                let shading = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [NovaInk.tick.opacity(0), NovaInk.tick, NovaInk.text, NovaGlow.ice.core.opacity(0)]),
                    startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: size.width, y: 0))
                ctx.stroke(path, with: shading, lineWidth: 2)
            }
        }
        .accessibilityHidden(true)
    }
}
