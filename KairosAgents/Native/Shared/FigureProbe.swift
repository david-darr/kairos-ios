#if DEBUG
import SwiftUI

/// A trial: which part of the figure keeps iOS from playing its hop? All cells take the same kick.
struct FigureProbe: View {
    let n: Int
    let since: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var alwaysOn

    var body: some View {
        let on = n % 2 == 1
        let kick = FigureSpring(response: 0.62, damping: 0.2).kick(to: 10, apart: 0.3, on: on)
        let y = on ? -0.3 : 0
        let news = FigureNews(step: on, stepMove: .needsYou, since: since)
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(48), spacing: 2), count: 7), spacing: 4) {
            cell(1) { ball.offset(y: y).animation(kick, value: on) }
            cell(2) { ball.modifier(FigureKick(on: on, move: .needsYou, size: 40)) }
            cell(3) { LiveFigure(drawing: drawing, news: news, size: 34) }
            cell(4) { Mascot(colorHex: 0xCDBFD9, size: 34).offset(y: y).animation(kick, value: on) }
            cell(5) { ball.rotationEffect(.degrees(y)).animation(kick, value: on).scaleEffect(1 + y / 100).animation(kick, value: on).offset(y: y).animation(kick, value: on) }
            cell(6) { ball.offset(y: y).animation(kick, value: on).offset(x: 0).animation(nil, value: false) }
            cell(7) { drawing.body(34, around: false).offset(y: y).animation(kick, value: on) }
            cell(8) { ZStack { ball; ball.offset(x: 6).opacity(0.6) }.offset(y: y).animation(kick, value: on) }
            cell(9) { drawing.eyes(34, since: nil).background(.white.opacity(0.5)).offset(y: y).animation(kick, value: on) }
            cell(10) { drawing.eyes(34, since: since).background(.white.opacity(0.5)).offset(y: y).animation(kick, value: on) }
            cell(11) { Path(ellipseIn: CGRect(x: 12, y: 12, width: 16, height: 16)).fill(.orange).frame(width: 40, height: 40).offset(y: y).animation(kick, value: on) }
            cell(12) { ZStack { ball; ball.offset(x: 6).opacity(0.6) }.compositingGroup().offset(y: y).animation(kick, value: on) }
            cell(13) { ball.scaleEffect(0.8).offset(y: y).animation(kick, value: on) }
            cell(14) { Text("\(reduceMotion ? "RM" : "-") \(alwaysOn ? "AO" : "-") \(ProcessInfo.processInfo.isLowPowerModeEnabled ? "LP" : "-") \(n)").font(.system(size: 9)) }
        }
        .padding(8)
        .foregroundStyle(.white)
    }

    private var drawing: FigureDrawing { FigureDrawing(color: 0xCDBFD9, shape: "round", pose: .thinking) }
    private var ball: some View { Circle().fill(.orange).frame(width: 16, height: 16) }

    private func cell(_ number: Int, @ViewBuilder _ content: () -> some View) -> some View {
        content().frame(width: 48, height: 52).background(Color.white.opacity(0.08))
            .overlay(alignment: .bottomTrailing) { Text("\(number)").font(.system(size: 8)) }
    }
}
#endif
