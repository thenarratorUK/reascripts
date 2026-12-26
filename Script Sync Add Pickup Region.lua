-- @description Script Sync: Add Pickup Region and Focus Track
-- @version 1.13
-- @author David Winter
-- @about Handles pickup-region, project-tab activation, click-to-focus, and original-source-time requests from Script Sync.

local SECTION = "ScriptSyncPickup"
local GLOBAL_SECTION = "ScriptSyncBridge"
local RENAME_SECTION = "ScriptSyncPickupRename"
local NUMBER_SECTION = "ScriptSyncPickupNumbers"
local GLOBAL_REQUEST = reaper.GetExtState(GLOBAL_SECTION, "mode") == "phone_region"
local REQUEST_KEYS = { "mode", "request_id", "name", "start", "end", "color", "position", "project_file", "chapter_name", "chapter_start", "chapter_end" }
local DEFAULT_COLOR = "990000"
local DUPLICATE_TOLERANCE_SECONDS = 0.02
local ITEM_EDGE_TOLERANCE_SECONDS = 0.000001
local VERTICAL_SCROLL_SELECTED_TRACKS = 40913

local function getExtStateValue(key)
  if GLOBAL_REQUEST then
    return reaper.GetExtState(GLOBAL_SECTION, key) or ""
  end
  local ok, value = reaper.GetProjExtState(0, SECTION, key)
  if ok == 0 then
    return ""
  end
  return value or ""
end

local function setExtStateValue(key, value)
  reaper.SetProjExtState(0, SECTION, key, tostring(value or ""))
end

local function clearRequest()
  for _, key in ipairs(REQUEST_KEYS) do
    if GLOBAL_REQUEST then
      reaper.DeleteExtState(GLOBAL_SECTION, key, false)
    else
      setExtStateValue(key, "")
    end
  end
end

