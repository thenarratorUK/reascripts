-- @description Check Region Silence from Renders
-- @version 1.2
-- @author David Winter
-- @about
--   Scan existing region renders beside the saved project, starting with
--   00 Opening Credits and skipping names starting with 999.
--   The renders should be current post-FX master mixes.
--   Requires FFmpeg on macOS or Linux. Edit the settings below as needed.

local SILENCE_THRESHOLD_DB = -55
local MINIMUM_PAUSE_SECONDS = 1.5  -- Interior pauses only.
local HEAD_MIN, HEAD_MAX = 0.5, 0.8
local TAIL_MIN, TAIL_MAX = 2.7, 3.3
local PAUSE_MIN, PAUSE_MAX = 2.05, 2.45
local FFMPEG_PATH = ""  -- Leave blank to try Homebrew locations and PATH.

local TITLE = "Check Region Silence from Renders"
local OPENING_NAME = "00 Opening Credits"
local IGNORE_PREFIX = "999"
local WARNING_PREFIX = "Silence QC | "
local DETECTION_MIN = 0.001  -- Display sub-millisecond heads/tails as zero.
local TIMESTAMP_EPSILON = 0.000001
local LENGTH_TOLERANCE = 0.025  -- Allow minor encoder padding and rounding.
local FORMAT_RANK = { wav = 1, wave = 1, aif = 2, aiff = 2, flac = 2, mp3 = 3, m4a = 3 }

local function message(text)
  reaper.ShowMessageBox(text, TITLE, 0)
end

local function normalize(name)
  return name:lower():gsub("[%p%c]+", " "):gsub("%s+", " "):match("^%s*(.-)%s*$")
end

