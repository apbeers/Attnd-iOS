// AssistantView.swift
// Attnd (app + App Clip)
//
// Ask Attnd's frame and chat (iOS, Nov 21, 2026: one continuous chat; it replaced the plan page
// and its dock). Only with Apple Intelligence's on-device model (`AppState.hasAssistant`); without
// it (and in screenshot mode) the floating search button and sheet instead.
//   - Closed: the floating Liquid Glass "Ask Attnd" button (`sparkles`, bottom-trailing on every
//     tab) with a small peek of what is next ("Next: Juniper Lane · 11:00 AM · Main Stage",
//     `PlanDock.summaryLine`).
//   - Open: a full-screen cover (`PlanPageHost`, presented by ContentView) with its own
//     navigation stack (`AssistantController.pagePath`: cards tapped in the chat push the item's
//     normal detail; Back returns to the chat) and a Close button.
//   - The chat (`PlanChatView`): live hints at the top (running late, the recap, gap fillers,
//     skipped items), Your Day before the first turn, the turns with their components, the
//     working line, a pending change as a proposal card with Apply / Cancel, the Undo pill, and
//     the follow-up chips and composer as the scroll view's bottom inset.
//   - Wide windows (iPhone Duo unfolded, regular width): the chat and the last component it
//     showed (or the planning board) side by side, one controller for both; split on the fold
//     by `PanePair`, at the top of the cover only.
// There is no Search / Ask / Plan toggle: the app picks the path of every turn.

import SwiftUI

// MARK: - The My plan button (every tab)

extension View {
    /// The floating "Ask Attnd" button (with its peek) over a tab's content.
    func planButton() -> some View {
        modifier(PlanButtonModifier())
    }
}

private struct PlanButtonModifier: ViewModifier {
    @Environment(AppState.self) private var appState

    func body(content: Content) -> some View {
        // Siblings in a ZStack: the extra safe area applies to the content only, so the button
        // itself sits right above the tab bar (as the search button does).
        ZStack {
            content
                .safeAreaPadding(.bottom, FloatingSearchButtonMetrics.reservedHeight)
            ReservedRegionAvoiding {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        // One glass container (batch 7: an empty glass circle showed beside the
                        // button on the Duo's outer display; the shape is now drawn in one place).
                        GlassEffectContainer {
                            FloatingPlanButton(peek: appState.planButtonPeek) {
                                appState.openPlanPage(fromButton: true)
                            }
                        }
                        .debugFloatingFrame("plan_button")
                        .padding(.trailing, FloatingSearchButtonMetrics.trailingPadding)
                        .padding(.bottom, FloatingSearchButtonMetrics.bottomPadding)
                    }
                }
                // Stays put (under the keyboard) while a tab's own search field is typing.
                .ignoresSafeArea(.keyboard)
            }
        }
    }
}

extension View {
    /// API-037: `ref` is open for Ask Attnd while this view is on screen (item, place or update detail).
    func tracksOpenDetail(_ ref: EntityRef) -> some View {
        modifier(OpenDetailTracker(ref: ref))
    }
}

private struct OpenDetailTracker: ViewModifier {
    let ref: EntityRef
    @Environment(AppState.self) private var appState
    @State private var registered: EntityRef?

    func body(content: Content) -> some View {
        content
            .onAppear { register(ref) }
            .onDisappear { unregister() }
            .onChange(of: ref) { _, new in if registered != nil { register(new) } }
    }

    private func register(_ ref: EntityRef) {
        unregister()
        appState.detailAppeared(ref)
        registered = ref
    }

    private func unregister() {
        if let registered { appState.detailDisappeared(registered) }
        registered = nil
    }
}

extension AppState {
    /// The My plan button's peek: "Next: …" once there is a plan; nil without one (just the icon).
    var planButtonPeek: String? {
        guard let bundle = currentBundle, let plan = planner.plan, !plan.isEmpty else { return nil }
        return PlanDock.summaryLine(plan: plan, bundle, now: .now)
    }
}

