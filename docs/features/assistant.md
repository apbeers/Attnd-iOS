---
kind: reference
summary: How iOS implements Ask Attnd: the types and files, the Foundation Models session and tools, the chat view, storage keys, components, tests, and where iOS differs.
read-when: changing the assistant, the chat, its tools or components
owns:
  - "Attnd/Assistant*.swift"
  - "Attnd/EventAssistant.swift"
  - "Attnd/ConversationContext.swift"
  - "Attnd/Component.swift"
  - "Attnd/Components/**"
  - "Attnd/PlanProposal.swift"
  - "Attnd/PlanEditing.swift"
  - "Attnd/PlanDock.swift"
  - "Attnd/PlanShare.swift"
  - "Attnd/WhyNot.swift"
  - "Attnd/LiveAssist.swift"
  - "Attnd/AnswerReport.swift"
  - "Attnd/DayRoute*.swift"
  - "AttndTests/Assistant*.swift"
  - "AttndTests/ConversationContextTests.swift"
  - "AttndTests/AnswerReportTests.swift"
  - "AttndTests/ComponentTests.swift"
  - "AttndTests/Plan*Tests.swift"
  - "scripts/assistant_eval/**"
shared:
  - shared/assistant.md
  - shared/my-schedule.md
  - shared/planner.md
---
# Ask Attnd (iOS)

The rules (actions, blocks, the catalogue, the router, memory, the model's tools and budget, proposals, plan edits, live
help, why-not, sharing, the chat, logging, the shared tests):
[`../Attnd-Web/docs/shared/assistant.md`](../../../Attnd-Web/docs/shared/assistant.md). The one list and the Undo
history: [`../Attnd-Web/docs/shared/my-schedule.md`](../../../Attnd-Web/docs/shared/my-schedule.md); planner rules:
[`../Attnd-Web/docs/shared/planner.md`](../../../Attnd-Web/docs/shared/planner.md). This doc is how iOS does it.

## Where it lives

| Rule | Type / file |
|---|---|
| Registry, check, dispatcher | `ActionName`, `ActionRegistry`, `ActionDispatcher`, `ActionExecutor` (`AssistantActions.swift`; the executor is `AssistantController`) |
| Blocks, block JSON, validator | `AssistantBlock`, `BlockJSON`, `BlockValidator` (`AssistantBlockModel.swift`, `AssistantJSON.swift`) |
| Component catalogue | `ComponentCatalogue` (`Component.swift`); renderer `ComponentView` (`AssistantBlockView.swift`), screen components through `ScreenComponentView` (`ScreenLayoutViews.swift`); cards and blocks in `Components/AssistantCards.swift`, `Components/AssistantBlocks.swift` |
| Router | `AssistantRouter.route`, `scheduleCommand`, `resolve`, `searchBlocks` (`AssistantRouter.swift`); search helpers `AssistantSearch.swift` (the shared search rules as `EventSearch` reads them: time words, event days `searchDays`, weights, tie-breaks; cases in `AssistantSearchSharedTests`) |
| Paths, done lines, transcript | `AssistantFlow` (`path`, `looksForeign`, `doneLine`), `ChatTranscript`, `SharedPlans`, `LiveHintRules` (`AssistantFlow.swift`) |
| Memory | `ConversationContext` (`ConversationContext.swift`), stored in `AssistantConversation` (`AssistantModel.swift`) |
| Model prompt, budget, assembly | `AssistantModel.toolPrompt` / `budget` / `assemble` / `answerText` / `namedEntities` / `showBlock` / `toolAction`, `TokenBudget` (`AssistantModel.swift`) |
| Model session and tools | `EventAssistant.assistantTurn`, `AssistantSessionStore` (`EventAssistant.swift`) |
| Proposals, replies, swap, sequence | `PlanProposal`, `PlanPreview`, `ProposalReply`, `PlanProposals` (`PlanProposal.swift`); inline "Add to plan" / "Plan around this" and the button's peek: `PlanDock` (`PlanDock.swift`) |
| Plan ops, diff, versions | `PlanOp`, `PlanDiff`, `PlanVersionKind`, `PlanOpJSON` (`PlanEditing.swift`) |
| Day routes | `DayRoutes`, `LegRoute` (`DayRoute.swift`; a service leg counts only with a time, ≥ 2 points and `WalkTime.acceptsRoute`: `DayRoutes.accepts`); `DayRouteProvider` (`DayRouteProvider.swift`) |
| Live help | `LiveAssist` (`LiveAssist.swift`) |
| Why not | `WhyNot` (`WhyNot.swift`) |
| Share codec, group plans | `PlanShare`, `GroupPlan` (`PlanShare.swift`); links, QR and the share card: `SharedPlanLink`, `PendingSharedPlan`, `ShareCard` (`Components/ShareCard.swift`) |
| Controller | `AssistantController` (`AssistantController.swift`), owned by `AppState` (`appState.assistant`) |
| Chat UI | `PlanPageHost`, `PlanChatView`, `LiveHintsView`, `FloatingPlanButton` (`AssistantView.swift`) |

## Who gets it

