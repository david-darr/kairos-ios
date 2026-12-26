#if DEBUG
import SwiftUI

/// A trial: which ways of moving a view does iOS play in a Live Activity? One cell for each, all moved by the same update.
struct FigureProbe: View {
    let n: Int

    var body: some View {
        let slow = Animation.easeInOut(duration: 1.4)
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(48), spacing: 2), count: 7), spacing: 4) {
            cell(1) { ball.id(n).transition(.offset(x: 0, y: -14)).animation(slow, value: n) }
            cell(2) { ball.id(n).transition(.modifier(active: Up(y: -14), identity: Up(y: 0))).animation(slow, value: n) }
            cell(3) { ZStack { ball.id(n).transition(.offset(x: 0, y: -14).animation(slow)) }.animation(.linear(duration: 0.2), value: n) }
            cell(4) { ZStack { ball.id(n).transition(.asymmetric(insertion: .scale(scale: 0.3).animation(slow.delay(0.3)), removal: .opacity.animation(.linear(duration: 0.3)))) }.animation(slow, value: n) }
            cell(5) { ball.offset(y: n.isMultiple(of: 2) ? 0 : 0.5).animation(.interpolatingSpring(mass: 1, stiffness: 146, damping: 7.7, initialVelocity: n.isMultiple(of: 2) ? 700 : -700), value: n) }
            cell(6) { bar.rotationEffect(.degrees(Double(n) * 360)).animation(slow, value: n) }
            cell(7) { ball.offset(y: n.isMultiple(of: 2) ? 0 : -14).animation(.easeInOut(duration: 0.4).repeatCount(3, autoreverses: true), value: n) }
            cell(8) { ball.keyframeAnimator(initialValue: 0.0, trigger: n) { view, y in view.offset(y: y) } keyframes: { _ in CubicKeyframe(-14, duration: 0.6); CubicKeyframe(0, duration: 0.8) } }
            cell(9) { ball.phaseAnimator([0.0, -14.0], trigger: n) { view, y in view.offset(y: y) } animation: { _ in .easeInOut(duration: 0.7) } }
            cell(10) { Image(systemName: "figure.stand").font(.system(size: 22)).symbolEffect(.bounce, value: n) }
            cell(11) { Wave(at: Double(n)).fill(.orange).frame(width: 40, height: 40).animation(slow, value: n) }
            cell(12) { ball.modifier(Hop(at: Double(n))).animation(slow, value: n) }
            cell(13) { ZStack { ball.id(n).transition(.push(from: .top)) }.animation(slow, value: n).clipped() }
            cell(14) { ball.scaleEffect(x: 1, y: n.isMultiple(of: 2) ? 1 : 0.4).animation(slow, value: n) }
        }
        .padding(8)
        .foregroundStyle(.white)
    }

    private var ball: some View { Circle().fill(.orange).frame(width: 16, height: 16) }
    private var bar: some View { Capsule().fill(.orange).frame(width: 30, height: 8) }

    private func cell(_ number: Int, @ViewBuilder _ content: () -> some View) -> some View {
        content().frame(width: 48, height: 52).background(Color.white.opacity(0.08))
            .overlay(alignment: .bottomTrailing) { Text("\(number)").font(.system(size: 8)) }
    }
}

private struct Up: ViewModifier {
    let y: CGFloat
    func body(content: Content) -> some View { content.offset(y: y) }
}

nonisolated private struct Wave: Shape {
    var at: Double
    var animatableData: Double { get { at } set { at = newValue } }
    func path(in rect: CGRect) -> Path { Path(ellipseIn: CGRect(x: 12, y: 24 - 22 * abs(sin(at * .pi)), width: 16, height: 16)) }
}

nonisolated private struct Hop: GeometryEffect {
    var at: Double
    var animatableData: Double { get { at } set { at = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: 0, y: -14 * abs(sin(at * .pi)))) }
}
#endif