/// A Liquid Glass capsule with sparkles and the plan's peek ("My plan" for VoiceOver).
struct FloatingPlanButton: View {
    var peek: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.title3.weight(.semibold))
                if let peek {
                    Text(peek)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                        .frame(maxWidth: 200, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, peek == nil ? 0 : 14)
            .frame(minWidth: FloatingSearchButtonMetrics.size, minHeight: FloatingSearchButtonMetrics.size)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .floatingGlyphStyle()
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ask Attnd")
        .accessibilityValue(peek ?? "")
        .accessibilityHint("Opens Ask Attnd. Ask, search or change your schedule.")
        .accessibilityAddTraits(.isButton)
        .keyboardShortcut("f", modifiers: .command)
    }
}

// MARK: - The page (full-screen cover)

/// The cover's root: My plan is one continuous chat (iOS, Nov 21, 2026). Compact width (phones,
/// iPhone Duo folded): the chat alone. Regular width (iPhone Duo unfolded): the chat column and
/// the last component it showed, large, side by side (`PanePair`: split on the fold, at the
/// top of the cover only). All state (transcript, composer text, proposal, working line) is the
/// controller's, so folding mid-conversation keeps it.
struct PlanPageHost: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        // The chat is the primary pane, always the same view; the last component joins it side by
        // side on regular width when wider than tall (a tall inner display shows the chat alone).
        PanePair(showsSecondary: horizontalSizeClass == .regular, axes: .horizontal, primaryRatio: 0.4) { _ in
            PlanChatStack()
        } secondary: {
            NavigationStack {
                LastComponentPane()
                    .navigationTitle("My Schedule")
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .modifier(PageLiveTasks())
    }
}

/// The chat in its own navigation stack (cards tapped in it push the item's detail).
private struct PlanChatStack: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var assistant = appState.assistant
        NavigationStack(path: $assistant.pagePath) {
            // No wrapper around the chat (build 167 regression: a GeometryReader wrapper sized the
            // chat itself and the composer ended up under the keyboard). The composer is the scroll
            // view's bottom safe-area inset, so the system keeps it above the keyboard and the home
            // indicator; folded there is no fold, unfolded the arrangement splits on it, and the
            // camera housings are in the system safe area.
            PlanChatView()
                .navigationTitle("Ask Attnd")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { PageCloseItem() }
                .navigationDestination(for: SearchTarget.self) { target in
                    SearchDestinationView(target: target)
                }
                .navigationDestination(for: Location.self) { location in
                    LocationDetailView(location: location)
                }
                .navigationDestination(for: HeartedListRoute.self) { route in
                    HeartedListView(savedPlacesOnly: route.savedPlacesOnly)
                }
        }
    }
}

/// Wide layouts: the last component the chat showed (not text or chips), large; before any, the
/// day in My schedule.
private struct LastComponentPane: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let assistant = appState.assistant
        let turns = assistant.transcript + (assistant.answer.map { [$0] } ?? [])
        let last = turns.reversed().lazy.compactMap { turn -> (AssistantController.Turn, Int, AssistantBlock)? in
            guard let index = turn.blocks.lastIndex(where: { !$0.isChips && $0.type != "text" && $0.type != "confirm" }) else { return nil }
            return (turn, index, turn.blocks[index])
        }.first
        VStack(spacing: 0) {
            if last != nil {
                Picker("Show", selection: $showsBoard) {
                    Text("Your Day").tag(true)
                    Text("Last Answer").tag(false)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            if showsBoard || last == nil {
                // The planning board (iPhone Duo unfolded): the day, its route, and drop to add.
                PlanningBoard()
            } else if let last {
                ScrollView {
                    AssistantBlockView(block: last.2, turn: last.0, index: last.1)
                        .padding(16)
                }
            }
        }
        // A new answer with a component shows it; the board is one tap away.
        .onChange(of: last?.0.id) { _, id in if id != nil { showsBoard = false } }
    }

    @State private var showsBoard = true
}


private struct PageCloseItem: ToolbarContent {
    @Environment(AppState.self) private var appState

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Close", systemImage: "xmark", role: .close) {
                appState.assistant.closePage()
            }
        }
    }
}

/// Keyboard up / down when the controller asks (no plan yet, a request typed elsewhere).
private struct DockFocus: ViewModifier {
    var focused: FocusState<Bool>.Binding

