import SwiftUI

// The Update group on Your desktop: the way in, the restart, and what came of it. As drawn for the desktop's own page at
// phone width (Designs/Undrawn screens, section 1), with this app's cards.

extension RestartUpdate {
    /// Only an admin account sees it, and only when the desktop says it can do this. Once started it stays, also while
    /// the desktop is closed for the restart.
    func shown(_ connection: Connection) -> Bool {
        if card != .idle || question != nil { return true }
        return connection.offersRemoteUpdate && connection.isConnected && connection.desktop?.isAdmin == true
    }
}

/// The question's sheet, and what the restart listens to while the screen is open. It draws nothing itself.
struct RestartUpdateWatcher: View {
    let update: RestartUpdate
    let connection: Connection
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Color.clear
            .sheet(isPresented: Binding(get: { update.question != nil }, set: { if !$0 { update.cancel() } })) {
                RestartUpdateSheet(update: update)
            }
            .onChange(of: connection.desktop?.serverVersion) { _, version in if let version { update.heard(version) } }
            .onChange(of: connection.desktop?.deviceId) { _, _ in update.forget() }
            .onChange(of: phase) { _, now in
                if now == .background { update.wentAway() }
                if now == .active { update.cameBack() }
            }
            .onDisappear { update.left() }
    }
}

struct RestartUpdateCard: View {
    let update: RestartUpdate

    private struct Words {
        var symbol: String?
        var tint = Palette.goldText
        var title: String
        var note: String
        var button: String?
    }

    private var words: Words {
        switch update.card {
        case .idle:
            return Words(symbol: "arrow.down.to.line", title: "Restart to update", note: "Look for an update downloaded on your computer. Asks for your password.")
        case .nothing(let running):
            return Words(symbol: "checkmark", tint: Palette.success, title: "No update is downloaded",
                         note: "\(RestartUpdateCard.runs(running))When your computer has downloaded an update, you can restart into it here.", button: "Look again")
        case .restarting(let version):
            return Words(title: "Restarting into \(version)", note: "This screen will say when Kairos is back.")
        case .back(let version):
            return Words(symbol: "checkmark", tint: Palette.success, title: "Kairos \(version) is running", note: "This \(Device.noun) is connected to it again.")
        case .lost:
            return Words(symbol: "exclamationmark.circle", tint: Palette.danger, title: "Kairos has not come back yet",
                         note: "The new version is not answering. Check the computer it runs on.", button: "Check again")
        case .stayed(let running, let wanted):
            return Words(symbol: "exclamationmark.circle", title: "Kairos is still running \(running)",
                         note: "It did not restart into \(wanted). Something may have started on that computer first.", button: "Try again")
        }
    }

    static func runs(_ version: String) -> String {
        version.isEmpty || version == "unknown" ? "" : "Kairos \(version) is running. "
    }

    var body: some View {
        Group {
            if update.card == .idle {
                Button {
                    Haptics.tap()
                    update.ask()
                } label: { row(chevron: true) }
                .buttonStyle(PressStyle(scale: 0.985))
            } else {
                VStack(spacing: 0) {
                    row(chevron: false)
                    if let button = words.button { action(button) }
                }
            }
        }
        .background(Palette.surface, in: shape)
        .overlay(shape.strokeBorder(lostIt ? Palette.danger.opacity(0.45) : Palette.line, lineWidth: 1))
        .accessibilityIdentifier("update-card")
        .onChange(of: update.card) { _, new in
            if new != .idle { AccessibilityNotification.Announcement(words.title).post() }
        }
    }

