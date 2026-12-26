# Script Index

Index of the scripts currently published in this repository. The ReaPack `index.xml` is the install manifest; this file is the plain-language reference.

Total public scripts indexed: 82

> **Legacy workflow note:** The breath-detection/reduction workflow, the automated click-detection/reduction workflow, and `Re-Import Rendered Files.lua` are retained for reference and experimentation but are **not part of David Winter's current production workflow**. The two Click Double-Checker scripts are separate tail-click QC tools and remain current.

## JSFX effects

| Effect | What it does | Notes |
| --- | --- | --- |
| `TriLevelerPro.jsfx` | Learns a voice-level target and room-tone threshold, then applies limited fast, medium and slow voice correction while preserving ambience outside speech. | Early beta; includes live learning progress. |
| `Adaptive Phase Rotator.jsfx` | Rotates the phase of a mono narration track using learned, adaptive, or learned-plus-adaptive modes. | Early beta. Installs with its learning action. |
| `Adapterer.jsfx` | Learns a narration baseline and optionally matches it to one of 14 embedded voice-reference profiles. | Beta release. |
| `AllAGater.jsfx` | Applies a three-knee gate with a quiet-input attenuation shelf, a closed-state transfer graph, and peak-hold metering. | [Transfer controls and version 2 compatibility](README.md#allagater-transfer-controls). |
| `Compressorer.jsfx` | Applies two or three gentle serial compressor stages with linked or manual setup and ReaComp-style timing. | Early beta. |
| `Expanderer.jsfx` | Applies maximum attenuation near Threshold, then progressively returns to unity toward a lower Target. | Early beta. |
| `Remote Recorder Input Tap.jsfx` | Passes the selected microphone input to the Remote Recorder extension. | Installed with Remote Recorder; not intended for use alone. |

## Legacy breath workflow

These scripts are retained because the workflow may still be useful or interesting, but they are not part of the current recommended workflow.

| Script | What it does | Notes |
| --- | --- | --- |
| `Breath Detection Advanced.lua` | Detects likely breaths on the Breaths track using silence removal, gate splitting, ZCR, RMS, peak, edge, and source-track checks. | **Legacy workflow.** Former main breath detector. |
| `Breath Reduction.lua` | Processes all breath markers, finds overlapping source audio, splits it, and reduces the matching pre-FX volume segment. | **Legacy workflow.** Batch reducer. |
| `Breath Reduction (Single Item).lua` | Reduces the source audio for the breath marker at the edit cursor and auditions the result. | **Legacy workflow.** Manual reducer. |
| `Breath Comparison.lua` | Stores before and after snapshots of the Breaths track and reports which breath items were removed. | **Legacy workflow.** QC helper. |
| `Start or Recheck Breath.lua` | Auditions the next breath marker from the current cursor or saved breath checkpoint. | **Legacy workflow.** Navigation helper. |
| `Check Next Breath.lua` | Accepts the current breath check, removes its marker, updates the checkpoint, and auditions the next marker. | **Legacy workflow.** Navigation helper. |
| `Mark Breath.lua` | Removes the current breath marker and creates a Check Breath region for manual follow-up. | **Legacy workflow.** Manual review marker. |
| `Rename Track to Breaths.lua` | Renames the selected track to Breaths. | **Legacy workflow.** Setup helper. |
| `Copy to Breaths, Clicks and Renders Tracks.lua` | Copies items from the selected source track to Breaths, Clicks, and Renders workflow tracks, then removes the source track. | **Legacy workflow.** Track-name workflow helper. |

## Legacy automated click workflow

These automated detection/reduction scripts belong to the same older cleanup system as the breath workflow and are retained for reference rather than as the current recommended workflow.

| Script | What it does | Notes |
| --- | --- | --- |
| `Click Detection.lua` | Detects click candidates, filters them, colours/cleans the result, and prepares Clicks/Renders workflow items. | **Legacy workflow.** Former main click detector. |
| `Start or Recheck Click.lua` | Auditions the next click marker from the current cursor or saved click checkpoint. | **Legacy workflow.** Navigation helper. |
| `Check Next Click.lua` | Accepts the current click check, removes its marker, updates the checkpoint, and auditions the next marker. | **Legacy workflow.** Navigation helper. |
| `Click Reduction (Silence).lua` | Splits the source audio around a click marker and reduces that segment with pre-FX volume automation. | **Legacy workflow.** For clicks handled by attenuation. |
| `Click Reduction (Mid-Dialogue).lua` | Splits a padded source segment around a click marker, applies RX De-click as take FX, and creates a Check Click region. | **Legacy workflow.** Requires the configured RX plugin and preset. |

## Tail-click QC

| Script | What it does | Notes |
| --- | --- | --- |
| `Click Double-Checker.lua` | Moves the tails-check marker forward and plays the end of the current item. | Current Quick Keys-oriented tail-click QC helper. |
| `Click Double-Checker (Click Found).lua` | Marks a confirmed tail click, moves the tails-check marker forward, and plays the next tail area. | Current companion to Click Double-Checker. |

## Punch, ripple, and pause editing

| Script | What it does | Notes |
| --- | --- | --- |
| `Ripple Insert Start.lua` | Starts a ripple-insert recording pass by splitting at the cursor, creating space, and recording. | Used by punch helpers. |
| `Ripple Insert End.lua` | Ends a ripple-insert recording pass and closes the inserted gap. | Used by punch helpers. |
| `Ripple Punch-In.lua` | Runs Ripple Insert Start when stopped and Ripple Insert End when playing or recording. | Resolves companion scripts by filename. |
| `Smart Punch and Roll.eel` | Punch-and-roll helper with silence scanning and preroll handling. | EEL version. |
| `Smart Ripple Insert Punch and Roll.eel` | Silence-aware ripple-insert punch-and-roll helper using the Ripple Insert Start and End actions. | Depends on companion actions. |
| `Multicast Ripple Punch In.lua` | Placeholder-aware multicast punch-in workflow with next-track selection and automation handling. | Workflow-specific. |
| `Multicast TIghten Tail before Punch.lua` | Trims excess silence from the previous item before a multicast punch. | Used by multicast punch-in. |
| `Pause Trimmer.eel` | Analyses a pause and removes excess length in one script. | Current single-script pause trimmer. |

## Regions, placeholders, and project structure

| Script | What it does | Notes |
| --- | --- | --- |
| `Chapter Region Maker.eel` | Trims chapter edges, creates or opens the chapter region, and runs related room-tone and automation safety actions. | Core chapter workflow. |
| `Line Region Maker.eel` | Detects useful audio bounds for each media item and creates a region named from the source-file identifier. | Current game/ADR/line-delivery tool; intended for line-ID-based delivery and does not alter the item bounds. |
| `Create Retail Sample Region.lua` | Creates a region from the time selection and names it 99 Retail_Sample. | Retail sample helper. |
| `Create Voice Reference Placeholders.lua` | Creates voice-reference placeholder items from region or marker text. | Placeholder workflow. |
| `Check Voice Reference.lua` | Previews voice-reference material by matching placeholder text to regions or markers. | Placeholder workflow. |
| `Regions from Additional Cast Items.lua` | Creates parent-named regions from Additional Cast child-track items. | Additional-cast workflow. |
| `Regions from SubProjects.lua` | Creates top-level regions for subproject items on Track 1. | Fixed Track 1 assumption. |
| `SubRegions from SubProjects.lua` | Creates subregions from selected subproject tabs. | Interactive subproject helper. |
| `Subregions from Subprojects (Headless).lua` | Extracts subregions from subprojects without relying on the tab-based workflow. | Headless subproject helper. |
| `Index Track GUIDs.lua` | Stores important track GUIDs in project extstate for template-based sessions. | Intended as an SWS startup action. |

## Import, export, and external workflow integration

| Script | What it does | Notes |
| --- | --- | --- |
| `ADR Script Import.lua` | Imports ADR CSV data and creates named project regions. | Uses the ADR folder convention. |
| `Build_and_Update_from_Sources.lua` | Builds or updates a project timeline from a single Sources CSV, inserting placeholders or takes. | Uses the Sources folder convention. |
| `Bulk Import Pozotron Pickups.lua` | Imports Pozotron-style pickup CSV marker files and aligns them to matching regions. | Pickup import workflow. |
| `Bulk Import Hero Pickups.lua` | Imports pickup CSVs exported from The Narrator's Hero and places them inside the matching chapter regions, skipping pickups already in the project. | Put the CSVs in a `Hero Pickups` folder beside the saved project. |
| `Script Sync Add Pickup Region.lua` | Lets Script Sync and Proofer in The Narrator's Hero add, reword, remove and restore numbered pickup regions, and follow playback in the matching open project. | Run by the app through REAPER's web interface. |
| `Re-Import Rendered Files.lua` | Reimports rendered files and rebuilds the Breaths/Renders workflow state. | **Legacy workflow.** Belongs to the former breath/click cleanup system. |
| `Pay Calculator.lua` | Calculates pay from selected-track take filenames and matching Sources CSV data. | Business workflow helper. |
| `Change_Project_Start_Time.lua` | Sets the project start-time offset from the edit cursor. | Uses SWS/S&M. |

## FX, routing, and automation

| Script | What it does | Notes |
| --- | --- | --- |
| `Build Character FX Tracks and Sends.lua` | Builds or repairs Character FX tracks and sends from the All FX, Dialogue Bus, and Reverb Bus layout. | Routing setup helper. |
| `Reset Character FX Tracks and Sends.lua` | Resets send-mute automation for the Character FX routing layout. | Requires SWS/BR envelope actions. |
| `Serialise FX Chains.lua` | Splits FX chains into one-plugin-per-track managed chains. | All FX / Dialogue Bus workflow. |
| `Simultaneous Speaker FX Baking.lua` | Copies All FX track FX to selected item takes and glues each item. | Take-FX baking helper. |
| `Disable ReaGate.lua` | Selects or creates ReaGate Dry automation on the selected track and inserts reset points. | ReaGate envelope helper. |
| `Reduce Reagate Threshold.lua` | Creates a four-point ReaGate threshold dip over the time selection. | ReaGate envelope helper. |
| `Nudge Peak Volume Down with Automation.lua` | Finds the peak in the time selection and shapes a pre-FX volume dip around it. | Envelope helper. |
| `Copy Automation from First Item in Solo or Child Tracks to Later Items.lua` | Uses the first region or first item area as an automation template for later items on solo or child tracks. | Broad folder-aware automation copier. |
| `Copy Automation from First Item to All Subsequent Items In Track.lua` | Uses one selected child-track item as the automation template for later items on that same child track. | Manual selected-item template variant. |
| `Copy all Track Items to End for FX Learning.lua` | Copies selected tracks items sequentially after the project end for FX learning. | FX-learning helper. |
| `List TakeFX on Track.lua` | Lists take FX used by items on the first selected track. | Diagnostic helper. |
| `Learn Adaptive Phase Rotator from Time Selection.lua` | Analyses the time selection on the selected track to set up Adaptive Phase Rotator. | Installs with Adaptive Phase Rotator. Requires REAPER 7 and SWS/S&M. |
| `Increase Peak Display.lua` | Increases REAPER peak display gain. | Uses SWS/S&M. |
| `Decrease Peak Display.lua` | Decreases REAPER peak display gain. | Uses SWS/S&M. |
| `Reset Peak Display to 0.lua` | Resets REAPER peak display gain to 0 dB. | Uses SWS/S&M. |

## Takes, item colours, and comping

| Script | What it does | Notes |
| --- | --- | --- |
| `Character Take Report.lua` | Reports per-track item counts, coloured/rejected items, and active take usage. | Reporting helper. |
| `Colour Best Takes Based On Files Remaining.lua` | Colours matching regions or items based on rendered MP3 filenames remaining in the Renders folder. | Renders-folder workflow. |
| `Extract Best Takes from Tracks 1&2 to Tracks 3&4.lua` | Extracts and assembles green best-take regions from Tracks 1 and 2 onto Tracks 3 and 4. | Fixed track-position comping helper. |
| `Re-Order Audition Takes.lua` | Reorders adjacent audition takes into alternating order, ripples the original block, and creates a region. | Audition comping helper. |
| `FInd Next Multitake Item.lua` | Moves the edit cursor to the next coloured non-orange multitake item. | Navigation helper. |
| `Turn All Multitake Items Red.lua` | Colours all multitake items on selected tracks red. | Item-state helper. |
| `Toggle Item Colours.lua` | Cycles selected item colours through the workflow colour states. | Item-state helper. |
| `Move from Parent to Child based on tag.lua` | Reads speaker tags from item notes, creates matching child tracks, and moves items to those tracks. | Folder workflow helper. |
| `Move Items to Named Track.lua` | Moves selected items to a typed destination track, optionally creating it. | General item-routing helper. |
| `Copy to All Tracks.lua` | Duplicates all items from Track 1 onto all other tracks. | Fixed Track 1 utility. |

## QC and validation

| Script | What it does | Notes |
| --- | --- | --- |
| `Check for Empty Tracks in 15-Minute Checkpoint.lua` | Checks regions for empty tracks and reports items with take or item FX. | Checkpoint QC helper. |
| `Check Gaps Between Items.lua` | Finds long pauses or gaps between items on non-excluded tracks. | Workflow-specific; tied to a particular multicast/project-structure variant rather than general audiobook QC. |
| `Detect Long Pauses.lua` | Analyses the selected tracks together and adds a "Long Pause?" marker wherever all of them are silent for more than 1.2 seconds. | Uses the time selection if there is one. Measures before track FX. |
| `Duplicate Empty Item Checker.lua` | Reports duplicate item notes and their item locations. | Project hygiene helper. |
| `Find Text in Item Notes.lua` | Finds the item notes that best match some typed text, then selects and shows those items. | Tolerates small spelling differences and partial quotes. |
| `Play-Pause when Proofing.lua` | Toggles playback and moves the Proofed up to here marker when pausing. | Proofing helper. |
| `Validate Items on Correct Tracks.lua` | Checks bracket-derived character names against track names and can move mismatched empty items. | Character-track validation helper. |

## General utilities

| Script | What it does | Notes |
| --- | --- | --- |
| `Close Gaps in Room Tone.lua` | Closes gaps on the Room Tone track or the selected fallback track. | Room Tone helper. |