    @Environment(AppState.self) private var appState

    func body(content: Content) -> some View {
        let assistant = appState.assistant
        content
            .task {
                try? await Task.sleep(for: .milliseconds(450))
                if !Task.isCancelled, assistant.consumeFocusRequest() { focused.wrappedValue = true }
            }
            .onChange(of: assistant.focusSerial) {
                if assistant.consumeFocusRequest() { focused.wrappedValue = true }
            }
            .onChange(of: assistant.blurSerial) {
                focused.wrappedValue = false
            }
    }
}

/// While the page is shown: live hints once a minute, distances (location already permitted).
private struct PageLiveTasks: ViewModifier {
    @Environment(AppState.self) private var appState

    func body(content: Content) -> some View {
        content
            .usesUserLocation(heading: false)
            .task {
                while !Task.isCancelled {
                    appState.assistant.refreshLive()
                    try? await Task.sleep(for: .seconds(60))
                }
            }
    }
}

// MARK: - The chat

/// My plan as one chat: the history (per event, ≤ 40 turns), each answer's text and components
/// inline and interactive, the working line while a turn runs, a pending plan change as a card
/// with Apply, the Undo card after one, follow-up chips above the composer. Typing does nothing
/// until Return. Before anything is asked: the day in My schedule.
private struct PlanChatView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var inputFocused: Bool
    /// Stays at the bottom as content arrives and the keyboard comes and goes, until the person
    /// scrolls up; sending a message brings it back to the bottom.
    @State private var followsBottom = true
    @State private var atBottom = true

    var body: some View {
        let assistant = appState.assistant
        let chips = followUps
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    // Running late, the recap, gap fillers and skipped items (assistant spec §6).
                    let live = assistant.live
                    if live.runningLate != nil || live.recapReady || !live.gaps.isEmpty || !live.skipped.isEmpty {
                        LiveHintsView(live: live)
                            .id("live")
                    }
                    if assistant.transcript.isEmpty && assistant.answer == nil {
                        ComponentView(component: Component(type: "my_day"))
                    }
                    ForEach(assistant.transcript) { turn in
                        ChatTurnView(turn: turn, hidesChips: turn.id == assistant.transcript.last?.id)
                            .id(turn.id)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                    if let answer = assistant.answer, answer.streaming || !assistant.transcript.contains(where: { $0.id == answer.id }) {
                        ChatTurnView(turn: answer, hidesChips: true)
                            .id(answer.id)
                    }
                    if let stage = assistant.stage, assistant.busy != nil {
                        WorkingLine(text: stage)
                            .id("working")
                    }
                    if let proposal = assistant.proposal, let preview = assistant.preview {
                        ProposalCard(proposal: proposal, preview: preview)
                            .id("proposal")
                    }
                    if let pill = assistant.undoPill {
                        UndoPillView(pill: pill)
                            .id("undo")
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(16)
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy, value: assistant.transcript.count)
            }
            .scrollDismissesKeyboard(.interactively)
            // Opens at the bottom, and keeps the bottom in place when the content or the container
            // (keyboard, chips, cards) changes size while the bottom is shown.
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            // The composer and chips are the scroll view's bottom inset: the content's bottom always
            // clears them, and the keyboard moves the inset with its own animation (no offsets).
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 8) {
                    // API-037: what the chat was opened with, while it is the subject.
                    if let name = assistant.openChipName {
                        OpenFocusChip(name: name) { assistant.dropOpenFocus() }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 6)
                    }
                    if !chips.isEmpty, assistant.busy == nil {
                        ChipRow(chips: chips.enumerated().map { ChipItem(id: String($0.offset), label: $0.element.label) }) { item in
                            guard let index = Int(item.id), index < chips.count else { return }
                            followsBottom = true
                            assistant.chip(chips[index])
                        }
                        .padding(.horizontal, 6)
                    }
                    AssistantInputBar(focused: $inputFocused, onSend: { send(proxy) })
                        .debugFloatingFrame("composer")
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height - geometry.contentInsets.bottom
                    >= geometry.contentSize.height - 48
            } action: { _, isAtBottom in
                atBottom = isAtBottom
            }
            .onScrollPhaseChange { _, phase in
                // Only the person's own scrolling decides whether we stop following the bottom.
                if phase == .idle || phase == .decelerating { followsBottom = atBottom }
            }
            // The keyboard (or the chips row) changed the visible height: back to the bottom.
            .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { _, _ in
                if followsBottom { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: assistant.transcript.last?.id) { scrollDown(proxy) }
            .onChange(of: assistant.proposal) { scrollDown(proxy) }
            .onChange(of: assistant.stage) { scrollDown(proxy) }
            .onChange(of: assistant.undoPill?.id) { scrollDown(proxy) }
        }
        .modifier(DockFocus(focused: $inputFocused))
    }

    private var followUps: [AssistantChip] {
        guard let last = appState.assistant.transcript.last else { return [] }
        for case .chips(let chips) in last.blocks.reversed() { return chips }
        return []
    }

    /// To the bottom, animated, unless the person scrolled up since sending.
    private func scrollDown(_ proxy: ScrollViewProxy) {
        guard followsBottom else { return }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { proxy.scrollTo("bottom", anchor: .bottom) }
    }

    private func send(_ proxy: ScrollViewProxy) {
        let text = appState.assistant.draft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        followsBottom = true
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.32)) {
            appState.assistant.draft = ""
            appState.assistant.submit(text)
        }
        // The new bubble and the working line in view.
        Task { @MainActor in
            await Task.yield()
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }
}

