-- Standalone controller tests; no REAPER instance, audio playback or source
-- project is opened. These test orchestration, not the native JSFX detector.
local script = arg[1] or "Learn TriLeveler Pro Input Trim for Chapter Regions.lua"
local passed = 0
local function equal(a, b, label)
  assert(a == b, (label or "value") .. ": " .. tostring(a) .. " ~= " .. tostring(b))
end
local function near(a, b, label)
  assert(math.abs(a - b) < 0.0000001, (label or "number") .. ": " .. tostring(a) .. " ~= " .. tostring(b))
end
local function copy(value)
  if type(value) ~= "table" then return value end
  local result = {}
  for k, v in pairs(value) do result[k] = copy(v) end
  return result
end
local function test(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

reaper = nil
local M = dofile(script)
test("timeline scope, chapter 01 and overlap rejection", function()
  local rows = {
    {name = "02 Chapter Two", start = 125, finish = 225},
    {name = "Reference", start = 0, finish = 4},
    {name = "00 Opening Credits", start = 5, finish = 14.6},
    {name = "01 Chapter 1", start = 20, finish = 120},
  }
  local chapters, opening, first = M.chapter_regions(rows)
  equal(#chapters, 3); equal(opening.start, 5); equal(first.start, 20)
  rows[#rows + 1] = {name = "Overlapping checkpoint", start = 21, finish = 150}
  equal(pcall(M.chapter_regions, rows), false)
end)
test("raw and normalised envelope ranges", function()
  local lo, hi = M.envelope_range("<PARMENV 0 -20 20 0\nACT 1 -1\n>")
  near(M.envelope_value(6, -20, 20, lo, hi), 6)
  lo, hi = M.envelope_range("<PARMENV 0:Input_Trim 0 1 0.5\nACT 1 -1\n>")
  near(M.envelope_value(6, -20, 20, lo, hi), 0.65)
end)
test("boundary guards remain in even very short gaps", function()
  local groups = M.envelope_plan({
    {start = 5, finish = 10, trim = 1},
    {start = 10.000001, finish = 20, trim = 2},
  }, 48000, function() return 0 end)
  assert(groups[2].guard > 10 and groups[2].guard < 10.000001)
end)

local function sorted_points(env)
  local points = copy(env.points)
  table.sort(points, function(a, b) return a.time < b.time end)
  return points
end
local function evaluate(env, time)
  local points = sorted_points(env)
  if #points == 0 then return env.baseline end
  if time <= points[1].time then return points[1].value end
  for i = 1, #points - 1 do
    local a, b = points[i], points[i + 1]
    if time < b.time then
      if a.shape == 1 then return a.value end
      return a.value + (b.value - a.value) * (time - a.time) / (b.time - a.time)
    end
  end
  return points[#points].value
end
local function make_env(normalised, points)
  return {lo = normalised and 0 or -20, hi = normalised and 1 or 20,
    baseline = normalised and 0.40625 or -3.75, active = 1, arm = 1, visible = 0,
    points = copy(points or {}), items = 0}
end
local function env_chunk(env)
  local rows = {string.format("<PARMENV 0 %.17g %.17g 0", env.lo, env.hi),
    "ACT " .. env.active .. " -1", "VIS " .. env.visible .. " 1 1", "ARM " .. env.arm}
  for _, p in ipairs(env.points) do
    rows[#rows + 1] = string.format("PT %.17g %.17g %d", p.time, p.value, p.shape)
  end
  rows[#rows + 1] = ">"
  return table.concat(rows, "\n")
end
local function set_chunk(env, chunk)
  env.active = tonumber(chunk:match("\nACT (%d+)"))
  env.arm = tonumber(chunk:match("\nARM (%d+)"))
  env.visible = tonumber(chunk:match("\nVIS (%d+)"))
  env.points = {}
  for time, value, shape in chunk:gmatch("\nPT ([^ ]+) ([^ ]+) (%d+)") do
    env.points[#env.points + 1] = {time = tonumber(time), value = tonumber(value), shape = tonumber(shape)}
  end
end

local function run(options)
  options = options or {}
  local state = {clock = 1000, position = 77, cursor = 77, play = 0, override = -1,
    repeat_mode = 1, time_start = 7, time_end = 9, loop_start = 10, loop_end = 12,
    view_start = 15, view_end = 200, queue = {}, messages = {}, report = "", played = {},
    target_writes = 0, duration_writes = {}, undo_count = 0, insert_count = 0,
    env = options.env and copy(options.env), controls = {
      [0] = -3.75, [1] = -27.5, [2] = -67, [4] = 0, [5] = 0,
      [6] = 0, [20] = 900, [22] = 15, [23] = 1,
    }}
  local original_env = state.env and env_chunk(state.env)
  local names = {[0] = "Input Trim [dB]", [1] = "Target LUFS", [2] = "Gate Threshold [dBFS]",
    [4] = "Learn Input Trim", [5] = "HPF", [6] = "Learn Room Tone",
    [20] = "Med Dyn Time [ms]", [22] = "Learn Duration [s]", [23] = "Lookahead"}
  local ranges = {[0] = {-20, 20}, [1] = {-46, 0}, [2] = {-80, 0},
    [4] = {0, 1}, [5] = {0, 1}, [6] = {0, 1}, [20] = {100, 1000},
    [22] = {5, 60}, [23] = {0, 2}}
  local regions = copy(options.regions or {
    {name = "Reference", start = 0, finish = 4},
    {name = "00 Opening Credits", start = 5, finish = 14.6},
    {name = "01 Chapter 1", start = 20, finish = 120},
    {name = "02 Chapter Two", start = 125, finish = 225},
  })
  local schedules = options.schedules or {[20] = {after = 42, trim = 6}, [125] = {after = 35, trim = -2}}
  local exit_callback
  local function snapshot() return state.env and copy(state.env) end
  reaper = {
    EnumProjects = function() return "project" end,
    ValidatePtr = function() return true end,
    ValidatePtr2 = function() return true end,
    GetPlayState = function() return state.play end,
    GetPlayStateEx = function() return state.play end,
    Master_GetPlayRate = function() return 1 end,
    CountSelectedTracks2 = function() return 1 end,
    GetSelectedTrack2 = function() return "track" end,
    TrackFX_GetCount = function() return 1 end,
    TrackFX_GetFXName = function() return true, "JS: TriLeveler Pro" end,
    TrackFX_GetFXGUID = function() return "fx-guid" end,
    TrackFX_GetEnabled = function() return true end,
    TrackFX_GetOffline = function() return false end,
    GetMediaTrackInfo_Value = function(_, key) return key == "I_FXEN" and 1 or 0 end,
    TrackFX_GetNumParams = function() return 24 end,
    TrackFX_GetParamName = function(_, _, index) return true, names[index] or "unused" end,
    TrackFX_GetParam = function(_, _, index)
      local range = ranges[index] or {0, 1}
      return state.controls[index] or 0, range[1], range[2]
    end,
    TrackFX_SetParamNormalized = function(_, _, index, value)
      local range = assert(ranges[index])
      state.controls[index] = range[1] + value * (range[2] - range[1])
      if index == 1 then state.target_writes = state.target_writes + 1 end
      if index == 22 then state.duration_writes[#state.duration_writes + 1] = state.controls[index] end
      return true
    end,
    TrackFX_GetNamedConfigParm = function() return false, "" end,
    GetFXEnvelope = function(_, _, index, create)
      if index == 1 and options.target_envelope then
        state.target_env = state.target_env or make_env(true)
        return state.target_env
      end
      if index ~= 0 then return nil end
      if not state.env and create then state.env = make_env(options.normalised) end
      if state.env and create then state.env.active = 1 end
      return state.env
    end,
    GetEnvelopeStateChunk = function(env) return true, env_chunk(env) end,
    SetEnvelopeStateChunk = function(env, chunk) set_chunk(env, chunk); return true end,
    CountEnvelopePoints = function(env) return #env.points end,
    CountAutomationItems = function(env) return env.items end,
    EnumProjectMarkers3 = function(_, index)
      local row = regions[index + 1]
      if not row then return 0 end
      return 1, true, row.start, row.finish, row.name, index
    end,
    GetSetProjectInfo = function() return 48000 end,
    GetAudioDeviceInfo = function() return true, "48000" end,
    GetGlobalAutomationOverride = function() return state.override end,
    SetGlobalAutomationOverride = function(value) state.override = value end,
    GetSetRepeatEx = function(_, value)
      if value >= 0 then state.repeat_mode = value end
      return state.repeat_mode
    end,
    GetCursorPositionEx = function() return state.cursor end,
    SetEditCurPos2 = function(_, value) state.cursor = value; state.position = value end,
    GetSet_LoopTimeRange2 = function(_, set, loop, a, b)
      local first, last = loop and "loop_start" or "time_start", loop and "loop_end" or "time_end"
      if set then state[first], state[last] = a, b end
      return state[first], state[last]
    end,
    GetSet_ArrangeView2 = function(_, set, _, _, a, b)
      if set then state.view_start, state.view_end = a, b end
      return state.view_start, state.view_end
    end,
    GetInputOutputLatency = function() return 512, 512 end,
    time_precise = function() return state.clock end,
    GetExtState = function() return "" end,
    SetExtState = function() end, DeleteExtState = function() end,
    atexit = function(fn) exit_callback = fn end,
    OnPlayButtonEx = function()
      state.play = 1; state.pass_start = state.cursor
      state.played[#state.played + 1] = state.cursor
      near(state.controls[22], 30, "native Learn Duration when playback starts")
      near(state.controls[1], -27.5, "current target when playback starts")
    end,
    OnStopButtonEx = function() state.play = 0 end,
    GetPlayPosition2Ex = function() return state.position end,
    defer = function(fn) state.queue[#state.queue + 1] = fn end,
    Undo_BeginBlock2 = function() state.undo_snapshot = snapshot() end,
    Undo_EndBlock2 = function() state.undo_count = state.undo_count + 1 end,
    Undo_DoUndo2 = function() state.env = state.undo_snapshot; state.rolled_back = true end,
    GetEnvelopeScalingMode = function() return 0 end,
    Envelope_Evaluate = function(env, time) return 1, evaluate(env, time) end,
    GetEnvelopePointByTime = function(env, time)
      local result = -1
      for index, point in ipairs(env.points) do if point.time <= time then result = index - 1 end end
      return result
    end,
    GetEnvelopePoint = function(env, index)
      local p = env.points[index + 1]
      if not p then return false end
      return true, p.time, p.value, p.shape, 0, false
    end,
    DeleteEnvelopePointEx = function(env, _, index) table.remove(env.points, index + 1); return true end,
    InsertEnvelopePoint = function(env, time, value, shape)
      state.insert_count = state.insert_count + 1
      if options.fail_insert == state.insert_count then return false end
      env.points[#env.points + 1] = {time = time, value = value, shape = shape}
      return true
    end,
    Envelope_SortPoints = function(env) env.points = sorted_points(env); return true end,
    TrackList_AdjustWindows = function() end, UpdateArrange = function() end,
    ShowConsoleMsg = function(message) state.report = state.report .. message end,
    MB = function(message) state.messages[#state.messages + 1] = message end,
  }
  gfx = options.close_window_at and {
    init = function() end, quit = function() end,
    getchar = function() return state.clock - 1000 >= options.close_window_at and -1 or 0 end,
    set = function() end, rect = function() end, setfont = function() end,
    drawstr = function() end, update = function() end, w = 590, h = 180,
  } or nil
  dofile(script)
  local callbacks = 0
  while #state.queue > 0 do
    callbacks = callbacks + 1
    assert(callbacks < 10000, "Controller did not finish")
    state.clock = state.clock + 0.25
    if state.play == 1 then
      state.position = state.position + 0.25
      local schedule = schedules[state.pass_start] or {after = 90}
      if state.controls[4] > 0.5 and state.position - state.pass_start >= schedule.after then
        if schedule.trim then state.controls[0] = schedule.trim end
        state.controls[2] = -55 -- Native Learn may also change Gate Threshold.
        state.controls[4] = 0
      end
      if options.cancel_at and state.clock - 1000 >= options.cancel_at then state.play = 0 end
      if options.change_target_at and state.clock - 1000 >= options.change_target_at then state.controls[1] = -29 end
    end
    local callback = table.remove(state.queue, 1)
    callback()
  end
  if exit_callback then exit_callback() end
  state.original_env = original_env
  return state
end

local function restored(state)
  near(state.controls[0], -3.75, "original trim restored")
  near(state.controls[2], -67, "original gate restored")
  near(state.controls[22], 15, "original Learn Duration restored")
  near(state.controls[4], 0, "Learn cancelled")
  equal(state.override, -1); equal(state.repeat_mode, 1); equal(state.play, 0)
  equal(state.cursor, 77); equal(state.time_start, 7); equal(state.time_end, 9)
  equal(state.loop_start, 10); equal(state.loop_end, 12)
  equal(state.view_start, 15); equal(state.view_end, 200)
  equal(state.target_writes, 0, "script never writes Target LUFS")
end

test("actual learner orchestration, speech pauses, inheritance and flat chapters", function()
  local s = run()
  equal(#s.played, 2); equal(s.played[1], 20); equal(s.played[2], 125)
  near(evaluate(s.env, 6), 6); near(evaluate(s.env, 14), 6)
  near(evaluate(s.env, 20), 6); near(evaluate(s.env, 100), 6)
  near(evaluate(s.env, 150), -2); near(evaluate(s.env, 224), -2)
  near(evaluate(s.env, 0), -3.75); near(evaluate(s.env, 16), -3.75)
  near(evaluate(s.env, 122), -3.75); near(evaluate(s.env, 226), -3.75)
  assert(s.report:find("42.0 seconds", 1, true)); assert(s.report:find("copied from 01 Chapter 1", 1, true))
  equal(s.undo_count, 1); restored(s)
end)
test("normalised FX envelope values are converted correctly", function()
  local s = run({normalised = true})
  near(evaluate(s.env, 100), 0.65); near(evaluate(s.env, 150), 0.45)
  restored(s)
end)
test("outside points and skipped regions are preserved", function()
  local original = make_env(false, {
    {time = 0, value = -3.75, shape = 0}, {time = 4, value = -3, shape = 0},
    {time = 16, value = -2, shape = 0}, {time = 124, value = -1, shape = 0},
    {time = 250, value = 2, shape = 0},
  })
  local s = run({env = original, regions = {
    {name = "00 Opening Credits", start = 5, finish = 14.6},
    {name = "01 Chapter One", start = 20, finish = 120},
    {name = "02 Chapter Two", start = 125, finish = 225},
    {name = "03 Chapter Three", start = 230, finish = 330},
  }})
  assert(s.report:find("03 Chapter Three: unchanged: Learn timed out", 1, true))
  for _, original_point in ipairs(original.points) do
    local found = false
    for _, p in ipairs(s.env.points) do
      if p.time == original_point.time then
        near(p.value, original_point.value); equal(p.shape, original_point.shape); found = true
      end
    end
    assert(found, "Lost an outside envelope point")
  end
  near(evaluate(s.env, 240), evaluate(original, 240)); restored(s)
end)
test("adjacent regions have deterministic step boundaries", function()
  local s = run({regions = {
    {name = "00 Opening Credits", start = 5, finish = 20},
    {name = "01 Chapter One", start = 20, finish = 125},
    {name = "02 Chapter Two", start = 125, finish = 225},
  }})
  near(evaluate(s.env, 124.99), 6); near(evaluate(s.env, 125), -2)
  local seen = {}
  for _, p in ipairs(s.env.points) do assert(not seen[p.time], "Duplicate-time point"); seen[p.time] = true end
end)
test("Stop cancels the entire batch after a previous successful pass", function()
  local original = make_env(false, {{time = 0, value = -3.75, shape = 0}})
  local s = run({env = original, cancel_at = 50})
  equal(env_chunk(s.env), s.original_env); equal(s.undo_count, 0)
  assert(s.report:find("cancelled", 1, true)); restored(s)
end)
test("closing progress cancels and restores the batch", function()
  local original = make_env(false, {{time = 0, value = -3.75, shape = 0}})
  local s = run({env = original, close_window_at = 50})
  equal(env_chunk(s.env), s.original_env); equal(s.undo_count, 0); restored(s)
end)
test("zero correction is still a successful Learn", function()
  local s = run({schedules = {[20] = {after = 42, trim = -3.75}, [125] = {after = 35, trim = -2}}})
  assert(s.report:find("01 Chapter 1: -3.75 dB", 1, true)); equal(s.undo_count, 1)
end)
test("chapter 01 timeout leaves Opening Credits unchanged", function()
  local s = run({schedules = {[125] = {after = 35, trim = -2}}})
  near(evaluate(s.env, 6), -3.75); near(evaluate(s.env, 100), -3.75)
  near(evaluate(s.env, 150), -2); restored(s)
end)
test("all timeouts create no new envelope", function()
  local s = run({schedules = {}})
  equal(s.env, nil); equal(s.undo_count, 0); restored(s)
end)
test("target automation blocks the run before mutation", function()
  local s = run({target_envelope = true})
  equal(#s.played, 0); equal(#s.duration_writes, 0)
  assert(s.messages[1]:find("Disable automation", 1, true))
end)
test("automation items block the run before mutation", function()
  local env = make_env(false); env.items = 1
  local s = run({env = env})
  equal(#s.played, 0); equal(#s.duration_writes, 0)
  assert(s.messages[1]:find("automation items", 1, true))
end)
test("user changing Target cancels without overwriting their new target", function()
  local s = run({change_target_at = 10})
  equal(s.env, nil); near(s.controls[1], -29); restored(s)
end)
test("partial envelope write failure rolls back the entire automation write", function()
  local original = make_env(false, {{time = 0, value = -3.75, shape = 0}})
  local s = run({env = original, fail_insert = 3})
  equal(s.rolled_back, true); equal(env_chunk(s.env), s.original_env); restored(s)
end)
test("unexpected early Learn cancellation is not accepted as a result", function()
  local s = run({schedules = {[20] = {after = 10, trim = 6}}})
  equal(s.env, nil); equal(s.undo_count, 0); restored(s)
end)

reaper = nil
print(string.format("%d tests passed. Native JSFX/audio acceptance still requires REAPER.", passed))
