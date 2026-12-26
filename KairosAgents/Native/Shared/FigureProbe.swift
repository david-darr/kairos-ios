#if DEBUG
import SwiftUI

/// A trial: iOS seems to keep one animation per view. In which arrangement do two springs on one figure both play?
/// Everywhere the hop (up) is the real one; `dull` is a spring without a kick, `sway` goes sideways.
struct FigureProbe: View {
    let n: Int
    let since: Date

    var body: some View {
        let on = n % 2 == 1
        let there = on ? 1.0 : 0
        let hop = FigureSpring(response: 0.62, damping: 0.2).kick(to: 10, apart: 0.3, on: on)
        let sway = FigureSpring(response: 0.36, damping: 0.14).kick(to: 8, apart: 0.3, on: on)
        let dull = FigureSpring(response: 0.36, damping: 0.14).kick(to: 0, apart: 0.3, on: on)
        let up = -there * 0.3, side = there * 0.3
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(48), spacing: 2), count: 7), spacing: 4) {
            cell(1) { ball.offset(x: side).animation(dull, value: on).offset(y: up).animation(hop, value: on) }
            cell(2) { ball.offset(y: up).animation(hop, value: on).offset(x: side).animation(dull, value: on) }
            cell(3) { ball.offset(x: side).animation(sway, value: on).offset(y: up).animation(hop, value: on) }
            cell(4) { ball.offset(x: side).animation(sway, value: on).geometryGroup().offset(y: up).animation(hop, value: on) }
            cell(5) { ball.offset(x: side).animation(sway, value: on).compositingGroup().offset(y: up).animation(hop, value: on) }
            cell(6) { ball.animation(sway) { $0.offset(x: side) }.animation(hop) { $0.offset(y: up) } }
            cell(7) { ZStack { ball.offset(x: side).animation(sway, value: on); mark }.offset(y: up).animation(hop, value: on) }
            cell(8) { ZStack { ball.offset(x: side).animation(sway, value: on); mark }.geometryGroup().offset(y: up).animation(hop, value: on) }
            cell(9) { ball.offset(x: side).animation(nil, value: on).offset(y: up).animation(hop, value: on) }
            // One spring for all, each length by its own distance: sideways 8 points, tilted 20 degrees, up 10.
            cell(10) { bar.rotationEffect(.degrees(there * 0.6)).offset(x: there * 0.24, y: up).animation(hop, value: on) }
            cell(11) { bar.rotationEffect(.degrees(there * 0.6)).scaleEffect(x: 1, y: 1 + there * 0.006, anchor: .bottom).offset(y: up).animation(hop, value: on) }
            cell(12) { ball.offset(x: side).animation(sway, value: on).overlay { mark }.offset(y: up).animation(hop, value: on) }
            cell(13) { ball.offset(y: up).animation(hop.delay(0.2), value: on) }
            cell(14) { Text("\(n)").font(.system(size: 14)).contentTransition(.identity) }
        }
        .padding(8)
        .foregroundStyle(.white)
    }

    private var ball: some View { Circle().fill(.orange).frame(width: 16, height: 16) }
    private var bar: some View { Capsule().fill(.orange).frame(width: 8, height: 24) }
    private var mark: some View { Circle().fill(.blue).frame(width: 6, height: 6) }

    private func cell(_ number: Int, @ViewBuilder _ content: () -> some View) -> some View {
        content().frame(width: 48, height: 52).background(Color.white.opacity(0.08))
            .overlay(alignment: .bottomTrailing) { Text("\(number)").font(.system(size: 8)) }
    }
}
#endif