/// API-037: "Asking about Juniper Lane" with a close button ("Stop asking about Juniper Lane").
private struct OpenFocusChip: View {
    let name: String
    let close: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "scope")
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text(AssistantOpenContext.chipText(name))
                .lineLimit(1)
                .truncationMode(.tail)
            Button(action: close) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 28, minHeight: 28)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AssistantOpenContext.closeLabel(name))
        }
        .font(.footnote.weight(.semibold))
        .padding(.leading, 10)
        .padding(.trailing, 2)
        .padding(.vertical, 2)
        .background(.thinMaterial, in: .capsule)
    }
}

/// The live hints at the top of the chat (as Android's `PlanChat`): the running-late card with its
/// chips, the day's recap once today's plan has ended, and the gap fillers' lines with their chips
/// and the skipped items' chips (each with a dismiss button). Chips apply at once with Undo
/// (`hintChip`). Nothing when there is none (organizer changes show in My schedule).
private struct LiveHintsView: View {
    let live: LiveHints

    @Environment(AppState.self) private var appState

    var body: some View {
        let assistant = appState.assistant
        VStack(alignment: .leading, spacing: 12) {
            if let late = live.runningLate {
                RunningLateCard(late: late)
            }
            if live.recapReady {
                ComponentView(component: ComponentCatalogue.component(.summary("recap")))
            }
            if !live.gaps.isEmpty || !live.skipped.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(live.gaps.enumerated()), id: \.offset) { _, gap in
                        Text(gap.text)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(Array(live.gaps.enumerated()), id: \.offset) { _, gap in
                                Button(gap.chip.label) { assistant.hintChip(gap.chip) }
                                    .buttonStyle(.bordered)
                                    .buttonBorderShape(.capsule)
                                    .controlSize(.small)
                            }
                            ForEach(Array(live.skipped.enumerated()), id: \.offset) { _, chip in
                                HStack(spacing: 2) {
                                    Button(chip.label) { assistant.hintChip(chip) }
                                        .buttonStyle(.bordered)
                                        .buttonBorderShape(.capsule)
                                        .controlSize(.small)
                                    Button("Dismiss", systemImage: "xmark") { assistant.dismissSkipped(chip) }
                                        .labelStyle(.iconOnly)
                                        .buttonStyle(.borderless)
                                        .controlSize(.small)
                                        .accessibilityLabel("Dismiss \(chip.label)")
                                }
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                }
            }
        }
    }
}

/// "Leave now for X · 8 min walk" (or "You can't make X in time") with its chips.
private struct RunningLateCard: View {
    let late: RunningLate

    @Environment(AppState.self) private var appState

