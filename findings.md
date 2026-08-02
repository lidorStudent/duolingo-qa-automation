# Findings: Duolingo 6.90.3 (2422), Android 14, Pixel 6 emulator (420 dpi)

Six findings from the new-user activation flow. No crashes and no data loss: this is a well polished
app, and the honest report is a set of accessibility, content and robustness issues rather than
anything dramatic. Severities are calibrated to user impact, not to how interesting they were to find.

Environment for all of them, unless stated otherwise:

- Duolingo 6.90.3 (build 2422), installed from a split App Bundle
- Pixel 6 AVD, Android 14 (API 34), `google_apis` system image, 1080x2400 at 420 dpi
- English UI, Spanish course, brand new install (`pm clear` before each run)

---

## WQA-1: Primary call-to-action label fails WCAG AA contrast

**Severity: Medium.** Accessibility, affects every screen in the app.

The white label on the green primary button measures **2.09:1** against its background. WCAG 2.2 SC
1.4.3 (Level AA) requires 4.5:1 for text this size, and 3:1 even if it qualified as large text.

**Measured values** (sampled from a device screenshot, not from design specs):

| | Colour | |
|---|---|---|
| Button fill | `#58CC02` | |
| Label | `#FFFFFD` | |
| Contrast ratio | **2.09:1** | needs 4.5:1 |
| Label size | cap height 31 px at 420 dpi ≈ 16 sp bold | below the 18.66 sp bold "large text" threshold |

**Steps to reproduce**

1. Install fresh and launch the app.
2. On any onboarding screen, look at the green CONTINUE button.
3. Sample the label pixels and the fill pixels, for example at (540, 2226) and (100, 2226) on a
   1080x2400 screen.

**Expected:** the label meets 4.5:1 against the button fill.
**Actual:** 2.09:1.

**Why it matters:** this is the single most-used control in the product. It appears on all 14 onboarding
screens and throughout every lesson. Users with low vision, and anyone in bright sunlight, get the
worst possible version of the most important button. Darkening the green to roughly `#3D8F00` reaches
4.5:1 while staying recognisably Duolingo green; keeping the green and switching the label to a dark
tone would too.

**Reference:** [demo/screenshots/01-first-challenge.png](demo/screenshots/01-first-challenge.png),
committed so the colours can be sampled without running the suite. A full run regenerates this and
the other flows' screenshots into `artifacts/screenshots/`.

---

## WQA-2: Disabled primary button reports itself as clickable to accessibility services

**Severity: Low-Medium.** Accessibility, plus a false-positive trap for any automation.

On the daily-goal screen the primary button is correctly `enabled="false"` until a goal is picked, but
it still reports `clickable="true"` in the accessibility tree.

**Steps to reproduce**

1. Fresh install, run onboarding to "What's your daily learning goal?".
2. Without selecting a goal, dump the hierarchy: `adb shell uiautomator dump`.
3. Inspect the node with `resource-id="com.duolingo:id/primaryButton"`.

**Actual node:**

```xml
<node text="I'M COMMITTED" resource-id="com.duolingo:id/primaryButton"
      class="android.widget.TextView" clickable="true" enabled="false"
      focusable="true" bounds="[42,2158][1038,2295]" />
```

**Expected:** `clickable="false"` when `enabled="false"`, so assistive technology and automation agree
with what the button actually does.

**Why it matters:** Switch Access and TalkBack users can navigate to the control and activate it, and
nothing happens and nothing is announced. There is no hint that a goal must be chosen first, and the
button's disabled styling (label `#AFAFAF` on fill `#E5E5E5`, **1.74:1**) is not something a low-vision
user can rely on to work out why. Adding a state description such as "choose a daily goal to continue"
would fix the whole class of problem.

This also cost me real time in automation: a plain tap on this button "succeeds" while the screen never
changes. The suite now filters on `enabled: true` for exactly this reason.

---

## WQA-3: Onboarding copy promises "9 quick questions" and then asks 6 across 14 screens

**Severity: Low.** Content and expectation setting, measurable drop-off risk.

The second onboarding screen says:

> Just 9 quick questions before we start your first lesson!

**Observed sequence** (one cohort, full run, fresh install):

| # | Screen | Type |
|---|---|---|
| 1 | Hi there! I'm Duo! | informational |
| 2 | Just 9 quick questions before we start your first lesson! | informational |
| 3 | What would you like to learn? | **question 1** |
| 4 | How did you hear about Duolingo? | **question 2** |
| 5 | How much Spanish do you know? | **question 3** |
| 6 | Okay, we'll start fresh! | informational |
| 7 | Why are you learning Spanish? | **question 4** |
| 8 | Let's set up a learning routine! | informational |
| 9 | What's your daily learning goal? | **question 5** |
| 10 | That's 50 words in your first week! | informational |
| n/a | *system: allow notifications?* | OS dialog |
| 11 | And I'll cheer you on from your home screen! | informational |
| n/a | *system: add Duolingo widget to home screen?* | OS dialog |
| 12 | Here's what you can achieve in 3 months! | informational |
| 13 | Now let's find the best place to start! | **question 6** |
| 14 | Okay! Here's your first 2 minute lesson. | informational |

Six questions, fourteen in-app screens, plus two operating system dialogs.

**Expected:** the promised count matches either the number of questions or the number of screens.
**Actual:** it matches neither, and the direction is the unfavourable one. A user who trusts "9 quick
questions" and starts counting taps is at 14 and still going.

