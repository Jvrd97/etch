// [review:need-review] PHASE-01/212, PHASE-03/329
// summary: Chat screen replacing the #208 placeholder — message feed with the live bubble of the running turn, composer, history sheet and new-conversation button in the toolbar
// summary: PHASE-03/329 — an answer keeps arriving while another tab is open, an empty chat offers four questions to tap, a failed question has "Повторить" under it, the feed follows the answer until the person scrolls away, the microphone and the re-reading of a conversation held open stop with the screen and the app, VoiceOver says the finished answer and every problem while the chat is on screen
import SwiftUI

struct ChatView: View {
    @StateObject private var viewModel: ChatViewModel
    @State private var isHistoryOpen = false
    @State private var followsAnswer = true
    /// The tab stays alive behind another one, and VoiceOver must not read the chat over it.
    @State private var isOnScreen = false
    @Environment(\.scenePhase) private var scenePhase

    private static let bottomID = "chat-bottom"

    init() {
        _viewModel = StateObject(wrappedValue: .live())
    }

    /// For an owner that lives longer than the screen, like the root of the tab bar.
    init(viewModel: @autoclosure @escaping () -> ChatViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel())
    }

    var body: some View {
        VStack(spacing: 0) {
            content
            if let notice = viewModel.notice {
                // Outside the composer: without a conversation there is no composer, and
                // a failed "new conversation" must still be seen.
                Text(notice)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DS.Spacing.lg)
                    .padding(.vertical, DS.Spacing.sm)
                    .background(DS.Palette.background)
            }
            if viewModel.isReady {
                ChatComposer(viewModel: viewModel)
            }
        }
        .navigationTitle("Чат")
        .navigationBarTitleDisplayMode(.inline)
        .dsScreenBackground()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    isHistoryOpen = true
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .accessibilityLabel("История разговоров")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await viewModel.startNewConversation() }
                } label: {
                    Image(systemName: "square.and.pencil")
                        .accessibilityLabel("Новый разговор")
                }
                .disabled(viewModel.isTurnRunning)
            }
        }
        .task { await viewModel.refresh() }
        .onAppear {
            isOnScreen = true
            viewModel.isWatched = scenePhase == .active
        }
        .onDisappear {
            isOnScreen = false
            viewModel.isWatched = false
            // Only the microphone stops with the screen: an answer goes on until it ends or is stopped.
            viewModel.dictation.stop()
        }
        .onChange(of: viewModel.announcement) { _, new in say(new?.text) }
        .onChange(of: viewModel.notice) { _, new in say(new) }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { viewModel.dictation.stopForBackground() }
            viewModel.isWatched = isOnScreen && phase == .active
        }
        .sheet(isPresented: $isHistoryOpen) {
            ChatHistoryView(viewModel: viewModel) { isHistoryOpen = false }
        }
    }

    private func say(_ text: String?) {
        guard let text, isOnScreen, scenePhase == .active else { return }
        AccessibilityNotification.Announcement(text).post()
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.screen {
        case .loading:
            NeonLoader(label: "Загружаю…")
        case .failed(let message):
            DSErrorState(message: message) {
                Task { await viewModel.retry() }
            }
        case .empty:
            DSEmptyState(
                title: "Разговор не выбран",
                systemImage: "bubble.left.and.bubble.right",
                message: "Откройте разговор из истории или начните новый.",
                action: (label: "Новый разговор", run: {
                    Task { await viewModel.startNewConversation() }
                })
            )
        case .ready where viewModel.isConversationEmpty:
            ChatStarters { viewModel.ask($0) }
        case .ready:
            feed
        }
    }

    private var feed: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DS.Spacing.md) {
                    ForEach(viewModel.feed) { row in
                        switch row.content {
                        case .message(let message):
                            ChatMessageRow(
                                message: message, plan: message.planId.flatMap { viewModel.plans[$0] },
                                viewModel: viewModel
                            )
                        case .turn(let turn, let showsQuestion):
                            ChatTurnView(turn: turn, showsQuestion: showsQuestion)
                        }
                    }
                    if viewModel.repeatableQuestion != nil {
                        Button {
                            viewModel.repeatQuestion()
                        } label: {
                            Label("Повторить", systemImage: "arrow.clockwise")
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Palette.lime)
                                .frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("chat.repeat")
                    }
                    if viewModel.isStuck {
                        stuckBanner
                    }
                    Color.clear.frame(height: 1).id(Self.bottomID)
                }
                .padding(DS.Spacing.lg)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .followsBottom($followsAnswer)
            .onChange(of: viewModel.messages.count) { scrollToBottom(proxy) }
            .onChange(of: viewModel.turn?.text) { scrollToBottom(proxy) }
            .onChange(of: viewModel.turn?.id) { _, started in
                // A question just asked is worth seeing wherever the feed was.
                if started != nil { followsAnswer = true }
                scrollToBottom(proxy)
            }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        guard followsAnswer else { return }
        proxy.scrollTo(Self.bottomID, anchor: .bottom)
    }

    private var stuckBanner: some View {
        VStack(spacing: DS.Spacing.sm) {
            Text("Сервер ещё пишет этот ответ, он появится здесь сам. Если ответа долго нет, сбросьте разговор.")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.warning)
                .multilineTextAlignment(.center)
            Button {
                Task { await viewModel.reset() }
            } label: {
                Text("Сбросить разговор").padding(.horizontal, DS.Spacing.lg)
            }
            .buttonStyle(LimeButtonStyle(prominent: false))
            .fixedSize()
        }
        .frame(maxWidth: .infinity)
    }
}

/// An empty chat: what can be asked here, one tap each.
private struct ChatStarters: View {
    let ask: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                Text("Спросите о своих данных")
                    .font(DS.Typography.section)
                    .foregroundStyle(DS.Palette.textPrimary)
                Text("Чат видит ваши записи, сон и тренировки. Начните с готового вопроса или напишите свой.")
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.textSecondary)
                    .padding(.bottom, DS.Spacing.sm)
                ForEach(ChatViewModel.starters, id: \.self) { question in
                    Button { ask(question) } label: {
                        Card {
                            HStack {
                                Text(question)
                                    .font(DS.Typography.body)
                                    .foregroundStyle(DS.Palette.textPrimary)
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .foregroundStyle(DS.Palette.lime)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("chat.starter")
                }
            }
            .padding(DS.Spacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

private extension View {
    /// Turns `isFollowing` off while the person scrolls and back on when they stop near the end. The phases
    /// of a scroll are only known since iOS 18; before that the feed always follows, as it used to.
    @ViewBuilder
    func followsBottom(_ isFollowing: Binding<Bool>) -> some View {
        if #available(iOS 18, *) {
            onScrollPhaseChange { _, phase, context in
                switch phase {
                case .tracking, .interacting:
                    isFollowing.wrappedValue = false
                case .idle:
                    let left = context.geometry.contentSize.height - context.geometry.visibleRect.maxY
                    isFollowing.wrappedValue = left < ChatFeed.nearBottom
                default:
                    break
                }
            }
        } else {
            self
        }
    }
}
