---
kind: reference
summary: Store text, the App Clip card, screenshots and the workflows that upload them.
read-when: updating the store listing or screenshots
owns:
  - "store/**"
  - "scripts/ci/asc.py"
  - "scripts/ci/screenshots.sh"
  - "scripts/ci/compose_screenshots.py"
---
# App Store listing

## Store listing (`store-text.yml`, `store-screenshots.yml`)

App Store text and screenshots are generated and set on the **editable** App Store version (e.g. "1.1 Prepare for Submission"); nothing goes live until that version is submitted (`ios.yml` on `main` prepares it; `app-review.yml`, the release run's `submit_for_review` input or the owner in App Store Connect submits it).

Two **manual-only** workflows (they never run with normal builds), plus the release:

| Workflow | What it does | Time |
|----------|--------------|------|
| `store-text.yml` ("Store listing text") | Validates `store/en-US` and (input **upload**, default on) runs `asc.py metadata` | ~1 min, Linux |
| `store-screenshots.yml` ("Store screenshots") | Mac: capture + compose → `store-screenshots` artifact; Linux: (input **upload**, default on) `asc.py screenshots` | ~20–30 min |
| `ios.yml` on `main` | Sets the listing text on the version (`asc.py metadata`) and attaches the build (not submitted, see CI/CD); screenshots stay as last uploaded | — |

- **When the user asks Claude to "update the store listing / screenshots"**: dispatch the workflow(s) on ref `main` (or `develop`) with the GitHub MCP `actions_run_trigger` (`run_workflow`, `workflow_id` `store-text.yml` / `store-screenshots.yml`, inputs `upload: true`), follow the run, download the `store-screenshots` artifact and show the user the images. Uploads only change the editable version (live after the next release). Manual runs need the workflow file on the default branch (`main`).
- **App Clip card** (default App Clip experience; Apple refuses to review a version that ships the clip without one): `asc.py` sets it up before every submission (`ensure_clip_card`): copies the newest earlier card onto the version, else creates one (action Open), subtitle `store/en-US/app_clip_subtitle.txt` (≤ 56), header image `store/en-US/app_clip_header.png` (1800 × 1200 PNG, no text, no transparency; a map with a walking route in the brand purple). The card's title is the clip's display name.
- **Text**: `store/en-US/*.txt` — `name`, `subtitle` (≤30), `promotional_text` (≤170), `description` (≤4000), `keywords` (≤100, comma-separated, no spaces after commas, not the app name), `release_notes` (sent as What's New, skipped for an app's first version), `support_url`, `marketing_url`, `privacy_url`, `review_notes` (App Review notes; no demo account), `captions.txt` (`<screen>=<caption>`, ≤2 lines, `|` forces the break). `python3 scripts/ci/asc.py metadata --dry-run` validates locally. Keep claims accurate to what the app does.
- **Screenshot mode** (`ScreenshotMode` in `Helpers.swift`; launch arguments only, never persisted): `-AttndScreenshotMode YES -AttndScreen <map|map-pane|locations|location|schedule|updates|orientation-probe>` joins event `DEMO` through the normal lookup/join path, skips the launch screen, update check, device registration, usage counts, demo badge, blue dot and push, forces fit-all/no clustering/now-next, opens the screen (`location` = "Main Stage" detail; `map-pane` = map + side pane) and writes `Documents/attnd-screenshot-ready` (`ready <screen> <W>x<H>` window points, or `failed <reason>`). Needs a simulator Debug build with `ATTND_API_KEY` + `ATTND_SERVER` = the dev server (the static key only works there).
- **`scripts/ci/screenshots.sh`** (macOS): builds once; picks the newest `iPhone NN Pro Max` (6.9", 1320×2868), `iPhone NN Pro` (6.3", 1206×2622) and `iPhone Duo` from `simctl list … -j`, creates/boots them, light mode, 9:41 status bar, captures each screen into `build/screenshots/raw/<device>/<n>-<screen>.png`. The iPhone Duo is captured **folded** (cover display → `raw/iphone-duo-cover/`: map, schedule, location, updates; window < 600 pt wide) and **unfolded** (inner display → `raw/iphone-duo/` in portrait, or `raw/iphone-duo-wide/` 2853×2007 when the simulator keeps the inner display in landscape, which it did on Xcode 27.2 in Nov 2026: map-pane, location, schedule, updates). It boots folded and Xcode has no public hinge control: `scripts/ci/duo_hinge.m` (private SPI, run inside the simulator with `simctl spawn`) unfolds it; the app's reported window size confirms the inner display (≥600 pt wide, portrait), captures use `--display=<active display>` (devicectl), and an orientation probe lets the composer rotate sideways captures. If folding or unfolding fails, that Duo set is skipped with a warning (repo variable `DUO_SCREENSHOTS_REQUIRED=true` makes it fatal).
- **`scripts/ci/compose_screenshots.py`** (Pillow): purple gradient `#431F86 → #7B4FD6`, bold white caption (SF from the macOS runner, fallbacks), rounded/shadowed capture; outputs exactly 1320×2868, 1206×2622, 2007×2853 (Duo unfolded) and 1398×2034 (Duo folded) RGB PNG in `build/screenshots/composed/`.
- **`asc.py metadata`** / **`asc.py screenshots`**: version localization, app info localization (name, subtitle, privacy URL), App Review details; screenshot sets `APP_IPHONE_67` (6.9"), `APP_IPHONE_61` (Dynamic Island medium display, 1206×2622) and `APP_IPHONE_DUO` (unfolded screenshots first, then folded, ≤10 in total; accepted by the live API, not yet in Apple's reference; if it is ever rejected, the accepted values are printed and the run continues). Existing screenshots in those sets are replaced.
- **Repo variables** (optional): `REVIEW_CONTACT_FIRST_NAME`, `REVIEW_CONTACT_LAST_NAME`, `REVIEW_CONTACT_PHONE`, `REVIEW_CONTACT_EMAIL` (App Review contact; left unchanged when unset), `SCREENSHOT_SERVER` (default the dev server), `DUO_SCREENSHOTS_REQUIRED`. Secrets: `ATTND_API_KEY` (repo) and the environments' `ASC_*`.
