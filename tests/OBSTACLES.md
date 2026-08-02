# Obstacles: what fought back, and what I did about it

Notes taken while automating an app I do not control, in the order I hit them.

## 1. Duolingo does not ship a universal APK

Play delivers it as a split App Bundle, so there is no single file to `adb install`. The download is a
zip containing a base APK plus per-ABI, per-density and per-language splits.

**Worked around it** in [scripts/app.sh](../scripts/app.sh): read the device's real `ro.product.cpu.abi`
and `wm density`, map the density to its bucket, pick base + matching ABI split + matching density split,
and install them together with `adb install-multiple`. Installing every split fails, because the ABI
splits conflict with each other.

## 2. The onboarding funnel is A/B tested, so a linear script is worthless

Fourteen screens on the run I recorded, six of which are questions, and the order and wording change
between cohorts. A recorded script would have been dead within a week, and it would only ever have
proven that *one* variant works.

**Worked around it** with a state machine instead of a script
([complete_onboarding_until_first_challenge.yaml](subflows/complete_onboarding_until_first_challenge.yaml)):
loop until the lesson's CHECK button appears, and on each iteration answer whatever question is on
screen (`languageName`, `sourceCard`, `priorProficiencyCard`, `motivationCard`, `xpGoalOption*`,
`optionHeader` are matched with one regex) and then press the primary CTA. The loop is capped at 40
iterations so a genuine funnel block fails the test instead of hanging.

This is the single most valuable thing in the suite: it tests the *contract* of onboarding
("every screen must be answerable and must lead to the lesson") rather than one snapshot of it.

## 3. A runtime permission dialog interrupts onboarding, and Maestro's permission handling did not suppress it

Android 13+ asks for `POST_NOTIFICATIONS` roughly two thirds of the way through onboarding. The dialog
belongs to `com.android.permissioncontroller`, not to the app, so it is invisible to any app-scoped
selector. My first probe run hung here: the loop kept pressing a CTA that was behind a modal dialog
until it ran out of iterations.

Worth noting because it surprised me: `launchApp: permissions: { all: allow }` did **not** pre-grant the
notification permission, so the dialog still appeared.

**Worked around it** with [dismiss_system_interruptions.yaml](subflows/dismiss_system_interruptions.yaml),
called at the top of every loop iteration. It matches on the permission controller's resource IDs rather
than on the button text, which also sidesteps the fact that the deny button reads `Don't allow` with a
typographic apostrophe (U+2019) that is easy to mistype in a selector and impossible to notice when it fails.

The same subflow handles the launcher's "add the Duolingo widget to your home screen" dialog, which
appears near the end of onboarding and belongs to a third package again
(`com.google.android.apps.nexuslauncher`).

## 4. The grading ribbon has no resource IDs at all

The rest of the app is well instrumented (`submitButton`, `challengeInstruction`, `hintablePrompt` are
all stable). The feedback ribbon that appears after CHECK is Compose interop: the "Nice!" text, the
result icon and the CONTINUE button all come through with empty `resource-id` and empty
`content-desc`.

**Worked around it** by matching the CTA on its visible text with the regex `CONTINUE|GOT IT`, which
covers both the correct and incorrect branches
([acknowledge_grading_result.yaml](subflows/acknowledge_grading_result.yaml)).

This is the most fragile selector in the suite and I would replace it on day one at Wild: it breaks the
moment the copy changes or the app runs in any locale other than English. The least-bad alternative I
found is the container `com.duolingo:id/continueButtonGreenStub`, which does have an ID but only exists
on the correct-answer branch, so it does not cover the failure case.

## 5. A disabled button still reports itself as clickable

On the daily-goal screen the primary CTA is `enabled="false"` until a goal is chosen, but it still
reports `clickable="true"` in the accessibility tree. A plain `tapOn` therefore "succeeds", the screen
does not change, and the loop silently burns iterations.

**Worked around it** by putting `enabled: true` in the selector, so the tap only fires on a CTA that can
actually do something. This is also filed as a finding, since it affects switch access users the same
way it affected my test.

## 6. Wrong answers re-queue the same challenge, so counting progress is not deterministic

