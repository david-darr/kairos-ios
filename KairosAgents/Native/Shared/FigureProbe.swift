#if DEBUG
import SwiftUI

/// A trial: how does a figure hop while its expression changes, without flickering between the two?
struct FigureProbe: View {
    let n: Int
    let since: Date

    var body: some View {
        let on = n % 2 == 1
        let there = on ? 1.0 : 0
        let hop = FigureSpring(response: 0.62, damping: 0.2).kick(10 / 0.3)
        let sway = FigureSpring(response: 0.5, damping: 0.2)
        let up = -there * 0.3
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(48), spacing: 2), count: 7), spacing: 4) {
            cell(1) { kip.id(n).transition(.asymmetric(insertion: .offset(y: 0.3).animation(hop), removal: .identity)) }
            cell(2) { kip.id(n).transition(.asymmetric(insertion: .offset(y: 0.3).animation(hop), removal: .opacity.animation(.linear(duration: 0.05)))) }
            cell(3) { kip.id(n).transition(.asymmetric(insertion: .offset(y: 0.3).combined(with: .scale(scale: 0.995, anchor: .bottom)).animation(hop), removal: .identity)) }
            cell(4) {
                kip.id(n).transition(.asymmetric(insertion: .offset(y: 0.3).animation(hop), removal: .identity))
                    .geometryGroup().offset(x: there * 0.3).animation(sway.kick(8 / 0.3), value: on)
                    .geometryGroup().offset(x: -there * 0.3).animation(sway.kick(8 / 0.3 * sway.left).delay(sway.half), value: on)
            }
            cell(5) {
                kip.id(n).transition(.asymmetric(insertion: .offset(y: 0.3).animation(hop), removal: .identity))
                    .geometryGroup().offset(x: 0).animation(nil, value: false)
            }
            cell(6) { kip.geometryGroup().offset(y: up).animation(hop, value: on).geometryGroup().offset(x: 0).animation(nil, value: false) }
            cell(7) { kip.geometryGroup().offset(y: up).animation(hop, value: on).geometryGroup().offset(x: 0) }
            cell(8) { kip.geometryGroup().offset(y: up).animation(hop, value: on).geometryGroup().offset(x: 0).animation(.linear(duration: 0.1), value: false) }
            cell(9) { kip.animation(.easeOut(duration: 0.15), value: on).geometryGroup().offset(y: up).animation(hop, value: on) }
            cell(10) { kip.id(n).transition(.identity).geometryGroup().offset(y: up).animation(hop, value: on) }
            cell(11) {
                ZStack { drawing.body(34, around: false); drawing.eyes(34, since: since) }
                    .id(n).transition(.asymmetric(insertion: .offset(y: 0.3).animation(hop), removal: .identity))
            }
            cell(12) {
                kip.id(n).transition(.asymmetric(insertion: .offset(x: 0.3).animation(sway.kick(8 / 0.3)), removal: .identity))
            }
            cell(13) {
                ZStack { kip.id(n).transition(.asymmetric(insertion: .offset(y: 0.3).animation(hop), removal: .identity)) }
                    .animation(.linear(duration: 0.3), value: n)
            }
            cell(14) { Text("\(n)").font(.system(size: 14)).contentTransition(.identity) }
        }
        .padding(8)
        .foregroundStyle(.white)
    }

    private var drawing: FigureDrawing { FigureDrawing(color: 0xCDBFD9, shape: "round", pose: n % 2 == 1 ? .needs : .thinking) }
    private var kip: some View { Mascot(colorHex: 0xCDBFD9, pose: n % 2 == 1 ? .needs : .thinking, size: 34) }

    private func cell(_ number: Int, @ViewBuilder _ content: () -> some View) -> some View {
        content().frame(width: 48, height: 52).background(Color.white.opacity(0.08))
            .overlay(alignment: .bottomTrailing) { Text("\(number)").font(.system(size: 8)) }
    }
}
#endif
