# Dependencies and Setup Notes

## External Requirements
- Many scripts in this repo expect REAPER 7.
- Several scripts require the SWS/S&M extension, especially those using `BR_*`, `NF_*`, `SNM_*`, or project-startup actions.

## Companion Script Dependencies

### Chapter Region Maker.eel
Depends on these companion scripts being installed and available as actions:
- `Close Gaps in Room Tone.lua`
- `Copy Automation from First Item in Solo or Child Tracks to Later Items.lua`
- `Reset Character FX Tracks and Sends.lua`

Also requires SWS for `BR_SetItemEdges`.

### Create Voice Reference Placeholders.lua
Optional workflow dependency:
- `Close Gaps in Room Tone.lua`

The script is configured to call that companion action when `RUN_ROOMTONE_CLOSE_GAPS = true`.

### Ripple Punch-In.lua
Depends on:
- `Ripple Insert Start.lua`
- `Ripple Insert End.lua`

### Smart Ripple Insert Punch and Roll.eel
Depends on:
- `Ripple Insert Start.lua`
- `Ripple Insert End.lua`

Also uses SWS `SNM_GetDoubleConfigVar` / `SNM_SetDoubleConfigVar` for preroll handling.

### Multicast Ripple Punch In.lua
Depends on:
- `Ripple Insert Start.lua`
- `Ripple Insert End.lua`
- `Multicast TIghten Tail before Punch.lua`

In some flows it also calls:
- `Reset Character FX Tracks and Sends.lua`

Also uses SWS preroll helpers when available.

### Index Track GUIDs.lua
Intended to be used as an SWS project startup action.

## Companion Script Resolution
Workflow scripts call their companions by filename rather than storing `_RS...`
action IDs. At runtime they check the caller's directory, the root REAPER
`Scripts` directory, and the ReaPack repository directory, then use
`AddRemoveReaScript` to obtain the correct local command ID.

No manual command-ID editing is required on macOS or Windows. Install the
documented companion scripts; if one is missing, the caller reports it instead
of running action ID `0`.

## Folder and Workflow Assumptions
These scripts are public, but some still assume a narration-oriented project layout:
- `ADR Script Import.lua` expects `../ADR/Import.csv` relative to the current project.
- `Build_and_Update_from_Sources.lua` expects a `../Sources` folder and a single CSV there.
- `Bulk Import Pozotron Pickups.lua` expects a `Pozotron` folder inside the project directory.
- `Bulk Import Hero Pickups.lua` expects a `Hero Pickups` folder beside the saved project, with each CSV named after its chapter region.
- `Pay Calculator.lua` expects a `../Sources` CSV layout.
- `Re-Import Rendered Files.lua` expects a `Breaths` track, a `00 Opening Credits` region, and a `Renders` folder. This script belongs to the **legacy breath/click cleanup workflow** and is not part of the current recommended production workflow.
- The scripts documented under the legacy breath and automated-click sections of `SCRIPT_INDEX.md` assume track names such as `Breaths`, `Clicks`, and `Renders`; they are retained for reference rather than as the current workflow.
- Current room-tone helpers may assume a track named `Room Tone`.
