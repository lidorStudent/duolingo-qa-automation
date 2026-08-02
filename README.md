# Wild QA home assignment: Duolingo (Android)

Automated coverage of Duolingo's new-user activation flow, driven by Maestro against a provisioned
Android emulator. Everything runs from one command on a machine with nothing installed but Java.

```bash
./run.sh
```

- **Part 1, risk-based test plan:** [test-plan.md](test-plan.md)
- **Part 2, automation:** [tests/](tests/), five flows plus [tests/OBSTACLES.md](tests/OBSTACLES.md)
- **Part 3, findings:** [findings.md](findings.md)
- **Video:** [demo/first-lesson-happy-path.mp4](demo/first-lesson-happy-path.mp4), an unedited 4 minute
  capture of the happy path flow running against the emulator, plus two of its screenshots in
  [demo/screenshots/](demo/screenshots/) so the findings can be checked without running anything

---

## Part 0: the app, and why

**[Duolingo](https://play.google.com/store/apps/details?id=com.duolingo)** is free, and a permanent
fixture of the top of the Education charts on both stores.

I picked it because it is a genuinely hard target that fails in the ways real apps fail, rather than an
easy one that would have made the automation look better than it is:

- **The flow that matters is a funnel, not a screen.** Fourteen screens between first launch and the
  first graded answer. That is exactly the shape of the flows that decide whether a consumer app
  succeeds, and exactly where automation earns its keep.
- **It is aggressively A/B tested.** The onboarding sequence changes between cohorts and releases. Any
  test suite that survives here has to be written against the *contract* of a flow rather than against a
  recording of it, which is the single most transferable lesson in this submission.
- **It has real state.** A lesson session holds progress in memory, syncs to a backend, and has to
  survive backgrounding, process death, and losing the network mid-answer.
- **It exercises the whole platform surface.** Runtime permission dialogs, a launcher widget prompt,
  heavy animation, and a UI that is part Android Views and part Compose, which turns out to matter a lot
  for element selection.
- **It has no test hooks I can use.** No debug menu, no deep links, no ability to seed state. That is the
  honest version of "automating an app you don't control", and it is what the obstacles notes are about.

As a proxy for testing a product like Wild's, it covers the same ground: onboarding funnel, session
state, network dependence, and permissions, on a codebase I have zero visibility into.

**Version under test:** Duolingo 6.90.3 (build 2422), Android 14 (API 34), Pixel 6 emulator.

---

## How to run it

**Requirements:** macOS, and Java 11 or newer (`brew install --cask temurin`). That is all. Everything
else is installed by the script if it is missing.

```bash
./run.sh                          # provision, boot, install, run all five flows
./run.sh --flow 02                # run one flow by filename fragment
./run.sh --headless               # no emulator window (CI)
./run.sh --record                 # capture video into artifacts/video
./run.sh --shutdown               # stop the emulator when the run finishes
```

`run.sh` is idempotent and will, in order:

1. install the Android command line tools, platform tools, emulator and system image if absent, and
   install Maestro if absent;
2. create the `wild_qa_pixel6_api34` AVD if it does not exist, and boot it;
3. disable window, transition and animator animations, and keep the screen awake;
4. download Duolingo and install the correct splits for the device's ABI and screen density;
5. run the flows and write a JUnit report.

The app download comes from a public APK mirror because Play does not serve a universal APK. If that
mirror is unreachable, drop any `.apk`, `.apks` or `.xapk` of Duolingo into `apps/` and re-run; the
script prefers a local file over downloading.

**Measured runtime** for all five flows on an M-series MacBook, taken from two consecutive clean runs:
**19m 4s** and **19m 7s**, so about 3m 45s per flow. Almost all of that is the two-minute onboarding
funnel each flow walks through before it can assert anything, which is why a debug build with deep
links is the first thing listed in [test-plan.md](test-plan.md).

**First run on a machine that has never had the Android SDK** additionally downloads the command line
tools (~150 MB), the system image (~1.5 GB) and the app bundle (~235 MB), so budget another 10 minutes
or so depending on the connection. I verified the tooling, AVD creation and app install paths
individually, but I did not wipe a Mac to time the whole cold path end to end, so treat that number as
an estimate rather than a measurement.

---

## What it covers

| Flow | Type | What it proves |
|---|---|---|
| [01 first lesson happy path](tests/flows/01_first_lesson_happy_path.yaml) | happy path | A clean install reaches the first lesson and the lesson loop works: CHECK is disabled until an answer is selected, enabled once it is, submitting produces exactly one graded result, and acknowledging it lands on the next answerable challenge. |
| [02 lesson survives network loss](tests/flows/02_lesson_survives_network_loss.yaml) | negative | Dropping to airplane mode mid-lesson does not break the session. The prefetched lesson still grades and advances offline, and the app recovers when connectivity returns. |
| [03 rapid tapping does not double submit](tests/flows/03_rapid_tapping_does_not_double_submit.yaml) | edge | Eight taps on CHECK in half a second consume exactly one grading cycle. No ribbon is left stacked, the app lands on one clean answerable challenge, and a normal answer-grade-advance cycle still completes afterwards. This flow is what surfaced [WQA-4](findings.md). |
| [04 onboarding survives denied notifications](tests/flows/04_onboarding_survives_denied_notifications.yaml) | edge | Denying the `POST_NOTIFICATIONS` permission does not block or crash the activation funnel. |
| [05 lesson state survives backgrounding](tests/flows/05_lesson_state_survives_backgrounding.yaml) | edge | Backgrounding the app with an answer selected and returning to it preserves the challenge and the selection, and the answer can still be submitted. |

Flows 01 and 02 are the two required by the assignment. 03, 04 and 05 are the bonus.

Every flow starts from `clearState`, so they are independent and can run in any order or on their own.

### How the flows are put together

```
tests/
├── config.yaml                              Maestro workspace: which flows, what order
├── flows/                                   one file per test, each readable top to bottom
└── subflows/                                the shared, reusable parts
    ├── complete_onboarding_until_first_challenge.yaml
    ├── dismiss_system_interruptions.yaml
    ├── answer_current_challenge.yaml
    └── acknowledge_grading_result.yaml
```

The subflows exist because all five tests need the same two-minute walk through onboarding, and because
that walk is the part most likely to need changing when Duolingo ships a new experiment. Keeping it in
one file means an onboarding change is a one-file fix rather than a five-file fix.

---

## What a failure looks like

Maestro prints the failing step and the reason, and the run exits non-zero:

```
[Failed] First lesson happy path (3m 36s)
  Assertion is false: id: com.duolingo:id/challengeInstruction is visible
```

Where to look, in the order I would look:

1. **`artifacts/report/junit.xml`**. Machine-readable results, one testcase per flow. This is what CI
   would consume.
2. **`artifacts/screenshots/`**. The screenshots each flow takes at its decision points.
3. **`artifacts/maestro/`**. Maestro's own debug output for the run: a full command log and, for a
   failure, the complete view hierarchy at the moment of the failure. The hierarchy is the single most
   useful artefact, because almost every failure is either "the element moved" or "the screen was not
   what we thought it was", and the hierarchy tells you which.
4. **`artifacts/emulator.log`**. Only relevant if the emulator itself died.
5. **`artifacts/video/`**. With `--record`. Joined into `full-run.mp4` when ffmpeg is available,
   otherwise left as numbered chunks.

Reading a failure: if the failing step is inside the onboarding loop, Duolingo has almost certainly
changed a screen and the selector regex needs a new entry. If the failing step is one of the lesson
assertions, that is a real signal about the app.

---

## What's flaky, honestly

One thing retries, and it is deliberate: the app launch at the top of the onboarding subflow is wrapped
in a `retry` block, because `clearState` plus an immediate launch occasionally leaves a blank window
(measured and explained in [tests/OBSTACLES.md](tests/OBSTACLES.md#9-clearing-app-state-and-launching-in-the-same-breath-sometimes-left-a-blank-window)).
That is setup, not an assertion. No assertion in this suite is retried, because a retried assertion
hides exactly the intermittent bug you most want to hear about.

What follows is what I would still expect to see fail occasionally, and why.

- **The onboarding loop is the main risk.** It answers whatever question is on screen, but it only knows
  the question types it has seen. If an experiment introduces a screen whose CTA is gated on a control
  that does not match the selector regex, the loop runs out of iterations and the flow fails. That is by
  design: I would rather the test fail loudly than skip a screen quietly. Expect to add a selector after
  a Duolingo release.
- **`CONTINUE|GOT IT` is matched on visible text**, because the grading ribbon has no resource IDs. Copy
  changes and any non-English locale will break it. This is the first thing I would fix given accessibility
  IDs.
- **Challenge types vary run to run.** `answer_current_challenge.yaml` handles the two the first lesson
  actually opens with, image selection and the word bank, each anchored on an ID unique to that type.
  A third type would fail the flow rather than be silently skipped. This one already bit me once: I
  assumed image selection was always first, it held for a dozen runs, and then it did not.
- **Timing under load.** Timeouts are 30 to 120 seconds, generous for an emulator sharing a laptop with
  a build. On a loaded machine the 120-second wait for the intro screen is the one most likely to be hit.
- **Network dependence.** Onboarding downloads course content. On a slow connection flows will be slow,
  and on a broken connection they will fail for a reason that has nothing to do with the app.
- **Emulator graphics.** Running headless with software rendering crashed the emulator process during
  development, which is why `--headless` uses `-gpu host` and the default is a real window.

What is *not* flaky, and has been stable across runs: everything that keys off Duolingo's own resource
IDs. The app is well instrumented outside the grading ribbon, which is what made this tractable.
