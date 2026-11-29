---
kind: reference
summary: How iOS implements the planner: preferences from Foundation Models, plan requests, similarity, scheduling, proposals, shared plan links.
read-when: changing the planner or plan requests
owns:
  - "Attnd/Planner.swift"
  - "Attnd/PlanRequest.swift"
  - "AttndTests/PlannerTests.swift"
  - "AttndTests/PlanRequestTests.swift"
  - "AttndTests/PlannerFixture.swift"
shared:
  - shared/planner.md
  - shared/my-schedule.md
---
# Planner (iOS)

The rules: [`../Attnd-Web/docs/shared/planner.md`](../../../Attnd-Web/docs/shared/planner.md) (preferences, plan requests,
similarity, rules 1–20, reasons, summary) and [`../Attnd-Web/docs/shared/my-schedule.md`](../../../Attnd-Web/docs/shared/my-schedule.md)
(the plan is a proposal of edits to My schedule). This doc says how iOS implements them. The app and the App Clip;
never in screenshot mode; everything on the device.

## Files and types

- `Planner.swift`: `PlanPreferences`, `PlanConstraints` / `MealSlot` / `PlanOrigin` (rules 13–20), `TfIdfSimilarity`,
  `Planner` (the rules as its doc comment; `plan`, `replan`, `summary`, `changed`, `fingerprint`), `PlanCodec` (reads
  an older build's stored plan once). `PlanDate` (a calendar day, like `java.time.LocalDate`) and `PlanClock` (a time
  of day) are read and placed in the event's time zone. Scores are integer milli-points; walk legs use Android's
  `Walking` estimate (whole seconds, then minutes rounded up) and Android's haversine.
- `PlanRequest.swift`: `prompt`, `validate` (the structured reply), `parse` (a JSON reply; kept and tested like
  Android's), `heuristic`, `merge`, `looksLikePlan`, `examples`.
- Text is normalised with `PlanText.words` (Android's `SearchText`: NFD, marks dropped, lower case, letters / digits)
  and `PlanText.stopWords` (Android's), not `EventSearch.words`, which also folds width and ß.
- Tests: `AttndTests/PlannerFixture.swift`, `PlannerTests`, `PlanRequestTests` (the shared fixture and expectations;
  `testWalkMinutesMatchAndroid` pins the walk legs).

## How iOS does it

- **Offered** where the assistant's plan page exists: `AppState.modelReady` (the app or the App Clip, not screenshot
  mode, with the on-device model).
- **Preferences from the model**: Foundation Models reads the request (`EventAssistant.planPreferences`:
  `PlanRequest.prompt`, a `@Generable PlanPreferencesReply`, temperature 0) and `PlanRequest.validate` checks every
  value against the bundle the same way as `parse`. `makePlan` falls back to `PlanRequest.heuristic` alone (with My
  schedule's items) when the model fails for a request.
- **UI**: Ask Attnd (the floating `sparkles` button and its chat; `docs/features/assistant.md`). A plan request typed
  there (`PlanRequest.looksLikePlan` → `plan_make`) is planned in place and shown as a proposal ("Add 6 things to your
  schedule" · Add to My Schedule / Cancel); nothing changes until Apply.
- **Shared plan links** (`pendingSharedPlan`, ContentView) open Ask Attnd with a proposal "Use This Plan" / "Merge with
  Mine" (`SharedPlans`; applied to My schedule with `source: shared`).
- **Not stored**: a plan is only the planner's in-memory result; Apply turns it into My schedule edits. An older
  build's `pref.plan.<event id>` is absorbed once and deleted. The Live Activity link `attnd-live://event/<id>/plan`
  opens Ask Attnd (the Schedule tab without the model).

## Differences from the shared rules

None in behaviour. `Planner.swift`'s doc comment for rule 11 still lists older reason wording ("You liked this", "Because you like
  <tag>"); the code returns the shared wording.
