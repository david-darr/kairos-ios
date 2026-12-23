import SwiftUI

/// A waiting approval on the call screen: the card the chats use, with the phrase to say while the call listens for it.
/// Nothing shows unless the desktop can take an answer by voice. There is no board for it: it is the chats' `Approve`
/// card on Call B, between the captions and the keys.
struct CallApprovalPanel: View {
    let approver: CallApprover
    /// Sends the answer given on the card; the last part hears why it did not go through.
    let answer: (PendingRequest, PendingRequest.Choice, @escaping (String) -> Void) -> Void
    @State private var failed: String?
    /// Goes up when an answer did not go through, so the card offers its buttons again.
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 10) {
            if let last = approver.last {
                Label(last.text, systemImage: last.kind == .approved ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(KFont.ui(15, .medium, relativeTo: .subheadline))
                    .foregroundStyle(last.kind == .approved ? Palette.success : Palette.inkDim)
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .kGlass(Capsule())
            }
            if let request = approver.request {
                ScrollView {
                    RequestCard(
                        request: request,
                        onChoice: { choice in
                            failed = nil
                            approver.tapped()
                            answer(request, choice) { why in
                                guard approver.request?.id == request.id else { return }
                                failed = why
                                attempt += 1
                            }
                        },
                        onRespond: { _, _ in },
                        voice: approver.cardVoice)
                        .id("\(request.id)-\(attempt)")
                        .padding(.vertical, 2)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                // A short card sits by the keys; a tall one opens at its top and scrolls.
                .defaultScrollAnchor(.bottom, for: .alignment)
                .frame(maxWidth: 520)
                if let failed {
                    Text(failed)
                        .font(KFont.ui(13.5, relativeTo: .footnote))
                        .foregroundStyle(Palette.danger)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, approver.request == nil && approver.last == nil ? 0 : 14)
        .animation(Motion.gentle, value: approver.request?.id)
        .animation(Motion.gentle, value: approver.last)
        .onChange(of: approver.request?.id) { failed = nil }
    }
}

extension CallSession {
    /// The approval waiting in the call's own conversation: the running turn's, else a card its bot left open.
    static func waitingApproval(_ session: CallCenter.Session?) -> PendingRequest? {
        guard let session else { return nil }
        let store = ChatStore.shared
        if let id = session.chatID, let run = store.runs[id], run.isRunning, let request = run.request {
            return request.kind == .approval ? request : nil
        }
        guard !session.chatCall, !session.bot.id.isEmpty else { return nil }
        // A sign-in or a computer step is finished on the desktop, not approved.
        return store.botChat(session.bot.id).requests.first { request in
            request.kind == .approval && !request.choices.contains { $0.id.hasPrefix("resume:") }
        }
    }

    /// The person answered on the call screen's card.
    static func answer(_ request: PendingRequest, _ choice: PendingRequest.Choice, session: CallCenter.Session?,
                       failed: @escaping (String) -> Void) {
        #if DEBUG
        debugAnswers.append("\(request.id) \(choice.id)")
        #endif
        guard let session else { return }
        if session.chatCall, let id = session.chatID {
            ChatStore.shared.modelChat(id).answer(request, choice: choice, failed: failed)
        } else {
            ChatStore.shared.botChat(session.bot.id).answer(request, choice: choice, failed: failed)
        }
    }
}
