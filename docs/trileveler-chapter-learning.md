# TriLeveler Pro chapter Input Trim learning

Local action: `Learn TriLeveler Pro Input Trim for Chapter Regions.lua` (0.1.0).

The action drives the installed TriLeveler Pro's actual **Learn Input Trim**
control. It uses the plug-in's current **Target LUFS**, sets **Learn Duration**
to **30 seconds**, and plays from the beginning of each chapter until the
plug-in finishes. Pauses do not count as learned speech. It uses normal project
playback, including routing, item/take gains, and FX preceding TriLeveler Pro;
it does not estimate loudness from the raw source files.

The chapter scope is all non-overlapping regions in timeline order from
`00 Opening Credits` onwards. Opening Credits is not learned separately: it
receives the same absolute Input Trim as the region beginning `01 `, regardless
of whether that chapter is named `01 Chapter One` or `01 Chapter 1`.

## Install and run

Find the installed action in REAPER’s Action List under **Learn TriLeveler Pro Input Trim for Chapter Regions**.

1. In REAPER, open **Actions → Show action list → New action → Load ReaScript**
   and select that file. It needs loading only once.
2. Select the track containing TriLeveler Pro, for example **All FX**. The
   action supports one top-level TriLeveler Pro on the selected track, including
   the master track. Track FX containers and take FX are not supported.
3. Set TriLeveler Pro's **Target LUFS** to the desired value. Stop transport,
   leave project playrate at **1.0**, and run the action.
4. Let it play the opening portion of each chapter. The progress window shows
   elapsed playback, not a separate speech counter. Keep the project, its
   routing/solo/mute state, and its FX controls unchanged while it runs.
5. Review the resulting **Input Trim** envelope and the per-region report in
   the ReaScript console. One Undo removes the batch automation.

The action runs immediately; it does not show an approval dialogue. It plays
in real time through the existing output routing. It does not need SWS.

## Results and restoration

Each successfully learned chapter receives one constant **absolute** Input
Trim value throughout its region. Opening Credits inherits chapter 01's value.
Square envelope points prevent interpolation across the chapter. The action
restores the original envelope value in gaps and after successful regions and
retains existing points outside those regions. One-sample guard points localise
the transitions; inserting boundary points can change the interpolation of an
existing curved envelope segment near a boundary. Overlapping chapter regions
and Input Trim automation items are rejected rather than overwritten.

No results are written until all learning passes have finished. Escape,
closing the progress window, stopping/pausing playback, changing projects, or
changing a monitored learning control cancels the whole batch. Successful
results collected before cancellation are discarded.

The original Input Trim, Gate Threshold, Learn Duration, Input Trim envelope,
automation override, repeat state, cursor, time/loop selections, and arrange
view are restored after learning. The final envelope is then written in one
undo block. **Target LUFS is read and monitored; the action never writes it.**
Learning may internally update Gate Threshold, but these changes are not kept
or automated. Input Trim automation is temporarily bypassed during learning;
other project automation continues to play normally, under a temporary global
Trim/Read override to prevent automation writing during the passes.

The original Input Trim is used as the starting value for every Learn pass;
the previously learned chapter's value is not carried into the next pass.

## Native Learn limits

With Learn Duration at 30 seconds, the installed TriLeveler Pro times out after
90 seconds of processed audio if it cannot gather enough classified speech.
The script follows that behaviour. It leaves a region unchanged and reports
it if the region is too short, learning does not finish within the region, or
learning times out. If chapter 01 cannot complete Learn, Opening Credits is
also left unchanged. Results reaching the plug-in's ±20 dB trim limit are
applied with an explicit review warning.

The installed plug-in exposes a Learn button that clears on both success and
timeout, without a separate outcome parameter. The action therefore rejects
completion close to the 90-second deadline conservatively. Its timing margin
is at least 250 ms and includes the reported output latency. A valid completion
very close to timeout can consequently be left unchanged for manual review.
The plug-in itself is not modified to add telemetry.

Active envelopes or parameter modulation on controls that could change or
cancel learning are rejected during preflight. Existing Input Trim points are
supported; Input Trim automation items are not. The track/FX must be enabled
and online. The script does not change solo/mute or routing to manufacture a
signal; the current playback path must deliver the intended chapter audio to
TriLeveler Pro.

## Validation

Run from the repository root:

```sh
luac -p 'Learn TriLeveler Pro Input Trim for Chapter Regions.lua'
luac -p tests/test_trileveler_chapter_learn.lua
lua tests/test_trileveler_chapter_learn.lua
```

The standalone tests exercise the controller with a simulated REAPER API:
timeline scope, current-target retention, 30-second Learn setup, pauses,
Opening Credits inheritance, raw/normalised FX envelope ranges, constant
regions, adjacent boundaries, outside/skipped-region preservation, zero
correction, timeout handling, cancellation/restoration, incompatible automation,
and rollback of a failed automation write. They do not run the native JSFX
audio engine. Syntax/controller checks are not a REAPER or listening acceptance
test; the first in-host run remains to be checked.
