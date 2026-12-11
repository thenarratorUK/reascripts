-- @description Learn TriLeveler Pro Input Trim for Chapter Regions
-- @author David Winter
-- @version 0.1.0
-- @about
--   Select the track containing TriLeveler Pro and run with transport stopped.
--   Uses the real plug-in, its CURRENT Target LUFS, and 30 seconds of learned
--   speech at the beginning of each region from 00 Opening Credits onwards.
--   Opening Credits inherits chapter 01's result. Each other region has its
--   own Learn pass. Playback/routing/upstream FX are used normally, in real
--   time. The script never changes Target LUFS or the source audio.
--
--   At the end, writes constant Input Trim automation within successful
--   regions, preserving existing points outside those regions. Restores Gate
--   Threshold, Learn Duration, cursor, loop/time selection and automation mode.
--   Escape, closing the progress window, or stopping playback cancels the
--   whole batch without applying its results. Do not edit while it runs.
--
--   TriLeveler Pro's native 90-second timeout still applies to a 30-second
--   Learn. Timed-out/too-short regions are reported and left unchanged. A
--   completion too close to that timeout is conservatively left unchanged,
--   because the installed plug-in has no separate success/timeout parameter.
--   Requirements: REAPER 7; one selected track, one top-level TriLeveler Pro.

local TITLE = "TriLeveler Pro chapter learning"
local OPENING_NAME = "00 Opening Credits"
local LEARN_SECONDS = 30
local LEARN_TIMEOUT = math.max(LEARN_SECONDS * 3, LEARN_SECONDS + 15)
local SECTION = "TriLevelerProChapterLearn"
local M = {}

local function normalise(text)
  return text:lower():gsub("^%-", ""):gsub("^%s+", ""):gsub("%s+$", "")
end

