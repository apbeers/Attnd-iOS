---
kind: reference
summary: The planner port: preferences, similarity, scheduling, proposals, shared plan links.
read-when: changing the planner or plan requests
owns:
  - "Attnd/Planner.swift"
  - "Attnd/PlanRequest.swift"
  - "AttndTests/PlannerTests.swift"
  - "AttndTests/PlanRequestTests.swift"
  - "AttndTests/PlannerFixture.swift"
shared:
  - shared/glance.md
  - shared/my-schedule.md
---
# Planner (iOS)

## Planner (shared spec §6; proposes edits to My schedule)

A port of Android's planner rule for rule (`Planner.swift`, `PlanRequest.swift`; Android's `domain/Planner.kt` KDoc rules 1–12 are the source of truth) with the same fixture and expected numbers and plans (`AttndTests/PlannerFixture.swift`, `PlannerTests`, `PlanRequestTests`: DEMO-like festival, America/Chicago, Sat Nov 14 – Sun, now Sat 10:00 AM, hearted 101 + 114). The app and the App Clip; never in screenshot mode. Everything on the device.

- **Offered** only where the plan page exists (`AppState.modelReady`: the app or the App Clip, not screenshot mode, **with the on-device model**; planner_view_spec §1). `makePlan` falls back to `PlanRequest.heuristic` alone and the likes only when the model fails for a request.
- **Preferences** (`PlanPreferences`): liked/disliked tags and categories, `similarTo` ids, days, earliest/latest, duration, pace relaxed/balanced/packed, meals, kid-friendly. Foundation Models reads the request (`EventAssistant.planPreferences`: `PlanRequest.prompt` with NOW, DAYS, TAGS ≤ 40 by use, CATEGORIES, HEARTED, ITEMS ≤ 60 upcoming; `@Generable PlanPreferencesReply`, temperature 0) and `PlanRequest.validate` checks every value against the bundle exactly like Android's JSON `parse` (also kept, tested). `PlanRequest.heuristic` reads the request with plain rules; `merge(model, rules)` unions the sets (disliked wins), takes days/times/duration from the model when given, the model's pace unless balanced, ORs the booleans; the rules alone when the model fails.
- **Similarity**: TF-IDF cosine like Android (not NLEmbedding, so both platforms make the same plan): document = name + tags + location category + description + location name; terms = `PlanText.words` (Android's `SearchText`: NFD, marks dropped, lower case, letters/digits; not `EventSearch.words`, which also folds width and ß), ≥ 2 chars, Android's stop words; idf = ln((1+N)/(1+df)) + 1.
- **Scheduling** (`Planner`): score in integer milli-points, hearted must-includes with "or instead", gap = walk (Android's `Walking` estimate: whole seconds, then minutes rounded up; Android's haversine) + 5 min, pace cap 50/70/90 %, DP choice with Android's tie-breaks, lunch/dinner breaks with the nearest food location, reasons, ≤ 3 swap alternatives, `changed` via fingerprints, `summary` ("8 items, 10:00 AM – 11:00 PM, with a lunch break").
- **UI**: Ask Attnd (the floating `sparkles` button and its chat; see Assistant architecture). A plan request ("Plan my Saturday" still works) is planned in place and shown as a proposal ("Add 6 things to your schedule" · Add to My Schedule / Cancel); nothing changes until Apply.
- **Shared plan links** (`pendingSharedPlan`, ContentView) open Ask Attnd with a proposal "Use This Plan" / "Merge with Mine" (`SharedPlans`; applied to My schedule with `source: shared`).
- **Plan requests** are typed into the plan page's text box (`PlanRequest.looksLikePlan`: plan/itinerary/highlights/"my Saturday"/"3 hours"/"kid friendly afternoon" → `plan_make`, built in place); the search sheet never plans.
- **Not stored** (one list): a plan is only the planner's in-memory result; Apply turns it into My schedule edits (see My schedule → One list). Older builds' `pref.plan.<event id>` is absorbed once and deleted. Live Activity link `attnd-live://event/<id>/plan` opens Ask Attnd (the Schedule tab without the model). No new usage metrics.