The suite cannot know the correct answer without embedding a Spanish dictionary, and a wrong answer
puts the same challenge back in the queue. Any test shaped like "answer N challenges and expect to
finish" would loop unpredictably.

**Worked around it** by asserting the lesson *loop contract* instead of lesson progress: CHECK is
disabled until an answer is selected, becomes enabled once one is, submitting always produces exactly
one graded result, and acknowledging it always lands on another answerable challenge. That holds whether
the answer was right or wrong, which makes it a stable assertion and still a meaningful one.

### The first challenge is not always the same type

I originally assumed the first challenge of the first Spanish lesson was always image selection,
because that is what it had been on every run. Two flows then failed on a run where it was a word-bank
"Translate this sentence" challenge instead, and my positional fallback tapped something that was not
a word.

This is the mistake worth recording: the assumption held for a dozen runs before it broke, and the
suite would have looked green the whole time. Flows 02 and 05 passed on that same run purely because
they happened to draw image challenges.

The fix was to stop guessing by position and anchor on the container ID the word bank does expose,
`com.duolingo:id/tapInputViewContainer`, selecting a word with `childOf` plus `text: ".+"`. The
subflow now has one branch per challenge type, each keyed off an ID that only exists for that type.
A second word is tapped only if CHECK has not enabled after the first, because the two challenge
types differ in how many taps it takes to make the answer submittable.

## 7. Animations caused element-not-found races

Screens mount in stages, so a bare `assertVisible` immediately after a transition failed intermittently
even though the element appeared a moment later. My first probe run failed exactly this way.

**Worked around it** two ways: `stabilise_device_for_testing` in [scripts/emulator.sh](../scripts/emulator.sh)
sets all three animation scales to 0 during provisioning, and every cross-screen wait uses
`extendedWaitUntil` with an explicit timeout instead of an immediate assertion. Bare `assertVisible` is
only used for things that must be true *right now*, which is what an assertion should mean.

## 8. The emulator itself was a source of failure

Running headless with `-gpu swiftshader_indirect` on Apple Silicon crashed the emulator process partway
through a graphics-heavy session, taking the run with it.

**Worked around it** by defaulting to `-gpu auto` with a window, and using `-gpu host` for `--headless`
runs. Software rendering is a false economy for an app this animated.

## 9. Clearing app state and launching in the same breath sometimes left a blank window

Two of five flows failed the first time I ran the whole suite, both with the same symptom: after
`launchApp: clearState: true`, the screen sat on Duolingo's green `windowBackground` for the full
timeout with **zero nodes in the view hierarchy**. Not a selector problem. Nothing was on screen.

I did not want to guess, so I measured before changing anything:

| Experiment | Result |
|---|---|
| `pm clear` then launch, 6 runs | intro screen in 5-6 s, 6/6 |
| Same, with `screenrecord` running (the one thing that differed) | 5 s, 3/3 |
| Same, with airplane mode on, sampled every 15 s for 90 s | intro screen renders offline, every sample |

So the app does not normally do this, the recorder was not the cause, and the network was not the
cause. The answer was in Maestro's own log:

```
01:35:10.209 Launching app com.duolingo
01:35:10.209 Stopping com.duolingo app during launch
01:35:10.260 Launch app "com.duolingo" with clear state COMPLETED
```

A stop landing in the same millisecond as the launch kills the process just after its window is
created, and an empty window is exactly what a green background with no views looks like. That makes
it a harness race, not a Duolingo defect, which is why it is written up here and not in
[findings.md](../findings.md).

**Worked around it** by wrapping the launch and the intro-screen check in a `retry` block at the top of
the onboarding subflow, so a dead cold start relaunches instead of burning the timeout. The retry is on
setup only. No assertion in this suite is ever retried, because a retried assertion is a hidden bug.
The measured 5-6 second baseline also let me cut that first timeout from 120 s to 45 s, so a genuine
launch failure now surfaces in well under a minute instead of two.

## 10. No Play Store on a plain `google_apis` system image

Duolingo logs `Play Integrity initialization error ... CANNOT_BIND_TO_SERVICE` on every launch. Nothing
in the tested flow degrades, but it is worth knowing that this environment is not identical to a retail
device, and it is why the app has to be sideloaded rather than installed from the store.
