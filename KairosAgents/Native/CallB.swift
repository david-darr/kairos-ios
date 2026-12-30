import SwiftUI
import UIKit

// Call B: the call in a Chats session (iPhone redesign spec, "Call B: the call screen", David 2026-12-19).
// Boards: Designs/iPhone/Chats/Boards/CallB-*.dc.html (listen, speak, work, muted, plus, min-chat, min-home).
//
// Performance (spec, iOS performance): the orb's sky is drawn ONCE per look and size into a cached image. While the
// call is quiet nothing redraws; only the glow and the rings follow the voice level while Kairos speaks, and the
// eyes change only when the state does.

// MARK: Settings kept on this phone

/// Call settings for a Chats call, the same rows as the desktop's Call settings card (notch and bubbles do not apply on
/// the phone). Kept on this phone, like the desktop keeps them on its device.
nonisolated enum CallBPrefs {
    static let captionsKey = "kairos.call.captions"
    static let captionSizeKey = "kairos.call.captionSize"
    static let saveTranscriptKey = "kairos.call.saveTranscript"
    static let keepDaysKey = "kairos.call.keepDays"

    static var captions: Bool { UserDefaults.standard.object(forKey: captionsKey) as? Bool ?? true }
    static var saveTranscript: Bool { UserDefaults.standard.object(forKey: saveTranscriptKey) as? Bool ?? true }
    /// nil: until I delete it. 30 or 7 days.
    static var keepDays: Int? {
        let value = UserDefaults.standard.integer(forKey: keepDaysKey)
        return value == 30 || value == 7 ? value : nil
    }
    /// The caption's size for Small, Medium and Large (the desktop's A A A).
    static func captionPoints(_ size: String) -> CGFloat {
        switch size { case "small": return 16; case "large": return 23; default: return 19 }
    }
}

// MARK: The orb

/// The three looks of the orb: gold in Kairos brown and Parchment, silver in Night and in Ink.
nonisolated enum CallOrbLook: String, Hashable, Sendable {
    case brown, parchment, silver

    static func current(_ scheme: ColorScheme, ink: Bool) -> CallOrbLook { ink ? .silver : scheme == .dark ? .brown : .parchment }

    struct Colors {
        let sky: [UInt32]; let bloom: UInt32; let hillFar: UInt32; let hillNear: UInt32
        let shade: UInt32; let light: UInt32; let eye: UInt32; let birds: Bool; let stars: Bool; let sunRadius: CGFloat
    }

    var colors: Colors {
        switch self {
        case .brown: return Colors(sky: [0xA8652A, 0xD89A48, 0xF2CB86], bloom: 0xFFF2CF, hillFar: 0x8E5526, hillNear: 0xC98544,
                                   shade: 0xE3AE6C, light: 0xFFF8EC, eye: 0x2A1A0E, birds: true, stars: false, sunRadius: 11)
        case .parchment: return Colors(sky: [0xB9863A, 0xDDAE5E, 0xF4DDB0], bloom: 0xFFF8E4, hillFar: 0xA4733A, hillNear: 0xCF9F5A,
                                       shade: 0xE4BE84, light: 0xFFFDF7, eye: 0x2A1A0E, birds: true, stars: false, sunRadius: 11)
        case .silver: return Colors(sky: [0x2C2C30, 0x6E6E75, 0xB9B9C0], bloom: 0xFFFFFF, hillFar: 0x3A3A40, hillNear: 0x5A5A62,
                                    shade: 0x8A8A92, light: 0xF4F4F8, eye: 0x1C1C1E, birds: false, stars: true, sunRadius: 9)
        }
    }
}

/// The orb's face, by call state.
nonisolated enum CallOrbState: Equatable, Sendable {
    case listening, speaking, working, muted

    var word: String {
        switch self {
        case .listening: return "LISTENING"
        case .speaking: return "SPEAKING"
        case .working: return "WORKING"
        case .muted: return "YOU ARE MUTED"
        }
    }
}

/// The sky scene inside the orb, drawn in the board's 200 x 200 space. Only ever drawn into the cache.
private struct CallOrbSky: View {
    let look: CallOrbLook
    let size: CGFloat