    var body: some View {
        let cantMake = late.state == .cantMakeIt
        VStack(alignment: .leading, spacing: 8) {
            Label(late.text, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(cantMake ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
            if !late.chips.isEmpty {
                ChipRow(chips: late.chips.enumerated().map { ChipItem(id: String($0.offset), label: $0.element.label) }) { item in
                    guard let index = Int(item.id), index < late.chips.count else { return }
                    appState.assistant.hintChip(late.chips[index])
                }
            }
        }
        .blockCardBackground()
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// The thin working line: a spinning ring and the current stage ("Searching…", "Adding Taco Row…").
private struct WorkingLine: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            ThinkingRing()
            // The stage cross-fades when it changes ("Searching…" → "Adding Taco Row…").
            ZStack(alignment: .leading) {
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .id(text)
                    .transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.25), value: text)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// The chat's working indicator (like the web chat's thinking line): a small ring with an angular
/// gradient in the event's tint, turning smoothly about once a second; with Reduce Motion a still
/// ring that gently pulses.
struct ThinkingRing: View {
    var size: CGFloat = 16
    /// For VoiceOver ("Thinking"); nil = decorative (the stage text beside it says it).
    var label: String? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Hitch audit (Nov 22, 2026): a repeating animation the render server runs, instead of a
    /// TimelineView that re-rendered the ring on every frame.
    @State private var spinning = false

    var body: some View {
        // The event's tint, faded around the ring by an angular gradient mask.
        let ring = Circle()
            .fill(.tint)
            .mask {
                Circle().strokeBorder(
                    AngularGradient(colors: [.black.opacity(0.05), .black.opacity(0.55), .black], center: .center),
                    lineWidth: max(2, size / 7)
                )
            }
            .frame(width: size, height: size)
        Group {
            if reduceMotion {
                ring.opacity(spinning ? 0.9 : 0.55)
                    .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: spinning)
            } else {
                ring.rotationEffect(.degrees(spinning ? 360 : 0))
                    .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: spinning)
            }
        }
        .onAppear { spinning = true }
        .accessibilityElement()
        .accessibilityLabel(label ?? "")
        .accessibilityHidden(label == nil)
    }
}

/// A pending plan change as a card in the chat: what it does, its options (each an Apply), Cancel.
private struct ProposalCard: View {
    let proposal: PlanProposal
    let preview: PlanPreview

    @Environment(AppState.self) private var appState

    var body: some View {
        let assistant = appState.assistant
        VStack(alignment: .leading, spacing: 10) {
            Label(preview.pill, systemImage: "list.bullet.clipboard")
                .font(.subheadline.weight(.semibold))
            if !proposal.text.isEmpty, proposal.text != preview.pill {
                Text(proposal.text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(proposal.options.prefix(PlanProposal.maxOptions).enumerated()), id: \.offset) { index, option in
                Button {
                    assistant.applyProposal(index)
                } label: {
                    Label(proposal.options.count == 1 ? "Apply" : option.label, systemImage: "checkmark")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderedProminent)
                .onTintForeground()
            }
            Button("Cancel", systemImage: "xmark", role: .cancel) {
                assistant.clearProposal()
            }
            .buttonStyle(.bordered)
        }
        .blockCardBackground()
        // graph: reads schedule[].name, schedule[].start_time, locations[].name
        .storyElement("assistant.proposal")
    }
}

/// One turn: what was typed (a right bubble), the done line, then the answer's components and, under an
/// answer, "Report this answer" (API-033).
private struct ChatTurnView: View {
    let turn: AssistantController.Turn
    /// The last turn's chips are above the composer instead.
    var hidesChips = false

    @Environment(AppState.self) private var appState
    @State private var reporting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let input = turn.input, !input.isEmpty {
                HStack {
                    Spacer(minLength: 40)
                    Text(input)
                        .font(.body)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Color.accentColor.opacity(0.18), in: .rect(cornerRadius: 18))
                        .storyElement("assistant.question")
                }
            }
            if let status = turn.status, !turn.streaming {
                Label(status, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(turn.blocks.enumerated()), id: \.offset) { index, block in
                if !(hidesChips && block.isChips) {
                    AssistantBlockView(block: block, turn: turn, index: index)
                        // graph: renders ios:screen:AssistantBlockView
                        // graph: reads schedule[].name, schedule[].start_time, locations[].name, plan_suggestions[].text
                        .storyElement("assistant.answer", when: index == 0)
                }
            }
            if !ScreenshotMode.isActive, appState.assistant.reportableText(turn) != nil {
                reportButton
            }
        }
        .sheet(isPresented: $reporting) {
            AnswerReportSheet(turn: turn)
        }
    }