**Why it matters:** this is the highest drop-off stretch of the whole product, and the copy is the only
progress commitment the user is given. Low severity because nothing breaks, but it is a cheap fix with
a measurable funnel to prove it on. Either correct the number or replace it with the progress bar's
actual step count.

**Caveat, stated deliberately:** onboarding is A/B tested, so this sequence is one cohort on one run.
The count should be verified against the variant definition before anyone edits the string.

---

## WQA-4: Rapid tapping skips the answer feedback entirely, including the correct answer for a wrong one

**Severity: Medium.** Usability, and it defeats the app's core teaching mechanic.

CHECK and the grading ribbon's CONTINUE button occupy the **same screen rectangle**. Both report
bounds `[42,2158][1038,2295]` on a 1080x2400 screen. Because the ribbon replaces the button in place,
a user tapping quickly submits the answer and then immediately dismisses the feedback with the follow-on
tap, without ever reading it.

**Steps to reproduce**

1. Fresh install, run onboarding to the first lesson.
2. Select any answer.
3. Tap the CHECK button 8 times in quick succession (roughly 60 ms apart).
4. Observe the screen.

**Expected:** the grading feedback stays up until it is deliberately acknowledged, or the CONTINUE
affordance appears somewhere a rapid second tap cannot land on it.
**Actual:** the app grades the answer and advances to the next challenge. The result banner, and on a
wrong answer the "Correct Answer: ..." explanation, are never seen. Verified state after the burst:
a fresh unanswered challenge, `submitButton` back to `enabled="false"`, no ribbon.

**What is NOT wrong, stated explicitly:** the app does not double submit, does not skip multiple
challenges, does not crash, and does not corrupt session state. The eight taps consume exactly one
grading cycle. This is a feedback-visibility problem, not a state-integrity problem, and it is filed
at Medium rather than High for that reason.

**Why it matters:** the corrective feedback *is* the product. A learner who gets an answer wrong and
never sees the correction has done the exercise and learned nothing from it, and the users most likely
to tap impatiently are children and beginners, who are exactly the users who need the correction most.
The usual fix is a short input-blocking window on the ribbon, around 300 to 500 ms, or placing CONTINUE
somewhere other than directly under the finger that just pressed CHECK.

**Found by:** [tests/flows/03_rapid_tapping_does_not_double_submit.yaml](tests/flows/03_rapid_tapping_does_not_double_submit.yaml).
The flow originally asserted that the ribbon would be visible after the burst; it failed, and the
failure was the app telling me something true that I had assumed wrong.

---

## WQA-5: Play Integrity fails to initialise on devices without the Play Store, and logs an error on every launch

**Severity: Low.** No user-visible impact in the tested flow, but worth a decision.

On a `google_apis` (non-Play) system image, every cold start logs:

```
E DuoLog  : [Platform - Security]: Play Integrity initialization error
E DuoLog  : jay: -9: Standard Integrity API error (-9): Binding to the service in the Play Store
            has failed. This can be due to having an old Play Store version installed on the device.
E DuoLog  : Caused by: wi40: Failed to bind to the service.
```

**Steps to reproduce**

1. Boot an emulator using a system image without the Play Store, or any device without Play Services.
2. `adb logcat -c`, launch the app, then `adb logcat -d | grep -i integrity`.

**Expected:** an environment without Play Services is a known, supported case, so this should be a
single info or warning line, and the failure should be handled explicitly.
**Actual:** a full error with stack trace on every launch.

**Why it matters:** low user impact, since nothing in onboarding or the first lesson degraded. But it is
worth an explicit product answer, because the population that hits this is real: Huawei devices,
de-Googled Android, enterprise-managed devices, and every emulator in CI. If integrity checks gate
anything server-side, those users are silently in a degraded bucket. If they gate nothing, the log line
is noise that will hide a real integrity failure one day.

---

## WQA-6: Every test has to walk 14 screens because there is no way to reach a lesson directly

**Severity: Low as a bug, High as a process finding**

Not a defect in the app, but the most expensive thing I found, so it belongs in the report.

There is no deep link, no debug menu, and no way to seed account state from outside, so reaching the
first lesson costs about two minutes of real onboarding, every test and every run. Five flows means ten
minutes of a twelve-minute suite is spent re-walking the same funnel.

**Impact:** a suite that could run on every pull request in two minutes instead runs in twelve, which
is the difference between a test that gates a merge and a test that gets run nightly and ignored. It
also concentrates the flakiness: most of the surface area where a run can fail for a reason unrelated
to what is being tested is in that shared prefix.

**What would fix it:** a debug build exposing deep links to the lesson screen and a way to force a
specific onboarding variant. This is the first thing I would ask for on day one, and I have listed it
in [test-plan.md](test-plan.md) with the rest.

---

## Not found, worth stating

I did not find any crash, ANR, data loss, or incorrect grading across roughly two dozen full runs
through onboarding and the first lesson. The behaviours I specifically probed and found correct:

- **Losing the network mid-lesson** is handled well. The session is prefetched, grading continues
  offline, and the app recovers on reconnect without losing the answer. Covered by flow 02.
- **Rapid tapping** on the submit button produces exactly one graded result and one advance, with no
  crash and no corrupted session state. Covered by flow 03. What it *does* cost the user is the
  feedback itself, which is filed separately as WQA-4.
- **Denying the notification permission** does not block or degrade the activation funnel. Covered by
  flow 04.
- **Backgrounding mid-challenge** preserves the challenge and the selected answer. Covered by flow 05.

These are the four failure modes I most expected to find something in, which is worth saying plainly:
the app is robust where it counts.