    // The board's cloud banks: (x, y, r). Each is drawn twice, its shade below and its light above.
    private static let middle: [(CGFloat, CGFloat, CGFloat)] = [(-19.2, 138.7, 23.6), (15.4, 140.8, 24.8), (34.7, 137.8, 27.7), (67.0, 134.6, 29.9),
        (105.4, 137.0, 22.7), (123.2, 133.7, 24.9), (157.9, 134.6, 26.4), (179.3, 135.2, 26.6), (211.8, 139.3, 16.4)]
    private static let front: [(CGFloat, CGFloat, CGFloat)] = [(-27.8, 160.2, 20.4), (-7.6, 159.3, 26.6), (16.5, 162.5, 26.1), (46.8, 164.7, 19.1),
        (70.9, 159.7, 31.2), (92.0, 152.9, 28.0), (121.9, 155.2, 24.3), (137.7, 157.7, 31.7), (109.2, 150.7, 22.7), (133.5, 153.7, 22.1),
        (153.0, 153.4, 22.1), (186.7, 158.2, 17.1), (199.5, 150.8, 25.7), (222.7, 146.9, 27.8)]
    private static let bottom: [(CGFloat, CGFloat, CGFloat)] = [(-27.2, 180.8, 36.1), (-0.9, 179.7, 29.1), (24.4, 189.1, 24.7), (52.8, 187.6, 27.9),
        (79.3, 187.2, 27.9), (115.6, 190.4, 25.6), (138.6, 184.6, 31.8), (176.0, 182.0, 36.5), (194.7, 178.4, 35.1), (228.3, 184.6, 33.8)]
    private static let stars: [(CGFloat, CGFloat, CGFloat, Double)] = [(40, 50, 0.9, 0.8), (70, 30, 0.7, 0.6), (150, 36, 1.0, 0.9),
        (120, 70, 0.6, 0.5), (30, 90, 0.7, 0.6), (170, 96, 0.8, 0.7), (95, 22, 0.6, 0.5)]

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, _ in
            let k = size / 200
            let c = look.colors
            context.scaleBy(x: k, y: k)
            context.clip(to: Path(ellipseIn: CGRect(x: 0, y: 0, width: 200, height: 200)))
            let all = Path(CGRect(x: 0, y: 0, width: 200, height: 200))
            let base = context   // scaled and clipped; the helpers below draw through this copy
            func color(_ hex: UInt32, _ alpha: Double = 1) -> Color { Color(hex: hex).opacity(alpha) }

