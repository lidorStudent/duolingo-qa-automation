# Risk-based test plan: Duolingo, new-user activation flow

**Flow under test:** first launch on a clean install through to the first graded answer in the first lesson.
Screens: intro → language picker → acquisition survey → proficiency → motivation → daily goal → placement choice → lesson loads → answer → grade → next challenge.

**Why this flow:** it is the only path every single new user takes, it is the flow the company's growth depends on, and everything downstream (retention, streaks, purchases) is unreachable if it breaks. It is also the flow most exposed to A/B experiments, so it changes constantly.

**Scoring:** Risk = Likelihood × Impact. Impact is measured in users lost at activation, not in engineering effort.

| # | What could go wrong | Why it's likely | How bad | Risk |
|---|---|---|---|---|
| 1 | Course content fails to download after the language pick, leaving a spinner or an empty lesson | Onboarding depends on several network calls on a first-run device with a cold cache; mobile networks are unreliable | Total activation loss, user uninstalls | **Critical** |
| 2 | Answer submission is never graded (CHECK does nothing, or the grading ribbon never appears) | Grading couples local state with a server round trip; a slow or failed call can leave the session with no exit | User is stuck in a dead-end lesson, cannot progress | **Critical** |
| 3 | An A/B onboarding variant ships a screen whose primary CTA never becomes enabled | The CTA is gated on selection state that varies per variant; variants are shipped continuously and often server-driven | Hard funnel block for a whole cohort, invisible until metrics drop | **Critical** |
| 4 | Progress is lost when the app is backgrounded and the process is killed | Android reclaims memory aggressively on low-end devices; onboarding state is long-lived and mostly in memory | User restarts onboarding from zero, most abandon | **High** |
| 5 | Losing connectivity mid-lesson breaks the session or silently discards answers | Commuting users lose signal constantly; the lesson is prefetched but grading and XP sync are not | Lost work, lost trust, support tickets | **High** |
| 6 | Denying the notification permission blocks or crashes the funnel | The runtime dialog interrupts onboarding on Android 13+; the deny branch is exercised far less than the allow branch | Funnel block for a large, growing share of users | **High** |
| 7 | Rapid tapping on CHECK double-submits, skips a challenge, or double-counts XP | The button stays hittable during the grade animation; impatient and young users tap repeatedly | Corrupted lesson state, wrong XP, possible crash | **Medium-High** |
| 8 | Selection state and CTA state disagree (CHECK enabled with nothing selected, or a selection that is not visibly reflected) | Selection is tracked separately from the button's enabled state across several screen types | Wrong answers graded, user confusion, false bug reports | **Medium** |
| 9 | Answer options or CTA break at large system font sizes and on small screens | The layouts are dense, fixed-height cards with long localised strings | Options unreadable or CTA pushed off screen; blocks users who need large text | **Medium** |
| 10 | Onboarding copy promises something the flow does not deliver (for example a stated number of questions) | Copy is written once and the flow is re-sequenced by experiments | Expectation mismatch, measurable drop-off mid-survey | **Low-Medium** |

## 1. What I deliberately decided not to test, and why

- **Answer correctness and course content.** Whether `té` really means `tea` is Duolingo's content pipeline, not a mobile regression risk. I test that the lesson **grades and advances deterministically**, which is what actually breaks in a release.
- **Account creation, login, social auth, and purchases.** They need real credentials, real payment instruments, and third-party services I cannot control from the outside. Automating them against production would create junk accounts and flaky third-party dependencies for near-zero signal.
- **Deep visual regression (pixel diffing).** The app is heavily animated and experiment-driven, so screenshot diffs would fail constantly for reasons no one would act on. Wrong tool, wrong week.
- **Full lesson completion (all ~15 challenges).** Each extra challenge type (listening, speaking, matching) adds a new failure mode and several minutes of runtime for diminishing signal. The first graded answer proves the lesson loop works; the rest is content variety.
- **Performance benchmarking beyond a smoke check.** An emulator on a laptop is not a device lab; publishing numbers from it would be misleading.
- **iOS.** Same flow, but with one machine and limited time, one platform tested well beats two tested badly.

## 2. What I would ask for on my first day at Wild

| Access | What it lets me catch that I cannot catch now |
|---|---|
| **Debug/staging builds with a QA menu** | Skip onboarding, force a specific experiment variant, and seed account state. Right now every test pays a two-minute onboarding tax and I can only ever test whichever variant the server hands me, so an entire broken cohort is invisible to me. |
| **Deep links / test hooks into any screen** | Test a screen in isolation instead of walking to it. Cuts suite runtime by an order of magnitude and removes the biggest single source of flakiness. |
| **Accessibility identifiers on interactive elements** | Stop matching on user-visible English text. Text selectors break on every copy tweak and on every non-English locale; stable IDs make the suite survive both. |
| **Crash reporting and structured logs (Crashlytics, Sentry, backend traces)** | Distinguish "the app is slow" from "the API returned 500". Today a stuck spinner is one indistinguishable symptom with three possible causes, and I cannot tell you which one to fix. |
| **Feature flag and experiment dashboard** | Pin variants for tests and reproduce cohort-specific bugs. Without it, a failure I see once may be unreproducible because the assignment changed under me. |
| **A device farm or a handful of real low-end Androids** | Catch memory-pressure process death, real network transitions, GPU-specific rendering, and OEM permission dialogs. The emulator has generous memory and never behaves like a three-year-old budget phone. |
| **Test accounts and a way to reset them** | Cover login, purchase, and streak logic without polluting production or waiting a real calendar day for a streak to roll over. |
| **The release calendar and the analytics funnel** | Aim the limited testing time at what shipped this week and at the steps where users actually drop off, instead of spreading it evenly and thinly. |