-- Keep the selection logic independently testable without loading REAPER.
function M.chapter_regions(regions)
  table.sort(regions, function(a, b)
    if a.start == b.start then return a.finish < b.finish end
    return a.start < b.start
  end)
  local opening
  for _, region in ipairs(regions) do
    if normalise(region.name) == normalise(OPENING_NAME) then
      assert(not opening, "More than one 00 Opening Credits region was found.")
      opening = region
    end
  end
  assert(opening, "No region named 00 Opening Credits was found.")
  local chapters, first_chapter = {}, nil
  for _, region in ipairs(regions) do
    if region.start >= opening.start then
      assert(region.finish > region.start, "A chapter region has no duration.")
      local previous = chapters[#chapters]
      assert(not previous or region.start >= previous.finish - 0.0000001,
        "Chapter regions overlap: " .. (previous and previous.name or "") ..
        " / " .. region.name .. ". Resolve the overlap before learning.")
      chapters[#chapters + 1] = region
      if region ~= opening and normalise(region.name):match("^01%s") then
        assert(not first_chapter, "More than one chapter 01 region was found.")
        first_chapter = region
      end
    end
  end
  assert(first_chapter, "No chapter 01 region was found after Opening Credits.")
  return chapters, opening, first_chapter
end

function M.envelope_range(chunk)
  local lo, hi = chunk:match("<PARMENV%s+%S+%s+([%+%-%d.eE]+)%s+([%+%-%d.eE]+)")
  lo, hi = tonumber(lo), tonumber(hi)
  assert(lo and hi and hi > lo, "Could not read the Input Trim envelope range.")
  return lo, hi
end

function M.envelope_value(db, parameter_min, parameter_max, envelope_min, envelope_max)
  assert(parameter_max > parameter_min, "Invalid Input Trim parameter range.")
  local fraction = (db - parameter_min) / (parameter_max - parameter_min)
  return envelope_min + math.max(0, math.min(1, fraction)) * (envelope_max - envelope_min)
end

local function field(chunk, name, value)
  local count
  chunk, count = chunk:gsub("(\n%s*" .. name .. "%s+)%S+", function(prefix)
    return prefix .. tostring(value)
  end, 1)
  assert(count == 1, "Could not update envelope field " .. name .. ".")
  return chunk
end

function M.envelope_plan(segments, sample_rate, evaluate)
  local groups, group = {}, nil
  for _, segment in ipairs(segments) do
    if not group or segment.start > group.finish + 0.0000001 then
      group = {start = segment.start, finish = segment.finish, segments = {}}
      groups[#groups + 1] = group
    end
    group.segments[#group.segments + 1] = segment
    group.finish = segment.finish
  end
  for index, current in ipairs(groups) do
    local guard_distance = 1 / sample_rate
    if index > 1 then
      guard_distance = math.min(guard_distance, (current.start - groups[index - 1].finish) / 2)
    end
    current.guard = math.max(0, current.start - guard_distance)
    current.before = evaluate(current.guard)
    current.after = evaluate(current.finish)
  end
  return groups
end

if not reaper then return M end

local ctx, finished = nil, false

local function fail(message) error(message, 0) end
local function ensure(ok, message) if not ok then fail(message) end end

local function get_chunk(envelope)
  local ok, chunk = reaper.GetEnvelopeStateChunk(envelope, "", false)
  ensure(ok, "Could not read an automation envelope.")
  return chunk
end

local function parameter(name)
  for index = 0, reaper.TrackFX_GetNumParams(ctx.track, ctx.fx) - 1 do
    local ok, current = reaper.TrackFX_GetParamName(ctx.track, ctx.fx, index, "")
    if ok and normalise(current) == normalise(name) then return index end
  end
  fail("TriLeveler Pro does not expose " .. name .. ".")
end

local function read(key)
  return reaper.TrackFX_GetParam(ctx.track, ctx.fx, ctx.params[key])
end

local function write(key, value)
  local _, lo, hi = reaper.TrackFX_GetParam(ctx.track, ctx.fx, ctx.params[key])
  ensure(hi > lo, "Invalid range for " .. key .. ".")
  ensure(reaper.TrackFX_SetParamNormalized(ctx.track, ctx.fx, ctx.params[key],
    math.max(0, math.min(1, (value - lo) / (hi - lo)))),
    "Could not set " .. key .. ".")
end

local function valid_project()
  return ctx and reaper.ValidatePtr(ctx.project, "ReaProject*")
end

local function valid_fx()
  return valid_project() and reaper.ValidatePtr2(ctx.project, ctx.track, "MediaTrack*")
    and reaper.TrackFX_GetFXGUID(ctx.track, ctx.fx) == ctx.fx_guid
end

local function restore()
  local problems = {}
  local function attempt(label, fn)
    local ok, err = pcall(fn)
    if not ok then problems[#problems + 1] = label .. ": " .. tostring(err) end
  end
  if ctx and ctx.started then
    if valid_project() then
      attempt("Stop", function() reaper.OnStopButtonEx(ctx.project) end)
    end
    if valid_fx() then
      attempt("Learn", function() write("learn", 0) end)
      attempt("Input Trim", function() write("trim", ctx.saved.trim) end)
      attempt("Gate Threshold", function() write("gate", ctx.saved.gate) end)
      attempt("Learn Duration", function() write("duration", ctx.saved.duration) end)
      if ctx.input_chunk then
        attempt("Input Trim envelope", function()
          local env = reaper.GetFXEnvelope(ctx.track, ctx.fx, ctx.params.trim, false)
          ensure(env and reaper.SetEnvelopeStateChunk(env, ctx.input_chunk, false),
            "Could not restore its original state.")
        end)
      end
    else
      problems[#problems + 1] = "TriLeveler Pro was removed/moved or its project was closed."
    end
    if valid_project() then
      attempt("Loop", function() reaper.GetSetRepeatEx(ctx.project, ctx.saved.repeat_mode) end)
      attempt("Time selection", function()
        reaper.GetSet_LoopTimeRange2(ctx.project, true, false,
          ctx.saved.time_start, ctx.saved.time_end, false)
        reaper.GetSet_LoopTimeRange2(ctx.project, true, true,
          ctx.saved.loop_start, ctx.saved.loop_end, false)
      end)
      attempt("Cursor", function()
        reaper.SetEditCurPos2(ctx.project, ctx.saved.cursor, false, false)
      end)
      attempt("Arrange view", function()
        reaper.GetSet_ArrangeView2(ctx.project, true, 0, 0,
          ctx.saved.view_start, ctx.saved.view_end)
      end)
    end
    attempt("Automation override", function()
      reaper.SetGlobalAutomationOverride(ctx.saved.override)
    end)
    reaper.UpdateArrange()
    ctx.started = false
  end
  return problems
end

local function apply_results()
  local segments = {}
  for _, region in ipairs(ctx.chapters) do
    if region.trim then segments[#segments + 1] = region end
  end
  if #segments == 0 then return 0 end
  ensure(valid_fx(), "TriLeveler Pro is no longer available.")
  local current_regions, marker_index = {}, 0
  while true do
    local ok, is_region, start, finish_time, name, id = reaper.EnumProjectMarkers3(ctx.project, marker_index)
    if ok == 0 then break end
    if is_region then
      current_regions[#current_regions + 1] = {start = start, finish = finish_time, name = name, id = id}
    end
    marker_index = marker_index + 1
  end
  current_regions = M.chapter_regions(current_regions)
  ensure(#current_regions == #ctx.chapters, "Chapter regions changed during learning; no results applied.")
  for index, region in ipairs(ctx.chapters) do
    local current = current_regions[index]
    ensure(current.id == region.id and current.name == region.name
      and current.start == region.start and current.finish == region.finish,
      "Chapter regions changed during learning; no results applied.")
  end
  local env = reaper.GetFXEnvelope(ctx.track, ctx.fx, ctx.params.trim, false)
  local original_chunk = env and get_chunk(env)
  reaper.Undo_BeginBlock2(ctx.project)
  local ok, err = xpcall(function()
    env = reaper.GetFXEnvelope(ctx.track, ctx.fx, ctx.params.trim, true)
    ensure(env, "Could not create the Input Trim envelope.")
    local chunk = get_chunk(env)
    local lo, hi = M.envelope_range(chunk)
    ensure(reaper.GetEnvelopeScalingMode(env) == 0,
      "Unexpected scaling on the Input Trim envelope.")
    local baseline = M.envelope_value(ctx.saved.trim, ctx.trim_min, ctx.trim_max, lo, hi)
    local had_points = original_chunk and reaper.CountEnvelopePoints(env) > 0
    local function evaluate(time)
      if not had_points then return baseline end
      local _, value = reaper.Envelope_Evaluate(env, time, ctx.sample_rate, 1)
      return value
    end
    local groups = M.envelope_plan(segments, ctx.sample_rate, evaluate)
    for _, group in ipairs(groups) do
      group.after_shape = 0
      if had_points then
        local index = reaper.GetEnvelopePointByTime(env, group.finish)
        if index >= 0 then
          local _, _, _, shape = reaper.GetEnvelopePoint(env, index)
          group.after_shape = shape
        end
      end
    end
    -- Guard values above are evaluated before ANY edits. Existing automation
    -- in gaps/skipped regions must not inherit an adjacent new chapter trim.
    chunk = field(field(field(chunk, "ACT", 1), "VIS", 1), "ARM", 0)
    ensure(reaper.SetEnvelopeStateChunk(env, chunk, false), "Could not enable Input Trim automation.")
    local function insert(time, value, shape)
      ensure(reaper.InsertEnvelopePoint(env, time, value, shape, 0, false, true),
        "Could not write an Input Trim point.")
    end
    if not had_points and segments[1].start > 0 then insert(0, baseline, 1) end
    for _, group in ipairs(groups) do
      for index = reaper.CountEnvelopePoints(env) - 1, 0, -1 do
        local point_ok, time = reaper.GetEnvelopePoint(env, index)
        if point_ok and time >= group.start and time < group.finish then
          ensure(reaper.DeleteEnvelopePointEx(env, -1, index), "Could not replace chapter automation.")
        end
      end
      if group.guard < group.start then
        -- Retain any existing point at the guard; do not create equal-time
        -- points with an unspecified playback order.
        local found = false
        for index = 0, reaper.CountEnvelopePoints(env) - 1 do
          local point_ok, time = reaper.GetEnvelopePoint(env, index)
          if point_ok and math.abs(time - group.guard) < 0.000000001 then found = true; break end
        end
        if not found then insert(group.guard, group.before, 1) end
      end
      for _, segment in ipairs(group.segments) do
        insert(segment.start, M.envelope_value(segment.trim,
          ctx.trim_min, ctx.trim_max, lo, hi), 1) -- Square: constant per region.
      end
      local found = false
      for index = 0, reaper.CountEnvelopePoints(env) - 1 do
        local point_ok, time = reaper.GetEnvelopePoint(env, index)
        if point_ok and math.abs(time - group.finish) < 0.000000001 then found = true end
      end
      if not found then insert(group.finish, group.after, group.after_shape) end
    end
    ensure(reaper.Envelope_SortPoints(env), "Could not sort Input Trim points.")
    reaper.TrackList_AdjustWindows(false)
    reaper.UpdateArrange()
  end, debug.traceback)
  reaper.Undo_EndBlock2(ctx.project, "Learn TriLeveler Pro chapter Input Trims (30 s)", -1)
  if not ok then
    -- There are no yields inside this undo block; this undoes only this write.
    reaper.Undo_DoUndo2(ctx.project)
    fail("Automation was not applied; the write was rolled back.\n" .. tostring(err))
  end
  return #segments
end

local function report(status, applied, detail)
  local lines = {"\n" .. TITLE .. " — " .. status}
  if ctx then
    lines[#lines + 1] = string.format("Target: %.2f LUFS; Learn: %d seconds of speech; %d regions applied.",
      ctx.saved.target, LEARN_SECONDS, applied or 0)
    for _, region in ipairs(ctx.chapters) do
      local outcome = region.status or "not processed"
      if region.trim then
        outcome = string.format("%+.2f dB — %s", region.trim, outcome)
      end
      lines[#lines + 1] = region.name .. ": " .. outcome
    end
  end
  if detail then lines[#lines + 1] = detail end
  reaper.ShowConsoleMsg(table.concat(lines, "\n") .. "\n")
end

local function finish(success, detail)
  if finished then return end
  finished = true
  local problems = restore()
  if #problems > 0 then
    success = false
    detail = (detail or "") .. "\nRestoration needs attention:\n" .. table.concat(problems, "\n")
  end
  if gfx then gfx.quit() end
  local applied = 0
  if success then
    local ok, result = xpcall(apply_results, debug.traceback)
    if ok then applied = result else success = false; detail = tostring(result) end
  end
  reaper.DeleteExtState(SECTION, "Running", false)
  report(success and "finished" or "cancelled", applied, detail)
  local summary = success and string.format(
    "Applied Input Trim automation to %d regions.\nTarget retained: %.2f LUFS.\n\nSee the console for each chapter's result.\nUndo once to remove the batch.", applied, ctx.saved.target)
    or ("No batch results applied.\n\n" .. (detail or "Cancelled."))
  if success and applied == 0 then
    summary = "No chapter completed Learn; Input Trim automation was left unchanged.\nSee the console for details."
  end
  reaper.MB(summary, TITLE, 0)
end

local function preflight()
  ensure(reaper.GetPlayState() == 0, "Stop playback/recording before running this script.")
  local project = reaper.EnumProjects(-1, "")
  ensure(math.abs(reaper.Master_GetPlayRate(project) - 1) < 0.000001,
    "Set the project playrate to 1.0 before learning.")
  ensure(reaper.CountSelectedTracks2(project, true) == 1,
    "Select the track containing TriLeveler Pro (for example, All FX).")
  local track = reaper.GetSelectedTrack2(project, 0, true)
  local found = {}
  for fx = 0, reaper.TrackFX_GetCount(track) - 1 do
    local ok, name = reaper.TrackFX_GetFXName(track, fx, "")
    if ok and name:find("TriLeveler Pro", 1, true) then found[#found + 1] = fx end
  end
  ensure(#found == 1, "The selected track must contain exactly one top-level TriLeveler Pro.")
  ctx = {project = project, track = track, fx = found[1], params = {}, saved = {}}
  ctx.fx_guid = reaper.TrackFX_GetFXGUID(track, ctx.fx)
  ensure(reaper.TrackFX_GetEnabled(track, ctx.fx) and not reaper.TrackFX_GetOffline(track, ctx.fx),
    "Enable TriLeveler Pro and bring it online before learning.")
  ensure(reaper.GetMediaTrackInfo_Value(track, "I_FXEN") ~= 0,
    "Enable the selected track's FX chain before learning.")
  ensure(reaper.GetMediaTrackInfo_Value(track, "B_MUTE") == 0,
    "Unmute the selected track before learning.")
  local names = {
    trim = "Input Trim [dB]", target = "Target LUFS", gate = "Gate Threshold [dBFS]",
    learn = "Learn Input Trim", room = "Learn Room Tone", duration = "Learn Duration [s]",
    medium = "Med Dyn Time [ms]", hpf = "HPF", lookahead = "Lookahead",
  }
  for key, name in pairs(names) do
    local ok, index = pcall(parameter, name)
    ensure(ok, "Could not find TriLeveler Pro control: " .. name)
    ctx.params[key] = index
    ctx.saved[key] = read(key)
  end
  ensure(ctx.saved.learn < 0.5 and ctx.saved.room < 0.5,
    "Finish or cancel the plug-in's current Learn before running this script.")
  local _, lo, hi = reaper.TrackFX_GetParam(track, ctx.fx, ctx.params.trim)
  ctx.trim_min, ctx.trim_max = lo, hi
  for key, index in pairs(ctx.params) do
    local env = reaper.GetFXEnvelope(track, ctx.fx, index, false)
    if env then
      local chunk = get_chunk(env)
      if key == "trim" then
        ensure(reaper.CountAutomationItems(env) == 0,
          "Input Trim contains automation items. This script supports ordinary envelope points only.")
        ensure(chunk:match("\n%s*ACT%s+1") or reaper.CountEnvelopePoints(env) == 0,
          "Enable the existing Input Trim envelope before learning.")
        ctx.input_chunk = chunk
      elseif key ~= "gate" then
        ensure(not chunk:match("\n%s*ACT%s+1"),
          "Disable automation on TriLeveler Pro's " .. names[key] .. " before learning.")
      end
    end
    local mod_ok, modulation = reaper.TrackFX_GetNamedConfigParm(track, ctx.fx,
      "param." .. index .. ".mod.active")
    ensure(not (mod_ok and tonumber(modulation) and tonumber(modulation) ~= 0),
      "Disable parameter modulation on TriLeveler Pro's " .. names[key] .. " before learning.")
  end
  local regions, marker_index = {}, 0
  while true do
    local ok, is_region, start, finish_time, name, id = reaper.EnumProjectMarkers3(project, marker_index)
    if ok == 0 then break end
    if is_region then
      regions[#regions + 1] = {start = start, finish = finish_time, name = name, id = id}
    end
    marker_index = marker_index + 1
  end
  ctx.chapters, ctx.opening, ctx.first_chapter = M.chapter_regions(regions)
  ctx.queue = {}
  for _, region in ipairs(ctx.chapters) do
    if region ~= ctx.opening then ctx.queue[#ctx.queue + 1] = region end
  end
  ctx.sample_rate = reaper.GetSetProjectInfo(project, "PROJECT_SRATE", 0, false)
  if ctx.sample_rate <= 0 then
    local rate_ok, rate = reaper.GetAudioDeviceInfo("SRATE", "")
    ctx.sample_rate = rate_ok and tonumber(rate) or 48000
  end
  ctx.sample_rate = ctx.sample_rate or 48000
  ctx.saved.override = reaper.GetGlobalAutomationOverride()
  ensure(ctx.saved.override ~= 5, "Enable automation playback before running this script.")
  ctx.saved.repeat_mode = reaper.GetSetRepeatEx(project, -1)
  ctx.saved.cursor = reaper.GetCursorPositionEx(project)
  ctx.saved.time_start, ctx.saved.time_end = reaper.GetSet_LoopTimeRange2(project, false, false, 0, 0, false)
  ctx.saved.loop_start, ctx.saved.loop_end = reaper.GetSet_LoopTimeRange2(project, false, true, 0, 0, false)
  ctx.saved.view_start, ctx.saved.view_end = reaper.GetSet_ArrangeView2(project, false, 0, 0)
  -- Be conservative at the native timeout and at chapter ends. The plug-in
  -- does not expose which of its two completion paths cleared the button.
  local _, latency = reaper.GetInputOutputLatency()
  ctx.margin = math.max(0.25, (latency or 0) / ctx.sample_rate + 0.1)
  ctx.index, ctx.phase = 0, "between"
  ctx.ready_at = reaper.time_precise()
end

local function draw()
  if not gfx then return true end
  local key = gfx.getchar()
  if key == -1 or key == 27 then return false end
  gfx.set(0.10, 0.11, 0.13, 1); gfx.rect(0, 0, gfx.w, gfx.h, true)
  gfx.set(0.94, 0.94, 0.95, 1); gfx.setfont(1, "Arial", 17)
  gfx.x, gfx.y = 16, 14
  gfx.drawstr(string.format("Chapter %d / %d    Target %.2f LUFS", ctx.index, #ctx.queue, ctx.saved.target))
  gfx.x, gfx.y = 16, 45
  gfx.drawstr(ctx.current and ctx.current.name or "Preparing next chapter…")
  gfx.setfont(1, "Arial", 14); gfx.x, gfx.y = 16, 77
  local elapsed = ctx.current and ctx.phase == "learning"
    and math.max(0, reaper.GetPlayPosition2Ex(ctx.project) - ctx.current.start) or 0
  gfx.drawstr(string.format("%.1f s played; TriLeveler is counting 30 s of speech.", elapsed))
  gfx.x, gfx.y = 16, 107; gfx.drawstr("Opening Credits will use chapter 01's trim.")
  gfx.x, gfx.y = 16, 139; gfx.drawstr("Escape, close this window, or stop playback to cancel.")
  gfx.update()
  return true
end

local function complete_pass(status, trim)
  reaper.OnStopButtonEx(ctx.project)
  write("learn", 0)
  ctx.current.status, ctx.current.trim = status, trim
  write("trim", ctx.saved.trim)
  write("gate", ctx.saved.gate)
  ctx.phase = "between"
  ctx.ready_at = reaper.time_precise() + 0.2
end

local tick
local function step()
  ensure(reaper.EnumProjects(-1, "") == ctx.project,
    "Project changed during learning. The batch has been cancelled.")
  ensure(valid_fx(), "TriLeveler Pro was removed or moved during learning.")
  ensure(reaper.TrackFX_GetEnabled(ctx.track, ctx.fx) and not reaper.TrackFX_GetOffline(ctx.track, ctx.fx),
    "TriLeveler Pro was bypassed/offlined during learning.")
  ensure(math.abs(reaper.Master_GetPlayRate(ctx.project) - 1) < 0.000001,
    "Project playrate changed during learning.")
  for _, key in ipairs({"target", "medium", "hpf", "lookahead"}) do
    ensure(math.abs(read(key) - ctx.saved[key]) < 0.000001,
      "A TriLeveler Pro control changed during learning (" .. key .. ").")
  end
  ensure(math.abs(read("duration") - LEARN_SECONDS) < 0.000001,
    "Learn Duration changed during learning.")
  ensure(read("room") < 0.5, "Room Tone Learn was started during chapter learning.")
  ensure(reaper.GetGlobalAutomationOverride() == 0,
    "The automation override changed during learning.")
  if not draw() then finish(false, "Cancelled from the progress window."); return end
  reaper.SetExtState(SECTION, "Running", tostring(reaper.time_precise()), false)
  if ctx.phase == "between" then
    ensure(reaper.GetPlayStateEx(ctx.project) == 0, "Transport started between Learn passes.")
    if reaper.time_precise() < ctx.ready_at then reaper.defer(tick); return end
    ctx.index = ctx.index + 1
    ctx.current = ctx.queue[ctx.index]
    if not ctx.current then
      ctx.opening.trim = ctx.first_chapter.trim
      ctx.opening.status = ctx.first_chapter.trim and ("copied from " .. ctx.first_chapter.name)
        or "unchanged: chapter 01 did not complete Learn"
      finish(true)
      return
    end
    if ctx.current.finish - ctx.current.start < LEARN_SECONDS + ctx.saved.medium / 1000 + ctx.margin then
      ctx.current.status = "unchanged: region too short for a 30-second speech Learn"
      reaper.defer(tick); return
    end
    write("trim", ctx.saved.trim)
    write("gate", ctx.saved.gate)
    reaper.SetEditCurPos2(ctx.project, ctx.current.start, false, false)
    write("learn", 1)
    reaper.OnPlayButtonEx(ctx.project)
    ctx.phase, ctx.started_at = "learning", reaper.time_precise()
    ctx.last_position = ctx.current.start
  else
    ensure(reaper.GetPlayStateEx(ctx.project) == 1, "Playback stopped/paused; batch cancelled.")
    local position = reaper.GetPlayPosition2Ex(ctx.project)
    local elapsed = position - ctx.current.start
    ensure(position >= ctx.last_position - ctx.margin, "Playback was moved backwards during learning.")
    local wall_elapsed = reaper.time_precise() - ctx.started_at
    ensure(elapsed <= wall_elapsed + 2,
      "Playback was moved forwards during learning.")
    ctx.last_position = position
    if read("learn") < 0.5 then
      if elapsed < LEARN_SECONDS - ctx.margin then
        fail("Learn stopped before 30 seconds of speech could be collected.")
      elseif elapsed >= LEARN_TIMEOUT - ctx.margin then
        complete_pass("unchanged: Learn timed out (or completed too close to its timeout)")
      elseif position >= ctx.current.finish - ctx.margin then
        complete_pass("unchanged: Learn did not finish safely inside the chapter")
      else
        local trim = read("trim")
        local status = string.format("learned after %.1f seconds of playback", elapsed)
        if trim <= ctx.trim_min + 0.001 or trim >= ctx.trim_max - 0.001 then
          status = status .. "; AT TRIM LIMIT — review"
        end
        complete_pass(status, trim)
      end
    elseif position >= ctx.current.finish - ctx.margin then
      complete_pass("unchanged: chapter ended before Learn completed")
    elseif wall_elapsed > LEARN_TIMEOUT + 5 then
      complete_pass("unchanged: Learn did not complete within its timeout")
    end
  end
  if not finished then reaper.defer(tick) end
end

tick = function()
  local ok, err = xpcall(step, debug.traceback)
  if not ok then finish(false, tostring(err)) end
end

local function start()
  local running = tonumber(reaper.GetExtState(SECTION, "Running"))
  ensure(not running or math.abs(reaper.time_precise() - running) > 3,
    "Chapter learning is already running. Close its progress window to cancel it.")
  preflight()
  reaper.atexit(function()
    if not finished then finish(false, "Script terminated before completion.") end
  end)
  ctx.started = true
  reaper.SetGlobalAutomationOverride(0) -- Read existing automation; never write it during playback.
  reaper.GetSetRepeatEx(ctx.project, 0)
  if ctx.input_chunk then
    local env = reaper.GetFXEnvelope(ctx.track, ctx.fx, ctx.params.trim, false)
    ensure(reaper.SetEnvelopeStateChunk(env, field(field(ctx.input_chunk, "ACT", 0), "ARM", 0), false),
      "Could not suspend Input Trim automation for learning.")
  end
  write("duration", LEARN_SECONDS)
  if gfx then gfx.init(TITLE, 590, 180) end
  tick()
end

local ok, err = xpcall(start, debug.traceback)
if not ok then
  if ctx and ctx.started then finish(false, tostring(err))
  else reaper.MB(tostring(err), TITLE, 0) end
end

return M
