import SwiftUI

/// The design's email detail screen: subject, sender, body, and reply.
struct EmailDetailView: View {
    @ScaledMetric(relativeTo: .body) private var bodyFontSize: CGFloat = 17
    @State private var detail: EmailDetail
    @State private var bodyHeight: CGFloat = 44
    @State private var keepsReplyButtonVisible = false
    @FocusState private var replyFocused: Bool
    @AccessibilityFocusState private var replyButtonFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let replyDividerID = "replyDivider"

    init(
        email: EmailSummary, client: APIClient, mailbox: Mailbox, initialBody: MessageBody? = nil,
        isInboxMessage: Bool? = nil, onMarkedRead: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        _detail = State(
            initialValue: EmailDetail(
                email: email, client: client, mailbox: mailbox, initialBody: initialBody,
                isInboxMessage: isInboxMessage, onMarkedRead: onMarkedRead))
    }

    private var email: EmailSummary { detail.email }

    private var isComposerShown: Bool {
        switch detail.reply {
        case .composing, .sending, .failed: true
        case .closed, .sent: false
        }
    }

    private var motion: ReplyMotion { ReplyMotion(reduceMotion: reduceMotion) }

    var body: some View {
        ScrollViewReader { proxy in
            reader
                // The keyboard and composer shrink the visible area. Follow them so the
                // button that opened the reply stays in view, until the user scrolls away.
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentInsets.bottom
                } action: { _, _ in
                    guard isComposerShown, keepsReplyButtonVisible else { return }
                    withAnimation(reduceMotion ? nil : motion.animation(opening: true)) {
                        proxy.scrollTo(Self.replyDividerID, anchor: .bottom)
                    }
                }
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { keepsReplyButtonVisible = false }
                }
        }
        .accessibilityIdentifier("readerScroll")
        .background(Color(.surface))
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.visible, for: .navigationBar)
        .safeAreaInset(edge: .bottom) {
            if isComposerShown {
                ReplyComposer(detail: detail, focused: $replyFocused)
                    .transition(motion.composerTransition)
            }
        }
        .animation(motion.animation(opening: isComposerShown), value: isComposerShown)
        .onChange(of: isComposerShown) { _, shown in
            guard !shown else { return }
            // Drop the keyboard with the composer rather than after its transition.
            replyFocused = false
            if detail.reply == .closed { replyButtonFocused = true }
        }
        .task {
            await detail.load()
        }
    }

    private var reader: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(email.subject ?? String(localized: "(No subject)"))
                    .font(CookieFont.text(.bold, size: 28, relativeTo: .title))
                    .foregroundStyle(Color(.primaryText))
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 16)
                Color(.hairline).frame(height: 1)
                sender
                    .padding(.horizontal, 20)
                    .padding(.vertical, 18)
                bodySection
                    .padding(.horizontal, 20)
                replyDivider
                    .padding(.horizontal, 20)
                    .padding(.top, 32)
                    .id(Self.replyDividerID)
                if detail.reply == .sent {
                    Text("Reply sent to \(detail.replyRecipientDisplayName).")
                        .font(CookieFont.text(.regular, size: 14, relativeTo: .footnote))
                        .foregroundStyle(Color(.tagSageText))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 14)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                Spacer(minLength: 48)
            }
        }
    }

    private var sender: some View {
        let tone = AvatarTone.index(for: email.senderName)
        return HStack(alignment: .top, spacing: 12) {
            Text(email.senderName.prefix(1).uppercased())
                .font(CookieFont.text(.semibold, size: 16, relativeTo: .body))
                .foregroundStyle(Color(EmailRow.avatarText[tone]))
                .frame(width: 40, height: 40)
                .background(Color(EmailRow.avatarBackground[tone]), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(email.senderName)
                    .font(CookieFont.text(.semibold, size: 17, relativeTo: .body))
                    .foregroundStyle(Color(.primaryText))
                    .lineLimit(1)
                Text(
                    email.isSent
                        ? (detail.email.canReply
                            ? "To: \(detail.replyRecipientDisplayName)"
                            : String(localized: "No recipient"))
                        : String(localized: "to me")
                )
                .font(CookieFont.text(.regular, size: 14, relativeTo: .subheadline))
                .foregroundStyle(Color(.secondaryText))
            }
            Spacer()
            Text(RelativeSentTime.string(for: email.sentAt))
                .font(CookieFont.mono(size: 12, relativeTo: .caption))
                .foregroundStyle(Color(.secondaryText))
                .padding(.top, 3)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var bodySection: some View {
        switch detail.body {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
        case .failed:
            VStack(spacing: 12) {
                Text("Message unavailable")
                    .font(CookieFont.text(.semibold, size: 17, relativeTo: .body))
                Text("Check your connection and try again.")
                    .font(CookieFont.text(.regular, size: 15, relativeTo: .subheadline))
                    .foregroundStyle(Color(.secondaryText))
                Button("Retry") {
                    Task { await detail.load() }
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        case .loaded(let message):
            if let html = message.bodyHtml, !html.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    if !detail.showsRemoteImages {
                        Button("Show images", systemImage: "photo") {
                            detail.showRemoteImages()
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("showRemoteContent")
                    }
                    EmailBodyView(
                        html: html, blocksRemoteContent: !detail.showsRemoteImages, baseFontSize: bodyFontSize,
                        contentHeight: $bodyHeight
                    )
                    .frame(height: bodyHeight)
                    .accessibilityIdentifier("messageBody")
                }
            } else {
                Text(message.bodyText ?? "")
                    .font(CookieFont.text(.regular, size: 17, relativeTo: .body))
                    .foregroundStyle(Color(.primaryText))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("messageBody")
            }
        }
    }

    private var replyDivider: some View {
        let open = isComposerShown
        return HStack(spacing: 12) {
            Color(.hairline).frame(height: 1)
            Button {
                if open {
                    detail.closeReply()
                } else {
                    keepsReplyButtonVisible = true
                    detail.openReply()
                }
            } label: {
                Image(systemName: open ? "xmark" : "arrowshape.turn.up.left")
                    .contentTransition(motion.glyphTransition)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(open ? Color(.surface) : Color(.primaryText))
                    .frame(width: 44, height: 44)
                    .background(open ? Color(.primaryText) : Color(.surface), in: .circle)
                    .overlay(Circle().strokeBorder(open ? Color(.primaryText) : Color(.hairline)))
            }
            .keyboardShortcut(open ? nil : KeyboardShortcut("r"))
            .accessibilityLabel(open ? Text("Close reply") : Text("Reply to \(detail.replyRecipientDisplayName)"))
            .accessibilityFocused($replyButtonFocused)
            .accessibilityIdentifier("toggleReply")
            .disabled(detail.reply == .sending || !detail.email.canReply)
            Color(.hairline).frame(height: 1)
        }
    }
}

#if DEBUG
    @MainActor
    private func previewDetail(bodyHTML: String?, bodyText: String?, status: Int = 200) -> some View {
        let tokens = TokenProvider(current: { "preview" }, renewed: { "preview" }, invalidate: {})
        let html = bodyHTML.map { "\"\($0.replacingOccurrences(of: "\"", with: "\\\""))\"" } ?? "null"
        let text = bodyText.map { "\"\($0)\"" } ?? "null"
        let client = APIClient(tokens: tokens) { request in
            guard let url = request.url,
                let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
            else { throw URLError(.badURL) }
            return (Data(#"{"id":"1","body_html":\#(html),"body_text":\#(text)}"#.utf8), response)
        }
        return NavigationStack {
            EmailDetailView(email: InboxPreviewData.emails[0], client: client, mailbox: Mailbox(client: client))
        }
    }

    #Preview("HTML body") {
        previewDetail(
            bodyHTML: "<p>Hi Allister,</p><p>We've outlined the final terms below.</p><h2>Key terms</h2>"
                + "<ul><li>Lead investor takes one board seat.</li><li>Option pool topped up to 12%.</li></ul>"
                + "<img src='https://example.com/pixel.gif' width='1' height='1'>",
            bodyText: "Hi Allister")
    }

    #Preview("Text body") {
        previewDetail(bodyHTML: nil, bodyText: "Hi Allister,\n\nAre you both still coming on Sunday?\n\nMum")
    }

    #Preview("Failed") {
        previewDetail(bodyHTML: nil, bodyText: nil, status: 500)
    }
#endif