            // Sky, then the sun's bloom and the sun (or the moon and stars).
            context.fill(all, with: .linearGradient(Gradient(stops: [.init(color: color(c.sky[0]), location: 0),
                .init(color: color(c.sky[1]), location: 0.5), .init(color: color(c.sky[2]), location: 1)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: 200)))
            context.fill(all, with: .radialGradient(Gradient(stops: [.init(color: color(c.bloom, 0.95), location: 0),
                .init(color: color(c.bloom, 0.45), location: 0.25), .init(color: color(c.bloom, 0), location: 1)]),
                center: CGPoint(x: 144, y: 60), startRadius: 0, endRadius: 100))
            if c.stars {
                for (x, y, r, a) in Self.stars { context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(a))) }
            }
            let sun = c.sunRadius
            context.fill(Path(ellipseIn: CGRect(x: 144 - sun, y: 60 - sun, width: 2 * sun, height: 2 * sun)), with: .color(color(c.bloom, 0.95)))

            // Thin wisps of cloud.
            context.drawLayer { wisps in
                wisps.addFilter(.blur(radius: 2.2))
                for (x, y, rx, ry, a) in [(58.0, 62.0, 46.0, 3.2, 0.45), (128, 48, 38, 2.4, 0.35), (150, 80, 52, 3.6, 0.3), (80, 92, 30, 2.2, 0.3)] as [(CGFloat, CGFloat, CGFloat, CGFloat, Double)] {
                    wisps.fill(Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: 2 * rx, height: 2 * ry)), with: .color(color(c.light, a)))
                }
            }
            // A few birds.
            if c.birds {
                for (x, y) in [(150.0, 112.0), (162, 106), (141, 119)] as [(CGFloat, CGFloat)] {
                    var bird = Path()
                    bird.move(to: CGPoint(x: x, y: y))
                    bird.addQuadCurve(to: CGPoint(x: x + 6, y: y), control: CGPoint(x: x + 3, y: y - 3))
                    bird.addQuadCurve(to: CGPoint(x: x + 12, y: y), control: CGPoint(x: x + 9, y: y - 3))
                    context.stroke(bird, with: .color(color(c.hillFar, 0.55)), lineWidth: 1.1)
                }
            }
            // The far hill line, the middle bank, the near hill line, then the two front banks.
            var far = Path()
            far.move(to: CGPoint(x: 0, y: 150))
            far.addQuadCurve(to: CGPoint(x: 62, y: 142), control: CGPoint(x: 30, y: 132))
            far.addQuadCurve(to: CGPoint(x: 124, y: 136), control: CGPoint(x: 94, y: 152))
            far.addQuadCurve(to: CGPoint(x: 200, y: 144), control: CGPoint(x: 154, y: 120))
            far.addLine(to: CGPoint(x: 200, y: 200)); far.addLine(to: CGPoint(x: 0, y: 200)); far.closeSubpath()
            context.fill(far, with: .color(color(c.hillFar, 0.55)))

            func bank(_ circles: [(CGFloat, CGFloat, CGFloat)], shadeOffset: CGSize, shadeAlpha: Double, light: GraphicsContext.Shading) {
                base.drawLayer { layer in
                    // Soft, uneven edges: the board's turbulence, as a light blur.
                    layer.addFilter(.blur(radius: 1.3))
                    for (x, y, r) in circles {
                        let rect = CGRect(x: x - r + shadeOffset.width, y: y - r + shadeOffset.height, width: 2 * r, height: 2 * r)
                        layer.fill(Path(ellipseIn: rect), with: .color(color(c.shade, shadeAlpha)))
                    }
                    var lit = Path()
                    for (x, y, r) in circles { lit.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
                    layer.fill(lit, with: light)
                }
            }
            let lightFill = GraphicsContext.Shading.linearGradient(Gradient(colors: [color(c.light), color(c.shade)]),
                                                                    startPoint: CGPoint(x: 0, y: 120), endPoint: CGPoint(x: 0, y: 215))
            bank(Self.middle, shadeOffset: CGSize(width: 0, height: 6), shadeAlpha: 0.75, light: .color(color(c.light, 0.9)))
            var near = Path()
            near.move(to: CGPoint(x: 0, y: 170))
            near.addQuadCurve(to: CGPoint(x: 84, y: 166), control: CGPoint(x: 40, y: 156))
            near.addQuadCurve(to: CGPoint(x: 200, y: 162), control: CGPoint(x: 128, y: 176))
            near.addLine(to: CGPoint(x: 200, y: 200)); near.addLine(to: CGPoint(x: 0, y: 200)); near.closeSubpath()
            context.fill(near, with: .color(color(c.hillNear, 0.6)))
            bank(Self.front, shadeOffset: CGSize(width: 2, height: 7), shadeAlpha: 1, light: lightFill)
            bank(Self.bottom, shadeOffset: CGSize(width: 0, height: 8), shadeAlpha: 1, light: lightFill)

            // Fine grain (a fixed pattern, so every render is the same), the edge vignette, the glass highlight, the rim.
            var seed: UInt64 = 0x5EED_CA11
            func next() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 33) / CGFloat(1 << 31) }
            for _ in 0..<1400 {
                let x = next() * 200, y = next() * 200
                context.fill(Path(CGRect(x: x, y: y, width: 0.7, height: 0.7)), with: .color(.white.opacity(0.09 * Double(next()))))
            }
            context.fill(all, with: .radialGradient(Gradient(stops: [.init(color: .black.opacity(0), location: 0.72),
                .init(color: .black.opacity(0.32), location: 1)]), center: CGPoint(x: 100, y: 90), startRadius: 0, endRadius: 120))
            var glass = context
            glass.translateBy(x: 66, y: 46)
            glass.rotate(by: .degrees(-24))
            glass.fill(Path(ellipseIn: CGRect(x: -44, y: -26, width: 88, height: 52)),
                       with: .radialGradient(Gradient(colors: [.white.opacity(0.55), .white.opacity(0)]),
                                             center: CGPoint(x: -16, y: -16), startRadius: 0, endRadius: 40))
            context.stroke(Path(ellipseIn: CGRect(x: 0.6, y: 0.6, width: 198.8, height: 198.8)), with: .color(.white.opacity(0.22)), lineWidth: 1.2)
        }
        .frame(width: size, height: size)
    }
}

/// The orb's sky, rendered once per look, size and screen scale.
@MainActor
enum CallOrbArt {
    private static var cache: [String: UIImage] = [:]

    static func image(_ look: CallOrbLook, size: CGFloat, scale: CGFloat) -> UIImage? {
        let key = "\(look.rawValue)-\(Int(size))-\(Int(scale * 10))"
        if let made = cache[key] { return made }
        let renderer = ImageRenderer(content: CallOrbSky(look: look, size: size))
        renderer.scale = scale
        renderer.isOpaque = false
        guard let made = renderer.uiImage else { return nil }
        cache[key] = made
        return made
    }
}

/// The Kairos mark's two eyes on the orb, sized for an orb of `size` (the board's is 220).
private struct CallOrbEyes: View {
    let state: CallOrbState
    let color: Color
    let size: CGFloat

    var body: some View {
        let k = size / 220
        HStack(spacing: 36 * k) {
            eye(k)
            eye(k)
        }
        .padding(.bottom, 27 * k)
        .frame(width: size, height: size)
    }