local function collect_regions(project)
  local regions, existing = {}, {}
  local opening
  local total = reaper.CountProjectMarkers(project)
  for i = 0, total - 1 do
    local found, is_region, start_time, end_time, name = reaper.EnumProjectMarkers3(project, i)
    if found > 0 and is_region and end_time > start_time then
      local region = { name = name, start = start_time, finish = end_time }
      if name:sub(1, #WARNING_PREFIX) == WARNING_PREFIX then
        existing[name] = existing[name] or {}
        table.insert(existing[name], region)
      elseif name:sub(1, #IGNORE_PREFIX) ~= IGNORE_PREFIX then
        regions[#regions + 1] = region
        if name == OPENING_NAME then
          if opening then return nil, "More than one region is named " .. OPENING_NAME .. "." end
          opening = start_time
        end
      end
    end
  end
  if not opening then return nil, "Could not find the region " .. OPENING_NAME .. "." end

  local targets = {}
  for _, region in ipairs(regions) do
    if region.start >= opening then targets[#targets + 1] = region end
  end
  table.sort(targets, function(a, b)
    if a.start ~= b.start then return a.start < b.start end
    if a.finish ~= b.finish then return a.finish < b.finish end
    return a.name < b.name
  end)
  return targets, existing
end

local function same_regions(before, after)
  if not after or #before ~= #after then return false end
  for i, region in ipairs(before) do
    local current = after[i]
    if region.name ~= current.name or region.start ~= current.start or region.finish ~= current.finish then
      return false
    end
  end
  return true
end

local function match_renders(regions, directory, project_name)
  local files = {}
  -- Index -1 refreshes REAPER's directory cache before a new scan.
  reaper.EnumerateFiles(directory, -1)
  local i = 0
  while true do
    local filename = reaper.EnumerateFiles(directory, i)
    if not filename then break end
    local stem, extension = filename:lower():match("^(.+)%.(%w+)$")
    local format_rank = FORMAT_RANK[extension]
    if format_rank and filename:sub(1, #IGNORE_PREFIX) ~= IGNORE_PREFIX then
      files[#files + 1] = { name = filename, stem = stem, key = normalize(stem), rank = format_rank }
    end
    i = i + 1
  end

  local project_key = normalize(project_name)
  local uses = {}
  for _, region in ipairs(regions) do
    local key = normalize(region.name)
    local best_rank, tied = math.huge, false
    if key ~= "" then
      for _, file in ipairs(files) do
        local rank
        if file.stem == region.name:lower() then
          rank = file.rank
        elseif file.key == key then
          rank = 10 + file.rank
        elseif file.key == project_key .. " " .. key or file.key == key .. " " .. project_key then
          rank = 20 + file.rank
        end
        if rank and rank < best_rank then
          region.file, best_rank, tied = file.name, rank, false
        elseif rank == best_rank then
          tied = true
        end
      end
    end
    if tied then
      region.file, region.skip = nil, "more than one matching render"
    elseif region.file then
      uses[region.file] = (uses[region.file] or 0) + 1
    else
      region.skip = "no matching render"
    end
  end
  for _, region in ipairs(regions) do
    if region.file and uses[region.file] > 1 then
      region.skip = "the same render matches more than one region"
    end
  end
  return #files > 0
end

local function shell_quote(value)
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function find_ffmpeg()
  local candidates = { FFMPEG_PATH }
  if FFMPEG_PATH == "" then
    candidates = { "/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "ffmpeg" }
  end
  for _, candidate in ipairs(candidates) do
    if os.execute(shell_quote(candidate) .. " -version >/dev/null 2>&1") then return candidate end
  end
end

local function scan_audio(ffmpeg, path)
  -- Reset timestamps to decoded sample time. Keep the native channel count;
  -- FFmpeg combines the channels for its silence decision.
  local filter = string.format(
    "asettb=1/sr,asetpts=N,aformat=sample_fmts=flt,silencedetect=noise=%.6fdB:d=%.6f",
    SILENCE_THRESHOLD_DB, DETECTION_MIN)
  local command = shell_quote(ffmpeg)
    .. " -nostdin -hide_banner -nostats -v info -xerror -progress pipe:1 -i " .. shell_quote(path)
    .. " -map 0:a:0 -af " .. shell_quote(filter) .. " -f null - 2>&1"
  local pipe = io.popen(command, "r")
  if not pipe then return nil, "could not start FFmpeg" end

  local runs, start_time, microseconds, finished = {}, nil, nil, false
  for line in pipe:lines() do
    local event = line:match("^%[Parsed_silencedetect_%d+ @ [^%]]+%] (.+)$")
    if event then
      local start = tonumber(event:match("^silence_start:%s*(%S+)"))
      local finish, duration = event:match("^silence_end:%s*(%S+)%s*|%s*silence_duration:%s*(%S+)")
      if start then
        start_time = start
      elseif finish and start_time then
        runs[#runs + 1] = { start = start_time, finish = tonumber(finish), duration = tonumber(duration) }
        start_time = nil
      end
    else
      microseconds = tonumber(line:match("^out_time_us=(%d+)$")) or microseconds
      if line == "progress=end" then finished = true end
    end
  end
  if not pipe:close() or not finished or not microseconds or microseconds <= 0 or start_time then
    return nil, "FFmpeg could not decode or measure the complete audio"
  end
  return { duration = microseconds / 1000000, runs = runs }
end

local function collect_warnings(region, audio, warnings)
  local function add(label, first, last, duration)
    warnings[#warnings + 1] = {
      name = string.format("%s%s (%.3f s)", WARNING_PREFIX, label, duration),
      start = first, finish = last,
    }
  end

  local function check(kind, duration, low, high, first, last)
    if duration < low then
      add("Short " .. kind, first, last, duration)
    elseif duration > high then
      add("Long " .. kind, first, last, duration)
    end
  end

  local first_run = audio.runs[1]
  local last_run = audio.runs[#audio.runs]
  local has_head = first_run and first_run.start == 0
  local has_tail = last_run and math.abs(last_run.finish - audio.duration) <= TIMESTAMP_EPSILON
  if has_head and has_tail and first_run == last_run then
    add("Silent region", region.start, region.finish, audio.duration)
    return
  end

  local head = has_head and first_run.duration or 0
  local tail = has_tail and last_run.duration or 0
  -- Give even an absent head or tail a visible region at the boundary.
  check("head", head, HEAD_MIN, HEAD_MAX, region.start,
    math.min(region.finish, region.start + math.max(head, DETECTION_MIN)))
  check("tail", tail, TAIL_MIN, TAIL_MAX,
    math.max(region.start, region.finish - math.max(tail, DETECTION_MIN)), region.finish)

  for i = has_head and 2 or 1, #audio.runs - (has_tail and 1 or 0) do
    local run = audio.runs[i]
    if run.duration >= MINIMUM_PAUSE_SECONDS then
      check("pause", run.duration, PAUSE_MIN, PAUSE_MAX, region.start + run.start,
        math.min(region.finish, region.start + run.finish))
    end
  end
end

local function write_warnings(project, warnings, existing)
  local pending = {}
  for _, warning in ipairs(warnings) do
    local same_name = existing[warning.name] or {}
    local duplicate = false
    for _, previous in ipairs(same_name) do
      if math.abs(previous.start - warning.start) <= DETECTION_MIN
        and math.abs(previous.finish - warning.finish) <= DETECTION_MIN then
        duplicate = true
        break
      end
    end
    if not duplicate then
      pending[#pending + 1] = warning
      same_name[#same_name + 1] = warning
      existing[warning.name] = same_name
    end
  end
  if #pending == 0 then return 0 end

  local added = {}
  local color = reaper.ColorToNative(235, 128, 48) | 0x1000000
  reaper.Undo_BeginBlock2(project)
  for _, warning in ipairs(pending) do
    local id = reaper.AddProjectMarker2(project, true, warning.start, warning.finish, warning.name, -1, color)
    if id < 0 then
      for _, added_id in ipairs(added) do reaper.DeleteProjectMarker(project, added_id, true) end
      reaper.Undo_EndBlock2(project, TITLE, 0)
      reaper.UpdateArrange()
      return nil
    end
    added[#added + 1] = id
  end
  reaper.Undo_EndBlock2(project, TITLE, 8) -- Region/marker state.
  reaper.UpdateArrange()
  return #added
end

local function main()
  if package.config:sub(1, 1) ~= "/" then
    message("This script requires FFmpeg on macOS or Linux.")
    return
  end
  local project, project_path = reaper.EnumProjects(-1, "")
  local parent, project_name = project_path:match("^(.+/)([^/]+)%.[Rr][Pp][Pp]$")
  if not parent then message("Save the project first so its Renders folder can be found."); return end

  local regions, region_error = collect_regions(project)
  if not regions then message(region_error); return end
  local directory = parent .. "Renders/"
  if not match_renders(regions, directory, project_name) then
    message("No supported audio renders found in:\n" .. directory)
    return
  end
  local ffmpeg = find_ffmpeg()
  if not ffmpeg then message("FFmpeg could not be found. Set FFMPEG_PATH at the top of the script."); return end

  local function run_scan()
    -- The console can open before this callback. Check the target again
    -- before scanning and writing in one foreground pass.
    local current_project, current_path = reaper.EnumProjects(-1, "")
    if current_project ~= project or current_path ~= project_path then
      message("The active project or its file path changed before the scan. Run the script again.")
      return
    end
    local current_regions, existing = collect_regions(project)
    if not same_regions(regions, current_regions) then
      message("The regions being scanned changed. Run the script again.")
      return
    end

    local warnings, skipped = {}, {}
    local scanned = 0
    for _, region in ipairs(regions) do
      local reason = region.skip
      if not reason then
        local audio
        audio, reason = scan_audio(ffmpeg, directory .. region.file)
        if audio then
          local length = region.finish - region.start
          if math.abs(audio.duration - length) > LENGTH_TOLERANCE then
            reason = string.format("render is %.3f s; region is %.3f s", audio.duration, length)
          else
            collect_warnings(region, audio, warnings)
            scanned = scanned + 1
          end
        end
      end
      if reason then skipped[#skipped + 1] = region.name .. " — " .. reason end
    end

    local added = write_warnings(project, warnings, existing)
    if not added then message("Could not add the warning regions."); return end
    local summary = string.format("Scanned %d of %d regions. Added %d warning regions.", scanned, #regions, added)
    reaper.ShowConsoleMsg(summary .. "\n")
    if #warnings > added then
      summary = summary .. string.format("\n%d matching warnings were already present.", #warnings - added)
    end
    if #skipped > 0 then
      if #skipped <= 8 then
        summary = summary .. "\n\nSkipped:\n" .. table.concat(skipped, "\n")
      else
        reaper.ShowConsoleMsg(TITLE .. " — skipped regions\n" .. table.concat(skipped, "\n") .. "\n")
        summary = summary .. "\nSee the ReaScript console for the skipped regions."
      end
    end
    message(summary)
  end
  reaper.ShowConsoleMsg(string.format("%s\nChecking renders for %d regions. REAPER is busy until the results appear.\n",
    TITLE, #regions))
  reaper.defer(run_scan)
end

main()