    @ViewBuilder private var reportButton: some View {
        HStack {
            Spacer()
            if appState.assistant.reportedTurns.contains(turn.id) {
                Label("Reported", systemImage: "flag.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    reporting = true
                } label: {
                    Label("Report", systemImage: "flag")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Report this answer")
            }
        }
    }
}

/// API-033: the reasons (one choice, none at first), an optional note, Send; then the thanks, whatever the
/// result (the report goes in the background, `AssistantController.report`).
private struct AnswerReportSheet: View {
    let turn: AssistantController.Turn

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var reason: AnswerReportReason?
    @State private var note = ""
    @State private var sent = false

    var body: some View {
        NavigationStack {
            Group {
                if sent {
                    ContentUnavailableView {
                        Label("Report sent", systemImage: "checkmark.circle")
                    } description: {
                        Text(AnswerReport.thanks)
                    }
                } else {
                    Form {
                        Section {
                            ForEach(AnswerReportReason.allCases) { option in
                                Button {
                                    reason = reason == option ? nil : option
                                } label: {
                                    HStack {
                                        Text(option.title)
                                            .foregroundStyle(.primary)
                                        Spacer()
                                        if reason == option {
                                            Image(systemName: "checkmark")
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .accessibilityAddTraits(reason == option ? .isSelected : [])
                            }
                        } header: {
                            Text("What's wrong with this answer?")
                        } footer: {
                            Text("Answers are written by AI on this phone and can be wrong.")
                        }
                        Section("Note (optional)") {
                            TextField("Tell us more", text: $note, axis: .vertical)
                                .lineLimit(3...6)
                                .onChange(of: note) { _, value in
                                    if value.count > AnswerReport.noteLimit { note = String(value.prefix(AnswerReport.noteLimit)) }
                                }
                        }
                    }
                }
            }
            .navigationTitle("Report this answer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if sent {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Send") {
                            appState.assistant.report(turn, reason: reason, note: note)
                            withAnimation { sent = true }
                        }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Input bar

struct AssistantInputBar: View {
    var focused: FocusState<Bool>.Binding
    let onSend: () -> Void

    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var assistant = appState.assistant
        let busy = assistant.busy
        HStack(spacing: 8) {
            if busy != nil {
                ThinkingRing(size: 14, label: busy == .ask ? "Thinking" : busy == .plan ? "Planning" : "Working")
            }
            TextField("Ask, or change your schedule…", text: $assistant.draft)
                .focused(focused)
                .submitLabel(.send)
                .onSubmit(onSend)
                .onKeyPress(.escape) {
                    if assistant.proposal != nil {
                        assistant.clearProposal()
                    } else {
                        focused.wrappedValue = false
                    }
                    return .handled
                }
                .textInputAutocapitalization(.sentences)
                .frame(minHeight: 36)
            Button(action: onSend) {
                Label("Send", systemImage: "arrow.up.circle.fill")
                    .labelStyle(.iconOnly)
                    .font(.title2)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .disabled(assistant.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy == .ask)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        // The input bar floats over the content: the controls layer, so Liquid Glass.
        .glassEffect(.regular.interactive(), in: .capsule)
        .storyElement("assistant.input")
    }
}

// MARK: - Results pane


// MARK: - Answer card


// MARK: - Pills


/// "Removed Velvet Mesquite. · Undo" for ~8 s after a plan change.
private struct UndoPillView: View {
    let pill: AssistantController.UndoPill

    @Environment(AppState.self) private var appState

    var body: some View {
        HStack(spacing: 8) {
            Text(pill.text)
                .font(.subheadline)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Undo", systemImage: "arrow.uturn.backward") {
                appState.assistant.undoLastChange()
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .glassEffect(.regular.interactive(), in: .capsule)
        .task(id: pill.id) {
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            appState.assistant.expireUndo(pill.id)
        }
    }
}