    @ViewBuilder
    private func eye(_ k: CGFloat) -> some View {
        switch state {
        case .speaking:
            // Smiling arcs.
            Circle()
                .trim(from: 0.5, to: 1)
                .stroke(color, style: StrokeStyle(lineWidth: 8 * k, lineCap: .butt))
                .frame(width: 16 * k, height: 16 * k)
                .frame(width: 24 * k, height: 14 * k, alignment: .top)
                .offset(y: 4 * k)
        case .muted:
            Capsule().fill(color).frame(width: 22 * k, height: 5 * k)
        case .listening, .working:
            Capsule()
                .fill(color)
                .frame(width: 16 * k, height: 36 * k)
                .overlay(alignment: .topLeading) {
                    Ellipse().fill(.white.opacity(0.75))
                        .frame(width: 16 * k * 0.34, height: 36 * k * 0.16)
                        .offset(x: 16 * k * 0.22, y: 36 * k * 0.14)
                }
                .offset(x: state == .working ? 6 * k : 0)
        }
    }
}

/// The orb: the cached sky, the eyes, and the talking glow with its rings. `level` is the voice, 0 to 1.
struct CallOrb: View {
    let state: CallOrbState
    var level: Double = 0
    var size: CGFloat = 220
    /// Its size while an approval's card shares the screen.
    static let beside: CGFloat = 84
    /// A bot's call: its own face stands in the sky where Kairos's eyes are (B-Call, K-Call).
    var bot: Bot? = nil
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var look: CallOrbLook { CallOrbLook.current(scheme, ink: inkLook) }
    @Environment(\.inkLook) private var inkLook
    private var gold: Color { Color(hex: inkLook ? 0xEFE9DB : 0xE2B154) }

    /// The glow's strength: strongest while speaking (and with the voice), small while listening or working, none muted.
    private var glow: Double {
        switch state {
        case .speaking: return 0.38 + 0.17 * (reduceMotion ? 0.5 : min(1, max(0, level)))
        case .working: return 0.28
        case .listening: return 0.14
        case .muted: return 0
        }
    }