    private var lostIt: Bool {
        if case .lost = update.card { return true }
        return false
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.group, style: .continuous) }

    private func row(chevron: Bool) -> some View {
        HStack(spacing: 12) {
            Group {
                if let symbol = words.symbol {
                    Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                } else {
                    ProgressView().tint(Palette.gold)
                }
            }
            .foregroundStyle(words.tint)
            .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(words.title).font(KFont.ui(16)).foregroundStyle(Palette.ink)
                Text(words.note)
                    .font(KFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkFaint)
            }
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.inkFaint)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 66)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func action(_ title: String) -> some View {
        Button {
            Haptics.tap()
            if case .lost = update.card { Task { await update.look() } } else { update.ask() }
        } label: {
            Text(title)
                .font(KFont.ui(15, .medium))
                .foregroundStyle(Palette.ink)
                .frame(maxWidth: .infinity, minHeight: 44)
                .overlay(Capsule().strokeBorder(Palette.lineStrong, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .disabled(update.working)
        .opacity(update.working ? 0.55 : 1)
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }
}

/// The question: the password (and a code), then the version by name and the button that restarts into it.
struct RestartUpdateSheet: View {
    let update: RestartUpdate
    /// Typed here only. Both are emptied the moment they are sent, whatever the answer.
    @State private var password = ""
    @State private var code = ""
    @FocusState private var focus: Field?

    private enum Field { case password, code }

    private var offer: RestartUpdate.Offer? {
        if case .restart(let offer) = update.question { return offer }
        return nil
    }

    var body: some View {
        FittedSheet(estimate: 460) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(title)
                        .font(KFont.ui(21, .semibold, relativeTo: .title3))
                        .foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(message, id: \.self) { line in
                        Text(line)
                            .font(KFont.ui(15, relativeTo: .subheadline))
                            .foregroundStyle(Palette.inkDim)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                if let offer, !offer.busy.isEmpty { busy(offer.busy) }
                if asksPassword { fields }
                if let problem = update.problem {
                    Label(problem, systemImage: "exclamationmark.circle")
                        .font(KFont.ui(14.5, relativeTo: .subheadline))
                        .foregroundStyle(Palette.danger)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("update-problem")
                }
                VStack(spacing: 4) {
                    GoldButton(title: offer == nil ? "Continue" : "Restart to update") { send() }
                        .disabled(!ready)
                        .opacity(ready ? 1 : 0.55)
                        .overlay { if update.working { ProgressView().tint(Palette.onGold).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 20) } }
                    QuietButton(title: "Cancel") { update.cancel() }
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 24)
            .padding(.top, 34)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(Motion.snappy, value: update.question)
            .animation(Motion.snappy, value: update.problem)
        }
        .onChange(of: update.problem) { _, new in
            if let new { AccessibilityNotification.Announcement(new).post() }
        }
        .onDisappear { password = ""; code = "" }
    }

    private var asksPassword: Bool { offer?.asksPassword ?? true }
    private var asksCode: Bool { offer?.twoStep ?? true }
    private var ready: Bool {
        guard !update.working else { return false }
        guard asksPassword else { return true }
        return !password.isEmpty && (offer == nil || !asksCode || code.count == 6)
    }

    private var title: String {
        guard let offer else { return "Look for an update" }
        return "Kairos \(offer.version) is ready"
    }

    private var message: [String] {
        guard let offer else {
            let name = update.username
            return ["Restarting your computer needs your own sign-in, so this asks for \(name.isEmpty ? "your password" : "the password of \(name)"). It goes to your desktop only and is not kept on this \(Device.noun)."]
        }
        let running = offer.running.isEmpty || offer.running == "unknown" ? "" : " It is running \(offer.running)."
        var lines = ["Downloaded on the computer Kairos runs on.\(running)",
                     "Kairos closes on that computer, installs \(offer.version) and opens again. This \(Device.noun) loses its connection for a few minutes."]
        if offer.asksPassword, offer.twoStep { lines.append("Each code works once, so wait for the next one in your authenticator app.") }
        return lines
    }

    private var fields: some View {
        VStack(spacing: 10) {
            field("Your password") {
                SecureField("", text: $password)
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .submitLabel(asksCode ? .next : .go)
                    .onSubmit { if asksCode { focus = .code } else { send() } }
                    .accessibilityLabel("Your password")
            }
            if asksCode {
                field(offer == nil ? "Authenticator code, if you use one" : "New authenticator code") {
                    TextField("", text: $code, prompt: Text("6 digits").foregroundStyle(Palette.inkFaint))
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .focused($focus, equals: .code)
                        .onChange(of: code) { code = String(code.filter { $0.isASCII && $0.isNumber }.prefix(6)) }
                        .accessibilityLabel("Authenticator code")
                }
            }
        }
        .disabled(update.working)
    }

    private func field(_ title: String, @ViewBuilder _ entry: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(KFont.ui(13, .medium, relativeTo: .footnote))
                .foregroundStyle(Palette.inkFaint)
                .accessibilityHidden(true)
            entry()
                .font(KFont.ui(16))
                .foregroundStyle(Palette.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 60)
        .kCard(radius: Radius.field, raised: true)
    }

    private func busy(_ lines: [String]) -> some View {
        let one = lines.count == 1 && lines[0].hasPrefix("1 ")
        return VStack(alignment: .leading, spacing: 8) {
            Text("Not restarting yet").font(KFont.ui(15, .semibold, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
            ForEach(lines, id: \.self) { line in
                HStack(spacing: 10) {
                    Image(systemName: symbol(line))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Palette.goldText)
                        .frame(width: 20)
                    Text(line).font(KFont.ui(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
                }
                .accessibilityElement(children: .combine)
            }
            Text("Try again when \(one ? "that is" : "these are") done.")
                .font(KFont.ui(14, relativeTo: .footnote))
                .foregroundStyle(Palette.inkDim)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.gold.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).strokeBorder(Palette.gold.opacity(0.55), lineWidth: 1))
    }

    private func symbol(_ line: String) -> String {
        if line.contains("repl") { return "bubble.left" }
        if line.contains("video") { return "play.rectangle" }
        if line.contains("call") { return "phone" }
        return "checklist"
    }

    private func send() {
        guard ready else { return }
        focus = nil
        let typed = (password, code)
        password = ""
        code = ""
        Task { await update.send(password: typed.0, code: typed.1) }
    }
}
