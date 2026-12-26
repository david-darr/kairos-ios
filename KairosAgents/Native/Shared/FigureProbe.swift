#if DEBUG
import SwiftUI

/// A trial: every cell is to hop twice in 1.6 seconds while the expression changes. Which part cuts it short?
struct FigureProbe: View {
    let n: Int
    let since: Date

    private var on: Bool { n % 2 == 1 }
    private var state: KairosActivityAttributes.ContentState {
        .init(phase: on ? .waiting : .running, step: "", startedAt: since)
    }

    var body: some View {
        let slow = Animation.easeInOut(duration: 1.6)
        let news = state.news(for: .reply)
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(48), spacing: 2), count: 7), spacing: 4) {
            cell(1) { LiveFigure(drawing: drawing, news: news, size: 34) }
            cell(2) { MoodFace(color: 0xCDBFD9, mood: state.mood, size: 34, island: true, showsMark: false, glow: false, news: news) }
            // One thing after the other, from the plainest.
            cell(3) { ball.modifier(loop).animation(slow, value: on) }
            cell(4) { kip.modifier(loop).animation(slow, value: on) }
            cell(5) { kip.compositingGroup().modifier(loop).animation(slow, value: on) }
            cell(6) { kip.geometryGroup().modifier(loop).animation(slow, value: on) }
            cell(7) { kip.animation(.easeOut(duration: 0.2), value: on).geometryGroup().modifier(loop).animation(slow, value: on) }
            cell(8) { kip.animation(.easeOut(duration: 0.2), value: on).geometryGroup().compositingGroup().modifier(loop).animation(slow, value: on) }
            cell(9) { kip.animation(.easeOut(duration: 0.2), value: on).compositingGroup().modifier(loop).animation(slow, value: on) }
            cell(10) { kip.animation(slow, value: on).modifier(loop).animation(slow, value: on) }
            cell(11) { kip.animation(.easeOut(duration: 0.2), value: on).geometryGroup().modifier(loop).geometryGroup().animation(slow, value: on) }
            cell(12) { ball.modifier(loop).animation(slow, value: news) }
            cell(13) { still.modifier(loop).animation(slow, value: on) }
            cell(14) { Text("\(n)").font(.system(size: 14)).contentTransition(.identity) }
        }
        .padding(8)
        .foregroundStyle(.white)
    }

    private var loop: FigureLoop { FigureLoop(on: on, move: .needsYou, size: 34) }
    private var drawing: FigureDrawing { FigureDrawing(color: 0xCDBFD9, shape: "round", pose: on ? .needs : .thinking) }
    private var kip: some View { Mascot(colorHex: 0xCDBFD9, pose: on ? .needs : .thinking, size: 34) }
    private var still: some View { Mascot(colorHex: 0xCDBFD9, pose: .thinking, size: 34) }
    private var ball: some View { Circle().fill(.orange).frame(width: 16, height: 16) }

    private func cell(_ number: Int, @ViewBuilder _ content: () -> some View) -> some View {
        content().frame(width: 48, height: 52).background(Color.white.opacity(0.08))
            .overlay(alignment: .bottomTrailing) { Text("\(number)").font(.system(size: 8)) }
    }
}
#endif