    var body: some View {
        let k = size / 220
        ZStack {
            if state != .muted {
                Circle()
                    .fill(RadialGradient(stops: [.init(color: gold.opacity(glow), location: 0), .init(color: gold.opacity(glow / 3), location: 0.55),
                                                 .init(color: gold.opacity(0), location: 1)], center: .center, startRadius: 0, endRadius: 180 * k))
                    .frame(width: 360 * k, height: 360 * k)
                    .allowsHitTesting(false)
            }
            if state == .speaking || state == .working {
                rings(k)
            }
            Group {
                if let art = CallOrbArt.image(look, size: size, scale: displayScale) {
                    Image(uiImage: art).resizable().interpolation(.high)
                } else {
                    Circle().fill(Color(hex: look.colors.sky[1]))
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .shadow(color: .black.opacity(0.28), radius: 20 * k, y: 18 * k)
            if let bot {
                BotFace(bot: bot, size: size * 0.42, blinks: state != .muted, stage: Color(hex: look.colors.sky[1]))
                    .shadow(color: .black.opacity(0.22), radius: 8 * k, y: 8 * k)
                    .offset(y: -4 * k)
            } else {
                CallOrbEyes(state: state, color: Color(hex: look.colors.eye), size: size)
            }
        }
        .frame(width: size, height: size)
        .scaleEffect(state == .speaking ? 1.05 : state == .muted ? 0.94 : 1)
        .opacity(state == .muted ? 0.6 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: level)
        .animation(Motion.gentle, value: state)
        .accessibilityElement()
        .accessibilityLabel("\(bot?.name ?? "Kairos"), \(state.word.lowercased())")
    }

    private func rings(_ k: CGFloat) -> some View {
        let swell = state == .speaking && !reduceMotion ? 0.6 + 0.4 * min(1, max(0, level)) : 1
        return ZStack {
            Circle().strokeBorder(gold.opacity(0.5 * swell), style: StrokeStyle(lineWidth: 1, dash: state == .working ? [4, 4] : []))
                .frame(width: 248 * k, height: 248 * k)
            Circle().strokeBorder(gold.opacity(0.25 * swell), lineWidth: 1).frame(width: 280 * k, height: 280 * k)
            Circle().strokeBorder(gold.opacity(0.12 * swell), lineWidth: 1).frame(width: 316 * k, height: 316 * k)
        }
        .allowsHitTesting(false)
    }
}

// MARK: The call screen

/// What Call B shows, worked out from the call. Pure, so its rules can be checked without a screen.
struct CallBState: Equatable {
    var orb: CallOrbState
    var word: String
    /// The caption (private captions on), or the muted line.
    var caption: String?
    var captionIsYou = false
    /// What the chat is doing while the call works ("Using the browser · step 3").
    var working: String?

    static func derive(phase: CallSession.Phase, muted: Bool, live: Bool, captions: Bool, caption: String?,
                       captionIsYou: Bool, chatActivity: String?, work: CallWork = CallWork()) -> CallBState {
        if muted { return CallBState(orb: .muted, word: CallOrbState.muted.word, caption: "Kairos can’t hear you. Type, or unmute.") }
        let shown = captions ? caption : nil
        // The step running now, else the work by its name.
        let doing = chatActivity ?? (work.isRunning ? work.title ?? "Working" : nil)
        switch phase {
        case .speaking, .opening:
            return CallBState(orb: .speaking, word: CallOrbState.speaking.word, caption: shown, captionIsYou: captionIsYou && shown != nil)
        case .thinking:
            // What the person said stays in view until the chat has something to tell.
            return CallBState(orb: .working, word: doing == nil ? "THINKING" : CallOrbState.working.word, caption: doing == nil ? shown : nil,
                              captionIsYou: captionIsYou && shown != nil, working: doing)
        case .connecting, .idle:
            return CallBState(orb: .listening, word: live ? "CONNECTING" : "CALLING", caption: nil)
        case .paused:
            return CallBState(orb: .listening, word: "ON HOLD", caption: nil)
        case .ending:
            return CallBState(orb: .listening, word: "ENDING", caption: nil)
        case .listening:
            // It listens while it works; the last thing it said makes room for what it does.
            let yours = captionIsYou && shown != nil
            return CallBState(orb: .listening, word: CallOrbState.listening.word, caption: work.isRunning && !yours ? nil : shown,
                              captionIsYou: yours, working: work.isRunning && !yours ? doing : nil)
        }
    }
}

/// The running Chats call (or the one that just failed), full screen. Back minimises it; the call keeps going.
struct CallBView: View {
    let sessionID: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    private var calls = CallCenter.shared
    private var voice = CallSession.shared
    @AppStorage(CallBPrefs.captionsKey) private var captions = true
    @AppStorage(CallBPrefs.captionSizeKey) private var captionSize = "medium"
    @State private var typed = ""
    @State private var showSettings = false
    @State private var showPlus = false
    @FocusState private var typing: Bool

    init(sessionID: String) { self.sessionID = sessionID }

    private var session: CallCenter.Session? {
        guard let session = calls.session, session.chatCall, session.chatID == sessionID else { return nil }
        return session
    }
    private var failure: CallCenter.Failure? {
        guard calls.session == nil, let failure = calls.failure, failure.chatCall, failure.chatID == sessionID else { return nil }
        return failure
    }
    private var live: Bool { voice.isLive(session?.uuid) }
    private var chat: ModelChatState? { ChatStore.shared.knownModelChat(sessionID) }
    /// An approval's card is on screen: the orb and the captions make room for it.
    private var approving: Bool { voice.approver.request != nil }

    private var state: CallBState {
        CallBState.derive(phase: live ? voice.phase : .connecting, muted: calls.muted, live: live, captions: captions,
                          caption: voice.caption, captionIsYou: voice.captionIsYou, chatActivity: chat?.callActivity, work: voice.work)
    }

    var body: some View {
        VStack(spacing: 0) {
            top
            if voice.share.isOn {
                CallShareTile(share: voice.share) { voice.hideCamera() }
            } else if let note = voice.share.note {
                NoteLine(text: note).padding(.horizontal, 20).padding(.top, 10)
            }
            middle
            CallApprovalPanel(approver: voice.approver) { request, choice, failed in
                CallSession.answer(request, choice, session: calls.session, failed: failed)
            }
            bottom
        }
        .kScreen(glowAt: UnitPoint(x: 0.8, y: -0.05))
        .actionNotice(bottom: 140, covering: true)
        .sheet(isPresented: $showSettings) { CallBSettingsSheet().presentationDetents([.medium]) }
        .callCameraNotice(voice.share)
        .onAppear {
            if calls.callScreenAppeared(for: CallCenter.chatCallBot.id) { calls.startChatCall(sessionID: sessionID, present: false) }
        }
        .onDisappear {
            calls.screenVisible = false
            // The person can no longer see what the camera shows, so nobody does.
            voice.hideCamera()
        }
        .onChange(of: phase) { if phase == .background { voice.hideCamera() } }
        .onChange(of: calls.session == nil) {
            if calls.session == nil, failure == nil { dismiss() }
        }
    }

    // Back · the chat's name in the serif with the call's time · Call settings.
    private var top: some View {
        HStack {
            GlassIconButton(symbol: "chevron.left", label: "Minimise the call. It keeps going.") { minimize() }
            Spacer(minLength: 8)
            HStack(spacing: 10) {
                Text(chat?.title ?? "Kairos").font(KFont.display(19)).foregroundStyle(Palette.ink).lineLimit(1)
                if let openedAt = live ? voice.openedAt : nil {
                    Text(openedAt, style: .timer).font(KFont.display(15).monospacedDigit()).foregroundStyle(Palette.inkFaint)
                }
            }
            .padding(.horizontal, 17)
            .frame(height: 44)
            .kGlass(Capsule())
            Spacer(minLength: 8)
            GlassIconButton(symbol: "slider.horizontal.3", label: "Call settings") { showSettings = true }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    private var middle: some View {
        VStack(spacing: approving ? 14 : 44) {
            CallOrb(state: state.orb, level: live && !calls.muted ? voice.level : 0, size: approving ? CallOrb.beside : 220)
            VStack(spacing: 8) {
                Text(state.word)
                    .font(KFont.ui(12, .medium, relativeTo: .caption))
                    .tracking(1.9)
                    .foregroundStyle(Palette.inkFaint)
                if let failure {
                    Text(failure.message).font(KFont.ui(15)).foregroundStyle(Palette.ink).multilineTextAlignment(.center)
                    if PricePause.says(failure.message) { PricePauseButtons(sentence: failure.message) }
                    HStack(spacing: 12) {
                        if !PricePause.says(failure.message) { Button("Try again") { calls.startChatCall(sessionID: sessionID, present: false) } }
                        Button("Close") { calls.clearFailure(); calls.showingCall = false; dismiss() }
                    }
                    .font(KFont.ui(15, .medium))
                    .foregroundStyle(Palette.goldText)
                } else if let working = state.working {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.mini).tint(Palette.gold)
                        Text(working).font(KFont.ui(14)).foregroundStyle(Palette.inkDim).lineLimit(1)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .kGlass(Capsule())
                } else if let caption = state.caption {
                    Text(caption)
                        .font(KFont.ui(state.orb == .muted ? 15 : CallBPrefs.captionPoints(captionSize)))
                        .foregroundStyle(state.orb == .muted || state.captionIsYou ? Palette.inkFaint : Palette.ink)
                        .multilineTextAlignment(.center)
                        .lineLimit(approving ? 2 : 4)
                        .minimumScaleFactor(0.7)
                        .accessibilityLabel(state.captionIsYou ? "You: \(caption)" : caption)
                }
            }
            .frame(minHeight: approving ? 0 : 70, alignment: .top)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, approving ? 12 : 0)
        .frame(maxWidth: .infinity, maxHeight: approving ? nil : .infinity)
        .animation(Motion.gentle, value: approving)
    }

    // "Type to Kairos" with +, Mute, End.
    private var bottom: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Menu {
                    CallBPlusItems(sessionID: sessionID) { minimize() }
                } label: {
                    Image(systemName: "plus").font(.system(size: 20, weight: .regular)).foregroundStyle(Palette.ink)
                        .frame(width: 40, height: 40).contentShape(Rectangle())
                }
                .accessibilityLabel("Add to the call")
                TextField("Type to Kairos", text: $typed)
                    .font(KFont.ui(16.5))
                    .foregroundStyle(Palette.ink)
                    .focused($typing)
                    .submitLabel(.send)
                    .onSubmit(sendTyped)
                if !typed.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button(action: sendTyped) {
                        Image(systemName: "arrow.up").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.onGold)
                            .frame(width: 34, height: 34).background(Palette.gold, in: Circle())
                    }
                    .accessibilityLabel("Send into the call")
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 56)
            .kGlass(Capsule(), interactive: true)

            Button {
                Haptics.tap()
                calls.toggleMute()
            } label: {
                Image(systemName: calls.muted ? "mic.slash" : "mic")
                    .font(.system(size: 19, weight: .regular))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(calls.muted ? Palette.night : Palette.ink)
                    .frame(width: 56, height: 56)
                    .background { if calls.muted { Circle().fill(Palette.cream) } }
                    .contentShape(Circle())
            }
            .buttonStyle(PressStyle(scale: 0.92))
            .kGlass(Circle(), interactive: true)
            .accessibilityLabel(calls.muted ? "Unmute" : "Mute")

            Button {
                Haptics.thud()
                calls.endCall()
                dismiss()
            } label: {
                Image(systemName: "xmark").font(.system(size: 19, weight: .semibold)).foregroundStyle(Palette.onGold)
                    .frame(width: 56, height: 56)
                    .background(Palette.gold, in: Circle())
            }
            .buttonStyle(PressStyle(scale: 0.92))
            .accessibilityLabel("End call")
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func sendTyped() {
        let text = typed
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        typed = ""
        Haptics.tap()
        Task { if await !voice.type(text) { typed = text } }
    }

    private func minimize() {
        Haptics.tap()
        calls.showingCall = false
        dismiss()
    }
}

/// The + menu in a call. Camera, Photos and Files add to the chat: the call minimises to its chat, whose picker opens.
/// Live video shows the camera to the call (CallShare.swift), on a desktop that takes it. Connectors and Share screen are
/// drawn but not built: showing other apps needs a broadcast extension, with its own signing profile from Apple.
private struct CallBPlusItems: View {
    let sessionID: String
    let minimize: () -> Void