`AppState.hasAssistant`: only with Apple Intelligence's on-device model. Without it (and in screenshot mode) the
floating search button and search sheet. The App Clip is the same app and gets the same assistant. The one exception is
the `assistant` App Store screenshot ([`docs/store.md`](../store.md)): screenshot mode opens the chat itself and sends
`ScreenshotMode.assistantTurns`, which the router answers (the model is never ready in screenshot mode); no keyboard
(`focusInput` does nothing there) and nothing is stored.

## The model path: Foundation Models with native tool calling

- `EventAssistant.assistantTurn` runs one turn on the conversation's `LanguageModelSession`, kept across turns by
  `AssistantSessionStore` (one session at a time). A new session starts for another event, when the next prompt wouldn't
  fit (`TokenBudget.fits(used:prompt:)` with the session's estimated `used` tokens), when a kept session's prompt had to
  be trimmed, after a failed or cancelled turn, and after `exceededContextWindowSize` (logged as `assistant.error`
  `kind: context_window`; the turn is retried once in a new session at half the fresh budget).
- A fresh session's prompt gets `TokenBudget.freshPrompt` (window − fixed − reply) with EVENT INFO and CONVERSATION; a
  kept session's prompt has neither (its transcript holds the turns) and gets what is left of the window.
- The ten tools are Foundation Models `Tool`s with `@Generable` arguments; the tool hub records calls, writes, shown
  components and errors per tool (`AssistantModel.maxToolErrors` = 2 stop that tool). At most
  `AssistantModel.maxToolCalls` = 4 calls a turn (the shared cap, also in the instructions): later calls answer
  `noMoreToolCalls` ("Error: no more tool calls for this request; answer in words now."). `GenerationOptions.temperature` 0.2.
- The response streams (`stream`) only so the working line can follow the tool calls; the text and components appear
  together when the turn is done (`ThinkingRing`: a small angular-gradient ring in the event tint, about 1 s a turn;
  Reduce Motion: still, gently pulsing; the stage text cross-fades).
- An empty or failed turn → `AssistantRouter.route` answers (`assistant.error` `kind: turn`, `assistant.turn`
  `fallback: true`). The model's first plan write becomes a proposal (`PlanProposals.from(actions:)`).
- Plan preferences for `plan_day` / `plan_make` are a separate structured-output call (`PlanPreferencesReply`,
  temperature 0, validated by `PlanRequest.validate`).

## The chat

- **Button**: the floating Liquid Glass **Ask Attnd** capsule (`FloatingPlanButton`, `sparkles`, bottom-trailing on
  every tab) with a peek of what is next ("Next: Juniper Lane · 11:00 AM · Main Stage", `PlanDock.summaryLine`; none
  without a plan). It opens a full-screen cover with its own navigation stack (`AssistantController.pagePath`: cards
  push the item's normal detail; Back returns) and Close.
- **`PlanChatView`**: Your Day (`ComponentView(component: Component(type: "my_day"))`) until the first turn; turns slide
  in (Reduce Motion: fade); the working line (`AssistantController.stage`, "Thinking…" then the router's or tools'
  stage) and done line (`Turn.status`, shown as "✓ Added Taco Row"); no follow-up chips before the first turn.
- **Proposals**: a typed reply goes through `ProposalReply` (the shared word lists); an option that isn't there
  ("option 5" of 3) adds "There are only 3 options." to the chat and keeps the proposal.
- **Live hints** at the top of the chat (`LiveHintsView`, from `AssistantController.live`, refreshed once a minute while
  the cover is shown): the running-late card (`RunningLateCard`: the text, red when you can't make it, and its chips), the
  day's recap (the `summary` `recap` component) once today's plan has ended, then the gap fillers' lines with their chips
  and the skipped items' chips, each with a dismiss button (`dismissSkipped`). Chips go through `hintChip` (applied at
  once with Undo). Nothing is shown when there is none.
- **Scrolling**: the composer and chips are the scroll view's bottom `safeAreaInset`; `defaultScrollAnchor(.bottom)`
  for the initial offset and size changes; no wrapper around the chat (a `ReservedRegionAvoiding` / GeometryReader
  wrapper put the composer under the keyboard), so the system keeps the inset above the keyboard and the home
  indicator. `followsBottom` (from `onScrollGeometryChange` / `onScrollPhaseChange`) decides whether answers and
  keyboard / chips height changes re-anchor to the bottom; sending always scrolls (animated).
- **Wide windows** (`PlanPageHost`: `PanePair(showsSecondary: horizontalSizeClass == .regular, axes: .horizontal,
  primaryRatio: 0.4)`, split on the fold, at the top of the cover only): the chat (`PlanChatStack`) and the last shown
  component large beside it (`LastComponentPane`, titled "My Schedule"); a tall inner display shows the chat alone.
  All state is the controller's, so folding mid-conversation keeps it.
- **Report this answer** (API-033, shared spec §14a): under every answer turn with visible text (model and router
  alike; not while it streams, not on the person's message or Your Day, never in screenshot mode) a small
  **Report** flag button (`ChatTurnView.reportButton`, VoiceOver "Report this answer"; a button rather than a long
  press, which the cards inside the answer use). It opens `AnswerReportSheet`: the four reasons as one optional
  choice (`AnswerReportReason`), a note (≤ 1,000 characters), Cancel / **Send**; Send shows "Thanks, the Attnd team
  will look at it." at once, whatever the result. `AssistantController.report` posts `events/<id>/assistant/reports/`
  in the background (`answer` = `AnswerReport.answerText`: the text without `**`, each card / list / map / component
  as its title and the names it shows; `question` = the turn's input; one retry on a network error, nothing kept
  across launches), marks the turn **Reported** for this chat (`reportedTurns`) and logs `assistant.report`
  (`result` sent / failed / refused, `reason`, `answer_len`; never the text).
- **Share my schedule**: the My Schedule section's **Share** (QR) button and "share my schedule" →
  `ShareCard` with `AssistantController.shareLink("schedule")`.

## Storage

- Chat: `ChatTranscript` in `pref.assistantTranscript.<id>` (≤ 40 turns, block JSON).
- Model conversation: `AssistantConversation` (with `ConversationContext`) in `pref.assistantConversation.<id>`
  (`PlanStore.swift`).
- Shared plans received (≤ 10, `SharedPlans.encode`: one line of comma-separated ids each) and My schedule's Undo history
  (`ScheduleHistory`, ≤ 20) with the personal state; see [`docs/storage.md`](../storage.md).

## Home bits that ship with the chat

No navigation bar on Home's root (`.toolbar(.hidden, for: .navigationBar)`; pushed details keep theirs with Back); when
Home is the Options tab, Options is a gear on the header row. Carousels (`CardCarousel`, Home's Up Next) use a plain
`HStack` sized to the tallest card (a `LazyHStack` let a taller card overflow onto the next section). About sections show
the description and `context.about` once (`AboutText.merged`). Options → About & Support: Copy Support Info always
visible, the details in a collapsed disclosure.

## Tests

`AssistantRouterTests`, `AssistantBlocksTests`, `AssistantExtrasTests`, `AssistantFlowTests`,
`ConversationContextTests`, `ComponentTests`, `PlanEditingTests`, `PlanProposalTests`, `PlanDockTests` (inline actions,
the peek), all on `AssistantFixture` (`AssistantFixture.swift`, over `PlannerFixture.swift`). The eval:
`AssistantEval.swift` (runner, grader), `AssistantEvalData.swift`, `AssistantEvalTests` (catalogue check and the
critical questions in every run; the full router run with `ATTND_ASSISTANT_EVAL=router`, also in
`scripts/linux_harness.sh`) and `AssistantEvalModelTests` (on a device with Apple Intelligence);
`scripts/assistant_eval/` copies the shared catalogue and bundle. `AnswerReportTests` (no fixture): the reported
text and request (API-033). See [`docs/testing.md`](../testing.md).

**What's open** (API-037, attnd-web `docs/shared/assistant-open.md`; `AssistantOpenTests`): the floating button
(`openPlanPage(fromButton: true)`) records `AppState.assistantOpenContext`: the newest item / place / update detail on
screen (`tracksOpenDetail` on `ScheduleItemDetailView` and `LocationDetailView`, so the detail beside the list on a wide
window counts; an update jumped to on the Updates tab), else the Map tab's open pin card (`mapPinCard`), else the tab
(Options while its sheet shows). The item / place / update becomes `ConversationContext.opened` (the focus and first in
`shown`; kept by the controller as `openFocus`, not stored); the router answers "when does it start" / "what time" and
"where is it" about it first (`AssistantRouter.openTurn`: "Juniper Lane starts at 7:00 PM on Saturday at Panther Island
Pavilion." with the item card, "started" once it began, not "what time is it"; "Juniper Lane is at Panther Island
Pavilion." with the place card; the same forms as Android, see the shared Router details); everything else resolves
"it" / "this" / "they" to it ("add this"). The chip **Asking about <name>** with its close button ("Stop asking about
<name>") shows above the composer while it is the subject; an answer that shows another entity or the close button
ends it. The model prompt gets the `OPEN:` line
after NOW (≤ 160, kept when trimming) and the open item leads ITEMS. Reports send `context`; `assistant.turn` logs
`opened`. The eval's `open.*` questions run with `opened_from`.

**Schedule-only events** (API-034, the same rules and words as Android's; `AssistantRouterTests.testScheduleOnlyEvent`):
"what's on" adds "Show the map" only when the Map tab is shown (`EventBundle.showsMapTab`); "how far is X" for a place
without a coordinate says "X has no map location." (not "Turn on location…"); "show X on the map" needs a coordinate
("X has no place on the map."); "near me" with no place on the map says "This event has no map." (with the matching
places, unsorted, when the words name some); "show the map" without a Map tab says "This event has no map.".

## Differences from the shared rules

- **Session and native tools** instead of Android's JSON protocol: the model keeps its own transcript, so kept-session
  prompts carry no CONVERSATION or EVENT INFO, and a context overflow retries in a new session (Android restarts the
  turn with a shorter prompt). Why: Foundation Models has sessions and tool calling; ML Kit doesn't.
- **The QR code** is Core Image (`CIFilter.qrCodeGenerator`).