local function trim(value)
  return (value or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function normaliseTrackName(value)
  return trim(value):lower():gsub("%s+", " ")
end

local function getTrackName(track)
  local _, name = reaper.GetTrackName(track)
  return name or ""
end

local function isRoomToneTrack(track)
  return normaliseTrackName(getTrackName(track)) == "room tone"
end

local function audioItemContainsPosition(item, position)
  local itemStart = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
  local itemLength = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
  local itemEnd = itemStart + itemLength
  if position < itemStart - ITEM_EDGE_TOLERANCE_SECONDS
    or position >= itemEnd - ITEM_EDGE_TOLERANCE_SECONDS
  then
    return false
  end

  local take = reaper.GetActiveTake(item)
  if not take or reaper.TakeIsMIDI(take) then
    return false
  end
  return reaper.GetMediaItemTake_Source(take) ~= nil
end

local function tracksWithAudioAtPosition(position)
  local tracksByNumber = {}
  for itemIndex = 0, reaper.CountMediaItems(0) - 1 do
    local item = reaper.GetMediaItem(0, itemIndex)
    if item and audioItemContainsPosition(item, position) then
      local track = reaper.GetMediaItem_Track(item)
      if track and not isRoomToneTrack(track) then
        local trackNumber = math.floor(reaper.GetMediaTrackInfo_Value(track, "IP_TRACKNUMBER") + 0.5)
        tracksByNumber[trackNumber] = track
      end
    end
  end

  local records = {}
  for trackNumber, track in pairs(tracksByNumber) do
    records[#records + 1] = {
      number = trackNumber,
      track = track,
      name = getTrackName(track),
    }
  end
  table.sort(records, function(left, right)
    return left.number < right.number
  end)
  return records
end

local function chooseFocusTrack(records)
  if #records == 0 then
    return nil, "none"
  end
  if #records == 1 then
    return records[1], "single"
  end
  for index = 2, #records do
    if records[index].number ~= records[index - 1].number + 1 then
      return nil, "separated"
    end
  end
  return records[1], "contiguous"
end

local function scrollTrackIntoView(record)
  local selected = {}
  local trackCount = reaper.CountTracks(0)
  reaper.PreventUIRefresh(1)
  for trackIndex = 0, trackCount - 1 do
    local track = reaper.GetTrack(0, trackIndex)
    selected[trackIndex + 1] = reaper.IsTrackSelected(track)
    reaper.SetTrackSelected(track, false)
  end

  reaper.SetTrackSelected(record.track, true)
  reaper.Main_OnCommand(VERTICAL_SCROLL_SELECTED_TRACKS, 0)

  for trackIndex = 0, trackCount - 1 do
    reaper.SetTrackSelected(reaper.GetTrack(0, trackIndex), selected[trackIndex + 1])
  end
  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
end

local function hexToNativeColor(hex)
  if not hex or hex == "" then
    return 0
  end
  hex = hex:gsub("#", "")
  if #hex < 6 then
    return 0
  end
  local r = tonumber(hex:sub(1, 2), 16)
  local g = tonumber(hex:sub(3, 4), 16)
  local b = tonumber(hex:sub(5, 6), 16)
  if not (r and g and b) then
    return 0
  end
  return reaper.ColorToNative(r, g, b)
end

local function regionAlreadyExists(name, startPos, endPos)
  local index = 0
  while true do
    local ok, isRegion, existingStart, existingEnd, existingName = reaper.EnumProjectMarkers(index)
    if ok == 0 then
      break
    end
    if isRegion
      and existingName == name
      and math.abs(existingStart - startPos) <= DUPLICATE_TOLERANCE_SECONDS
      and math.abs(existingEnd - endPos) <= DUPLICATE_TOLERANCE_SECONDS
    then
      return true
    end
    index = index + 1
  end
  return false
end

local function showError(message)
  reaper.ShowConsoleMsg("Script Sync: " .. message .. "\n")
end

local function projectPathKey(path)
  local value = tostring(path or ""):gsub("\\", "/"):gsub("/+", "/")
  if reaper.GetOS():match("^Win") then
    value = value:lower()
  end
  return value
end

local function findRequestedProject(path)
  local expected = projectPathKey(path)
  if expected == "" then
    return nil, "missing-project-file"
  end
  local matches = {}
  local index = 0
  while true do
    local project, filename = reaper.EnumProjects(index, "")
    if not project then break end
    if projectPathKey(filename) == expected then
      matches[#matches + 1] = project
    end
    index = index + 1
  end
  if #matches == 0 then return nil, "project-not-open" end
  if #matches > 1 then return nil, "ambiguous-project" end
  return matches[1]
end

local function selectRequestedProject(path)
  local project, reason = findRequestedProject(path)
  if not project then return false, reason end
  local active = reaper.EnumProjects(-1, "")
  if active ~= project then
    reaper.SelectProjectInstance(project)
  end
  if reaper.EnumProjects(-1, "") ~= project then
    return false, "activation-failed"
  end
  return true, "project-active"
end

local function activateProjectRequest()
  local requestId = reaper.GetExtState(GLOBAL_SECTION, "request_id")
  local path = reaper.GetExtState(GLOBAL_SECTION, "project_file")
  for _, key in ipairs({ "mode", "request_id", "project_file" }) do
    reaper.DeleteExtState(GLOBAL_SECTION, key, false)
  end
  local _, result = selectRequestedProject(path)
  reaper.SetExtState(GLOBAL_SECTION, "result", requestId .. "|" .. result, false)
  -- Activating a tab must not add an undo point or start its transport.
  reaper.defer(function() end)
end

local function renamePickupRegion(payload)
  reaper.DeleteExtState(RENAME_SECTION, "request", false)
  local fields = {}
  for value in (payload .. "\t"):gmatch("(.-)\t") do fields[#fields + 1] = value end
  local requestId, path, previousName, newName = table.unpack(fields, 1, 4)
  local function reply(code)
    reaper.SetExtState(RENAME_SECTION, "result", requestId .. "|" .. code, false)
  end
  if #fields ~= 7 or not previousName:match("^#") or not newName:match("^#") then
    reply("invalid-request")
    return
  end
  local project, reason = findRequestedProject(path)
  if not project then reply(reason); return end
  if reaper.GetPlayStateEx(project) & 4 ~= 0 then reply("recording"); return end

  local function reference(name) return name:match("%[#(%d+)%]$") end
  local oldReference = reference(previousName)
  if oldReference and reference(newName) ~= oldReference then reply("invalid-request"); return end
  local savedIndex, savedStart, savedEnd = tonumber(fields[5]), tonumber(fields[6]), tonumber(fields[7])
  local matched
  local index = 0
  while true do
    local ok, isRegion, startPos, endPos, name, id, color = reaper.EnumProjectMarkers3(project, index)
    if ok == 0 then break end
    local sameBounds = savedStart and savedEnd and math.abs(startPos - savedStart) <= DUPLICATE_TOLERANCE_SECONDS
      and math.abs(endPos - savedEnd) <= DUPLICATE_TOLERANCE_SECONDS
    local matches = oldReference and reference(name) == oldReference
      or not oldReference and (name == previousName or name == newName)
        and (savedIndex and id == savedIndex or not savedIndex and sameBounds)
    if isRegion and name:match("^#") and matches then
      if matched then reply("region-not-found"); return end
      matched = {id = id, startPos = startPos, endPos = endPos, name = name, color = color}
    end
    index = index + 1
  end
  if not matched then reply("region-not-found"); return end
  if matched.name == newName then reply("renamed"); return end

  reaper.Undo_BeginBlock2(project)
  local updated = reaper.SetProjectMarker3(project, matched.id, true, matched.startPos, matched.endPos, newName, matched.color)
  reaper.Undo_EndBlock2(project, "Edit Script Sync pickup wording", -1)
  if updated then reaper.UpdateTimeline() end
  reply(updated and "renamed" or "region-not-found")
end

local function addPickupRegion()
  local requestId = getExtStateValue("request_id")
  local projectFile = getExtStateValue("project_file")
  local chapterName = getExtStateValue("chapter_name")
  local chapterStart = tonumber(getExtStateValue("chapter_start"))
  local chapterEnd = tonumber(getExtStateValue("chapter_end"))
  local name = trim(getExtStateValue("name"):gsub("[\r\n\t]", " "))
  local startPos = tonumber(getExtStateValue("start"))
  local endPos = tonumber(getExtStateValue("end"))
  local colorText = getExtStateValue("color")
  clearRequest()

  if projectFile ~= "" then
    local selected, result = selectRequestedProject(projectFile)
    if not selected then
      reaper.SetExtState(GLOBAL_SECTION, "region_result", requestId .. "|" .. result, false)
      return
    end
    if chapterName == "" or not chapterStart or not chapterEnd
      or not regionAlreadyExists(chapterName, chapterStart, chapterEnd)
    then
      reaper.SetExtState(GLOBAL_SECTION, "region_result", requestId .. "|chapter-region-changed", false)
      return
    end
  end

  if name == "" or not startPos or not endPos then
    showError("Script Sync pickup region request was incomplete.")
    return
  end
  if endPos <= startPos then
    endPos = startPos + 1
  end

  local color = hexToNativeColor(colorText ~= "" and colorText or DEFAULT_COLOR) | 0x1000000
  local alreadyExists = regionAlreadyExists(name, startPos, endPos)
  if not alreadyExists then
    local markerIndex = reaper.AddProjectMarker2(0, true, startPos, endPos, name, -1, color)
    if markerIndex >= 0 then
      reaper.SetProjectMarker(markerIndex, true, startPos, endPos, name, color)
    end
  end
  reaper.UpdateTimeline()
  if projectFile ~= "" then
    local result = regionAlreadyExists(name, startPos, endPos)
      and (alreadyExists and "region-exists" or "region-added") or "region-not-added"
    reaper.SetExtState(GLOBAL_SECTION, "region_result", requestId .. "|" .. result, false)
  end
end

local function addNumberedPickup(payload)
  reaper.DeleteExtState(GLOBAL_SECTION, "numbered_request", false)
  local fields = {}
  for value in (payload .. "\t"):gmatch("(.-)\t") do fields[#fields + 1] = value end
  local requestId, mode, path, name = table.unpack(fields, 1, 4)
  local function reply(code, region)
    local result = requestId .. "|" .. code
    if region then
      result = result .. string.format("|%d|%.9f|%.9f|%s",
        region.index, region.start, region.finish, region.name)
    end
    reaper.SetExtState(GLOBAL_SECTION, "numbered_result", result, false)
  end
  if #fields ~= 10 or (mode ~= "phone" and mode ~= "desktop") then
    reply("invalid-request")
    return
  end
  local label, key = name:match("^(#.-)%s*%[#(%d+)%]$")
  local startPos, endPos = tonumber(fields[5]), tonumber(fields[6])
  if not key or #key < 10 or not startPos or not endPos or startPos < 0 or endPos <= startPos then
    reply("invalid-request")
    return
  end
  local project, reason
  if mode == "phone" then
    local selected
    selected, reason = selectRequestedProject(path)
    if selected then
      project = reaper.EnumProjects(-1, "")
      local chapterStart, chapterEnd = tonumber(fields[9]), tonumber(fields[10])
      if fields[8] == "" or not chapterStart or not chapterEnd
        or not regionAlreadyExists(fields[8], chapterStart, chapterEnd) then
        reply("chapter-region-changed")
        return
      end
    end
  else
    project = reaper.EnumProjects(-1, "")
    if path ~= "" then
      local expected
      expected, reason = findRequestedProject(path)
      if not expected or expected ~= project then
        reply(reason or "wrong-project")
        return
      end
    end
  end
  if not project then reply(reason or "project-not-open"); return end

  local _, savedNumber = reaper.GetProjExtState(project, NUMBER_SECTION, key)
  local _, lastNumber = reaper.GetProjExtState(project, NUMBER_SECTION, "last")
  local last = tonumber(lastNumber) or 0
  local matched
  local index = 0
  while true do
    local ok, isRegion, start, finish, regionName, id = reaper.EnumProjectMarkers3(project, index)
    if ok == 0 then break end
    local tag = isRegion and regionName:match("^#.*%[#(%d+)%]$")
    if tag then
      if #tag < 10 then last = math.max(last, tonumber(tag)) end
      if tag == key or tag == savedNumber then
        if matched then reply("ambiguous-pickup"); return end
        matched = {name = regionName, start = start, finish = finish, index = id}
      end
    end
    index = index + 1
  end
  if matched then reply("region-exists", matched); return end

  local number = tonumber(savedNumber) or (last + 1)
  local numberedName = label:gsub("%s+$", "") .. " [#" .. number .. "]"
  local color = hexToNativeColor(fields[7]) | 0x1000000
  reaper.Undo_BeginBlock2(project)
  local regionIndex = reaper.AddProjectMarker2(project, true, startPos, endPos, numberedName, -1, color)
  if regionIndex >= 0 then
    reaper.SetProjExtState(project, NUMBER_SECTION, key, tostring(number))
    reaper.SetProjExtState(project, NUMBER_SECTION, "last", tostring(math.max(last, number)))
  end
  reaper.Undo_EndBlock2(project, "Add numbered Script Sync pickup", -1)
  if regionIndex < 0 then reply("region-not-added"); return end
  reaper.UpdateTimeline()
  reply("region-added", {name = numberedName, start = startPos, finish = endPos, index = regionIndex})
end

local function focusTrack()
  local position = tonumber(getExtStateValue("position"))
  clearRequest()
  if not position or position < 0 then
    setExtStateValue("result", "invalid-position")
    return
  end

  local record, reason = chooseFocusTrack(tracksWithAudioAtPosition(position))
  if not record then
    setExtStateValue("result", reason)
    return
  end

  scrollTrackIntoView(record)
  local safeName = record.name:gsub("[\r\n\t|]", " ")
  setExtStateValue("result", string.format("moved|%d|%s|%s", record.number, safeName, reason))
end

local function safeResultField(value)
  return tostring(value or ""):gsub("[\r\n\t|]", " ")
end

local function sourceCandidateForItem(item, position)
  if reaper.GetMediaItemInfo_Value(item, "B_MUTE") >= 0.5 then
    return nil
  end

  local take = reaper.GetActiveTake(item)
  if not take or reaper.TakeIsMIDI(take) then
    return nil
  end
  local source = reaper.GetMediaItemTake_Source(take)
  if not source then
    return nil
  end

  local sourcePath = reaper.GetMediaSourceFileName(source, "") or ""
  if sourcePath == "" then
    return nil
  end

  local sectionOffset = 0
  local sourceLength = reaper.GetMediaSourceLength(source)
  local hasSection, sectionStart, sectionLength, sectionReversed = reaper.PCM_Source_GetSectionInfo(source)
  if hasSection then
    if sectionReversed then
      return { unsupported = "reversed-source", path = sourcePath }
    end
    sectionOffset = tonumber(sectionStart) or 0
    if tonumber(sectionLength) and sectionLength > 0 then
      sourceLength = sectionLength
    end
  end

  local itemStart = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
  local takeOffset = reaper.GetMediaItemTakeInfo_Value(take, "D_STARTOFFS")
  local playRate = reaper.GetMediaItemTakeInfo_Value(take, "D_PLAYRATE")
  if not playRate or playRate <= 0 then
    return { unsupported = "invalid-playrate", path = sourcePath }
  end

  local sourceTime = takeOffset + (position - itemStart) * playRate
  local loopsSource = reaper.GetMediaItemInfo_Value(item, "B_LOOPSRC") >= 0.5
  if loopsSource and sourceLength and sourceLength > 0 then
    sourceTime = sourceTime % sourceLength
  end
  sourceTime = sourceTime + sectionOffset

  return { time = sourceTime, path = sourcePath, playRate = playRate }
end

local function sourceCandidatesOnTrack(track, position)
  local candidates = {}
  local unsupported = {}
  for itemIndex = 0, reaper.CountTrackMediaItems(track) - 1 do
    local item = reaper.GetTrackMediaItem(track, itemIndex)
    if item and audioItemContainsPosition(item, position) then
      local candidate = sourceCandidateForItem(item, position)
      if candidate then
        if candidate.unsupported then
          unsupported[#unsupported + 1] = candidate
        else
          local duplicate = false
          for _, existing in ipairs(candidates) do
            if existing.path == candidate.path and math.abs(existing.time - candidate.time) <= 0.01 then
              duplicate = true
              break
            end
          end
          if not duplicate then
            candidates[#candidates + 1] = candidate
          end
        end
      end
    end
  end
  return candidates, unsupported
end

local function reportSourceTime()
  local position = tonumber(getExtStateValue("position"))
  clearRequest()
  if not position or position < 0 then
    setExtStateValue("result", "none|invalid-position|||")
    return
  end

  local record, reason = chooseFocusTrack(tracksWithAudioAtPosition(position))
  if not record then
    local status = reason == "separated" and "ambiguous-tracks" or reason
    setExtStateValue("result", "none|" .. safeResultField(status) .. "|||")
    return
  end

  local candidates, unsupported = sourceCandidatesOnTrack(record.track, position)
  local safeTrackName = safeResultField(record.name)
  if #candidates == 1 and #unsupported == 0 then
    local candidate = candidates[1]
    setExtStateValue(
      "result",
      string.format(
        "mapped|%.9f|%d|%s|%s|%.9f",
        candidate.time,
        record.number,
        safeTrackName,
        safeResultField(candidate.path),
        candidate.playRate
      )
    )
    return
  end
  if #candidates == 0 and #unsupported == 1 then
    setExtStateValue(
      "result",
      string.format(
        "none|%s|%d|%s|%s",
        safeResultField(unsupported[1].unsupported),
        record.number,
        safeTrackName,
        safeResultField(unsupported[1].path)
      )
    )
    return
  end

  setExtStateValue(
    "result",
    string.format(
      "ambiguous|%d|%d|%s|",
      #candidates + #unsupported,
      record.number,
      safeTrackName
    )
  )
end

local function proofingMarker(payload)
  local name = "Proofed up to here"
  reaper.DeleteExtState(GLOBAL_SECTION, "proofing_request", false)
  local fields = {}
  for value in (payload .. "\t"):gmatch("(.-)\t") do fields[#fields + 1] = value end
  local requestId, path, mode = table.unpack(fields, 1, 3)
  local function reply(value)
    reaper.SetExtState(GLOBAL_SECTION, "proofing_result", requestId .. "|" .. value, false)
    -- Reading a marker or rejecting an update must not create an undo point.
    reaper.defer(function() end)
  end
  if mode:sub(1, 8) == "chunked-" then
    local count, length = tonumber(fields[7]), tonumber(fields[8])
    if #fields ~= 8 or not count or count < 1 or count > 128 or count % 1 ~= 0 or not length or length < 1 then
      reply("incomplete-request"); return
    end
    local chunks, prefix = {}, requestId .. "|"
    for index = 1, count do
      local key = "proofing_chapters_" .. index
      local value = reaper.GetExtState(GLOBAL_SECTION, key)
      if value:sub(1, #prefix) == prefix then
        chunks[index] = value:sub(#prefix + 1)
        reaper.DeleteExtState(GLOBAL_SECTION, key, false)
      else
        chunks[index] = ""
      end
    end
    local chapters = table.concat(chunks)
    if #chapters ~= length then reply("incomplete-request"); return end
    fields[7], fields[8] = nil, nil
    for value in (chapters .. "\t"):gmatch("(.-)\t") do fields[#fields + 1] = value end
    if #fields < 8 or #fields % 2 ~= 0 then reply("incomplete-request"); return end
    mode = mode:sub(9)
  end
  local project, reason = findRequestedProject(path)
  if not project then reply(reason); return end
  if mode == "read-active" and reaper.EnumProjects(-1, "") ~= project then
    reply("wrong-project"); return
  end
  local chapterNames = {}
  for index = 7, #fields, 2 do
    local key = trim(fields[index + 1]):lower()
    chapterNames[key] = chapterNames[key] == nil and fields[index] or false
  end
  local chapters, marker = {}, nil
  local index = 0
  while true do
    local ok, isRegion, start, finish, label, id, color = reaper.EnumProjectMarkers3(project, index)
    if ok == 0 then break end
    if isRegion then
      local chapterId = chapterNames[trim(label):lower()]
      if chapterId then
        if chapters[chapterId] == nil then
          chapters[chapterId] = {id = chapterId, start = start, finish = finish}
        else
          chapters[chapterId] = false
        end
      end
    elseif trim(label):lower() == name:lower() then
      if marker then reply("duplicate-marker"); return end
      marker = {position = start, id = id, color = color}
    end
    index = index + 1
  end
  local function chapterAt(position)
    local best
    for _, chapter in pairs(chapters) do
      if chapter and position >= chapter.start - 0.00001 and position <= chapter.finish + 0.00001
        and (not best or chapter.start > best.start) then
        best = chapter
      end
    end
    return best
  end
  local function replyMarker()
    if not marker then reply("empty"); return end
    local chapter = chapterAt(marker.position)
    local localTime = chapter and string.format("%.9f", math.max(0, marker.position - chapter.start)) or ""
    reply(string.format("marker|%.9f|%s|%s", marker.position, chapter and chapter.id or "", localTime))
  end
  if mode == "read" or mode == "read-active" then replyMarker(); return end
  local playState = reaper.GetPlayStateEx(project)
  if (playState & 4) ~= 0 then reply("recording"); return end
  if mode == "resume" then
    if not marker then replyMarker(); return end
    if not chapterAt(marker.position) then reply("chapter-missing"); return end
    if (reaper.GetPlayStateEx(0) & 4) ~= 0 then reply("recording"); return end
    local selected, errorCode = selectRequestedProject(path)
    if not selected then reply(errorCode); return end
    reaper.SetEditCurPos2(project, marker.position, true, true)
    replyMarker()
    return
  end
  local position = tonumber(fields[5])
  if mode == "manual-cursor" then
    position = (playState & 3) ~= 0 and reaper.GetPlayPositionEx(project) or reaper.GetCursorPositionEx(project)
  elseif mode == "manual-local" or mode == "advance-local" then
    local chapter = chapters[fields[4]]
    if not chapter or not position or position < 0 or position > chapter.finish - chapter.start + 0.05 then
      reply("chapter-missing"); return
    end
    position = math.min(chapter.start + position, chapter.finish)
  elseif mode == "advance-raw" then
    if reaper.EnumProjects(-1, "") ~= project then replyMarker(); return end
  else
    reply("invalid-request"); return
  end
  local targetChapter = position and chapterAt(position)
  if not position or position < 0 or position >= math.huge or not targetChapter then
    reply("chapter-missing"); return
  end
  if mode == "advance-raw" and targetChapter.id ~= fields[4] then
    replyMarker(); return
  end
  position = math.max(targetChapter.start, math.min(position, targetChapter.finish))
  if mode:match("^advance") then
    local expected = tonumber(fields[6])
    if (marker and (not expected or math.abs(marker.position - expected) > 0.00001 or position <= marker.position))
      or (not marker and expected) then
      replyMarker(); return
    end
  end
  if marker and math.abs(position - marker.position) < 0.00001 then replyMarker(); return end
  reaper.Undo_BeginBlock2(project)
  local ok
  if marker then
    ok = reaper.SetProjectMarker3(project, marker.id, false, position, 0, name, marker.color)
  else
    -- Match the dark blue in Play-Pause when Proofing.
    local color = reaper.ColorToNative(0, 0, 139) | 0x1000000
    local id = reaper.AddProjectMarker2(project, false, position, 0, name, -1, color)
    ok = id >= 0
  end
  reaper.Undo_EndBlock2(project, name, -1)
  if not ok then reply("marker-not-saved"); return end
  reaper.UpdateArrange()
  marker = {position = position}
  replyMarker()
end

local function pickupRegionLifecycle(payload)
  reaper.DeleteExtState(RENAME_SECTION, "request", false)
  local fields = {}
  for value in (payload .. "\t"):gmatch("(.-)\t") do fields[#fields + 1] = value end
  local requestId, path, command, reference = table.unpack(fields, 1, 4)
  local mode = command:sub(8)
  local function reply(value)
    reaper.SetExtState(RENAME_SECTION, "result", requestId .. "|" .. value, false)
    reaper.defer(function() end)
  end
  local guarded = mode == "undo-remove" or mode == "undo-rename" or mode == "undo-check"
  if mode ~= "snapshot" and ((mode ~= "remove" and mode ~= "restore" and not guarded) or not (reference or ""):match("^%d+$")) then
    reply("invalid-request"); return
  end
  local project, reason = findRequestedProject(path)
  if not project then reply(reason); return end

  local function row(id, start, finish, color, name)
    local encoded = name:gsub("[%c%%|,]", function(c) return string.format("%%%02X", c:byte()) end)
    return string.format("%d,%.9f,%.9f,%d,%s", id, start, finish, color, encoded)
  end
  if mode == "snapshot" then
    local playState = reaper.GetPlayStateEx(project)
    if playState ~= 0 and playState ~= 2 then reply("transport-busy"); return end
  end
  local regions, occupied, matched = {}, {}, nil
  local index = 0
  while true do
    local ok, isRegion, start, finish, name, id, color = reaper.EnumProjectMarkers3(project, index)
    if ok == 0 then break end
    if isRegion then
      occupied[id] = true
      local tag = trim(name):match("^#.*%[#(%d+)%]$")
      if mode == "snapshot" then
        regions[#regions + 1] = tag and row(id, start, finish, color, name) or tostring(id)
      elseif tag == reference then
        if matched then reply("ambiguous-region"); return end
        matched = {id = id, start = start, finish = finish, color = color, name = name,
          data = row(id, start, finish, color, name)}
      end
    end
    index = index + 1
  end
  if mode == "snapshot" then
    table.insert(regions, 1, tostring(#regions))
    table.insert(regions, 1, "snapshot")
    regions[#regions + 1] = "end"
    reply(table.concat(regions, "|"))
    return
  end
  if mode == "restore" and matched then reply("present|" .. matched.data); return end
  if (reaper.GetPlayStateEx(project) & 4) ~= 0 then reply("recording"); return end
  local function decode(value)
    return (value or ""):gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end)
  end
  local function nativeColor(value)
    local rgb = (value or ""):match("^rgb:([0-9a-fA-F]+)$")
    return rgb and #rgb == 6 and (hexToNativeColor(rgb) | 0x1000000) or tonumber(value)
  end
  if guarded then
    local start, finish = tonumber(fields[6]), tonumber(fields[7])
    local name, color = decode(fields[9]), nativeColor(fields[8])
    if #fields ~= (mode == "undo-rename" and 10 or 9) or not tonumber(fields[5]) or not start or not finish or not color then
      reply("invalid-request"); return
    end
    if not matched then reply("missing-region"); return end
    local sameRegion = matched.id == tonumber(fields[5]) and matched.color == color
      and math.abs(matched.start - start) < 0.000001 and math.abs(matched.finish - finish) < 0.000001
    if mode == "undo-rename" and sameRegion and matched.name == decode(fields[10]) then
      reply("renamed|" .. matched.data); return
    end
    if not sameRegion or matched.name ~= name then
      reply("region-changed"); return
    end
    if mode == "undo-check" then reply("unchanged|" .. matched.data); return end
  end
  if mode == "undo-rename" then
    local name = decode(fields[10])
    local tag = name:match("%[#(%d+)%]$")
    if not name:match("^#") or (tag and tag ~= reference) or name:find("[%c]") then reply("invalid-request"); return end
    reaper.Undo_BeginBlock2(project)
    local updated = reaper.SetProjectMarker3(project, matched.id, true, matched.start, matched.finish, name, matched.color)
    reaper.Undo_EndBlock2(project, "Edit Script Sync pickup wording", -1)
    if updated then reaper.UpdateTimeline() end
    reply(updated and "renamed|" .. row(matched.id, matched.start, matched.finish, matched.color, name) or "edit-failed")
    return
  end
  if mode == "remove" or mode == "undo-remove" then
    if not matched then reply("missing-region"); return end
    reaper.Undo_BeginBlock2(project)
    local removed = reaper.DeleteProjectMarker(project, matched.id, true)
    reaper.Undo_EndBlock2(project, "Resolve Script Sync pickup", -1)
    if removed then reaper.UpdateTimeline() end
    reply(removed and "removed|" .. matched.data or "edit-failed")
    return
  end
  local id, start, finish = tonumber(fields[5]), tonumber(fields[6]), tonumber(fields[7])
  local color = nativeColor(fields[8])
  local name = decode(fields[9])
  if #fields ~= 9 or not id or id < 0 or id % 1 ~= 0 or not start or start < 0 or not finish
      or finish <= start or finish >= math.huge or not color or color < 0 or color % 1 ~= 0
      or trim(name):match("^#.*%[#(%d+)%]$") ~= reference then
    reply("invalid-request"); return
  end
  reaper.Undo_BeginBlock2(project)
  local restored = reaper.AddProjectMarker2(project, true, start, finish, name, occupied[id] and -1 or id, color)
  reaper.Undo_EndBlock2(project, "Restore Script Sync pickup", -1)
  if restored >= 0 then reaper.UpdateTimeline() end
  reply(restored >= 0 and "restored|" .. row(restored, start, finish, color, name) or "edit-failed")
end

local function main()
  local numberedRequest = reaper.GetExtState(GLOBAL_SECTION, "numbered_request")
  if numberedRequest ~= "" then
    addNumberedPickup(numberedRequest)
    return
  end
  if reaper.GetExtState(GLOBAL_SECTION, "mode") == "activate_project" then
    activateProjectRequest()
    return
  end
  if GLOBAL_REQUEST then
    addPickupRegion()
    return
  end
  local renameRequest = reaper.GetExtState(RENAME_SECTION, "request")
  if renameRequest ~= "" then
    if renameRequest:match("^[^\t]*\t[^\t]*\tpickup%-") then
      pickupRegionLifecycle(renameRequest)
    else
      renamePickupRegion(renameRequest)
    end
    return
  end
  local proofingRequest = reaper.GetExtState(GLOBAL_SECTION, "proofing_request")
  if proofingRequest ~= "" then
    proofingMarker(proofingRequest)
    return
  end
  local mode = getExtStateValue("mode")
  if mode == "region" then
    addPickupRegion()
  elseif mode == "focus_track" then
    focusTrack()
  elseif mode == "source_time" then
    reportSourceTime()
  else
    showError("No pending Script Sync request was found.")
  end
end

main()