    var body: some View {
        Button("Camera", systemImage: "camera") { attach(.camera) }
        Button("Photos", systemImage: "photo") { attach(.photos) }
        Button("Files", systemImage: "paperclip") { attach(.files) }
        if CallSession.shared.share.offered {
            if CallSession.shared.share.isOn {
                Button("Stop live video", systemImage: "video.slash") { CallSession.shared.hideCamera() }
            } else {
                Button("Live video", systemImage: "video") { Task { await CallSession.shared.showCamera() } }
            }
        }
    }

    private func attach(_ kind: CallCenter.Attach) {
        CallCenter.shared.attachRequest = CallCenter.AttachRequest(sessionID: sessionID, kind: kind)
        minimize()
    }
}

// MARK: Minimised

/// The minimised Chats call in its own chat, where the prompt bar was (CallB-min-chat): the face, the state and time,
/// Mute, Speaker and End. Tapping it opens the call again.
struct CallBBar: View {
    private var calls = CallCenter.shared
    private var voice = CallSession.shared

    var body: some View {
        HStack(spacing: 8) {
            Button { calls.showingCall = true } label: {
                HStack(spacing: 10) {
                    CallOrbFace(size: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(CallBMinimized.line(voice: voice, muted: calls.muted)).font(KFont.ui(15)).foregroundStyle(Palette.ink).lineLimit(1)
                        CallBMinimized.time(voice: voice).font(KFont.ui(12.5).monospacedDigit()).foregroundStyle(Palette.inkFaint)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Open the call")
            CallBMinimized.round(calls.muted ? "mic.slash" : "mic", label: calls.muted ? "Unmute" : "Mute", on: calls.muted) { calls.toggleMute() }
            CallBMinimized.round(calls.speaker ? "speaker.wave.2" : "speaker", label: calls.speaker ? "Speaker off" : "Speaker on", on: false) { calls.toggleSpeaker() }
            CallBMinimized.hangUp()
        }
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .frame(height: 60)
        .kGlass(Capsule(), interactive: true)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }
}

/// The minimised call everywhere else in the app (CallB-min-home), the same for a chat, a bot, Kip and a room: a capsule with
/// the face, the name, what the call does and its time, Mute and End. Tapping it opens the call again. Only the face
/// differs: a chat has the light.
struct CallPill: View {
    let session: CallCenter.Session
    let open: () -> Void
    private var calls = CallCenter.shared
    private var voice = CallSession.shared

    init(session: CallCenter.Session, open: @escaping () -> Void) {
        self.session = session
        self.open = open
    }

    private var name: String {
        guard session.chatCall else { return session.bot.name }
        return session.chatID.flatMap { ChatStore.shared.knownModelChat($0)?.title } ?? "Kairos"
    }

    /// The same clock as the call screen: a real call counts from when its voice opened.
    private var openedAt: Date? {
        if voice.isLive(session.uuid) { return voice.openedAt }
        return CallAudioBridge.hasVoice() ? nil : session.connectedAt
    }

    private var line: String {
        if openedAt != nil, !voice.isLive(session.uuid) { return calls.muted ? "You are muted" : "On a call" }
        return CallBMinimized.line(voice: voice, muted: calls.muted, name: session.chatCall ? "Kairos" : voice.speaking?.name ?? session.bot.name,
                                   step: session.chatCall ? session.chatID.flatMap { ChatStore.shared.knownModelChat($0)?.callActivity } : nil)
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 10) {
                    if session.chatCall { CallOrbFace(size: 38) } else { BotFace(bot: session.bot, size: 38) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(KFont.ui(15, .medium)).foregroundStyle(Palette.ink).lineLimit(1)
                        HStack(spacing: 0) {
                            Text(line).lineLimit(1)
                            if let openedAt {
                                // The time stays whole; long work is what is shortened.
                                Text(" · ")
                                Text(openedAt, style: .timer).lineLimit(1).fixedSize()
                            }
                        }
                        .font(KFont.ui(12.5).monospacedDigit()).foregroundStyle(Palette.inkFaint)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(session.chatCall ? "Back to the call" : "Back to the call with \(session.bot.name)")
            .accessibilityValue(line)
            CallBMinimized.round(calls.muted ? "mic.slash" : "mic", label: calls.muted ? "Unmute" : "Mute", on: calls.muted) { calls.toggleMute() }
            CallBMinimized.hangUp()
        }
        .padding(.leading, 6)
        .padding(.trailing, 4)
        .frame(height: 52)
        .kGlass(Capsule(), interactive: true)
        // Two lines in a capsule: larger text than this would run out of it. VoiceOver reads the same words.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// The small face on the minimised bar and capsule: the cached orb with listening eyes, in a thin ring.
private struct CallOrbFace: View {
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.inkLook) private var inkLook

    var body: some View {
        let look = CallOrbLook.current(scheme, ink: inkLook)
        ZStack {
            if let art = CallOrbArt.image(look, size: size, scale: displayScale) { Image(uiImage: art) }
            CallOrbEyes(state: .listening, color: Color(hex: look.colors.eye), size: size)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Palette.gold.opacity(0.7), lineWidth: 1.5))
        .accessibilityHidden(true)
    }
}

private enum CallBMinimized {
    @MainActor
    static func line(voice: CallSession, muted: Bool, name: String = "Kairos", step: String? = nil) -> String {
        if muted { return "You are muted" }
        switch voice.phase {
        case .speaking, .opening: return "\(name) is speaking…"
        case .thinking: return CallWork.words(step ?? voice.work.title, running: voice.work.isRunning)
        case .connecting, .idle: return "Connecting"
        case .paused: return "On hold"
        case .ending: return "Ending"
        case .listening: return voice.work.isRunning ? CallWork.words(step ?? voice.work.title, running: true) : "Listening…"
        }
    }

    @MainActor @ViewBuilder
    static func time(voice: CallSession) -> some View {
        if let openedAt = voice.openedAt { Text(openedAt, style: .timer) } else { Text("") }
    }

    @MainActor
    static func round(_ symbol: String, label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(on ? Palette.night : Palette.ink)
                .frame(width: 40, height: 40)
                .background(on ? Palette.cream : Palette.ink.opacity(0.10), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.9))
        .accessibilityLabel(label)
    }

    @MainActor
    static func hangUp() -> some View {
        Button {
            Haptics.thud()
            CallCenter.shared.endCall()
        } label: {
            Image(systemName: "phone.down.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Palette.hangUp, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.9))
        .accessibilityLabel("End call")
    }
}

// MARK: Call settings

/// The desktop's Call settings card for a phone Chats call: Private captions with Text size, and Save the transcript
/// with Keep it. A choice still on the desktop's default is not sent; a change is sent at once.
struct CallBSettingsSheet: View {
    @AppStorage(CallBPrefs.captionsKey) private var captions = true
    @AppStorage(CallBPrefs.captionSizeKey) private var captionSize = "medium"
    @AppStorage(CallBPrefs.saveTranscriptKey) private var saveTranscript = true
    @AppStorage(CallBPrefs.keepDaysKey) private var keepDays = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: $captions) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Private captions")
                            Text("On this screen only. Never saved.").font(KFont.ui(12.5)).foregroundStyle(Palette.inkFaint)
                        }
                    }
                    Picker("Text size", selection: $captionSize) {
                        Text("Small").tag("small"); Text("Medium").tag("medium"); Text("Large").tag("large")
                    }
                    .pickerStyle(.segmented)
                    .disabled(!captions)
                }
                Section {
                    Toggle(isOn: $saveTranscript) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Save the transcript")
                            Text("Only you can see it").font(KFont.ui(12.5)).foregroundStyle(Palette.inkFaint)
                        }
                    }
                    Picker("Keep it", selection: $keepDays) {
                        Text("Until I delete it").tag(0); Text("30 days").tag(30); Text("7 days").tag(7)
                    }
                    .disabled(!saveTranscript)
                } footer: {
                    if let line = CallSession.shared.times.line {
                        Text(line + " Kept on this \(Device.noun) only.").font(KFont.ui(12.5)).foregroundStyle(Palette.inkFaint)
                            .accessibilityIdentifier("call-times")
                    }
                }
            }
            .font(KFont.ui(15.5))
            .navigationTitle("Call settings")
            .navigationBarTitleDisplayMode(.inline)
        }
        .onChange(of: saveTranscript) { CallSession.shared.tellTranscript() }
        .onChange(of: keepDays) { CallSession.shared.tellTranscript() }
    }
}
