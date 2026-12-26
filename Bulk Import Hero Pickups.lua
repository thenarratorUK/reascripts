-- @description Bulk Import Hero Pickups
-- @version 1.0
-- @author David Winter
-- @about Import The Narrator's Hero chapter-relative CSVs from Hero Pickups beside the saved RPP.
--   Match the recording filename to a unique chapter region. Leave the CSVs and project time offset alone.

local title = "Bulk Import Hero Pickups"
local _, project = reaper.EnumProjects(-1, "")
local root = (project or ""):match("^(.*[/\\])")
if not root then
  reaper.ShowMessageBox("Save the REAPER project before importing pickups.", title, 0)
  return
end
local folder = root .. "Hero Pickups"
local issues, regions, existing, pending = {}, {}, {}, {}
local duplicates, imported = 0, 0

local function normalized(name)
  return (name:lower():gsub("[%s%p]", ""))
end

local function identity(name, start, finish)
  return ("%.3f,%.3f,"):format(start, finish) .. name
end

local i = 0
while true do
  local ok, region, start, finish, name = reaper.EnumProjectMarkers(i)
  if not ok or ok == 0 then break end
  existing[identity(name, start, region and finish or start)] = true
  if region and name ~= "" then
    local key = normalized(name)
    if key ~= "" then
      regions[key] = regions[key] or {}
      table.insert(regions[key], {start = start, finish = finish})
    end
  end
  i = i + 1
end

-- The exporter uses total minutes even beyond the first hour.
local function seconds(value)
  local minutes, remainder = value:match("^(%d+):(%d%d%.%d%d%d)$")
  if minutes and tonumber(remainder) < 60 then return tonumber(minutes) * 60 + tonumber(remainder) end
end

local function parse(line)
  local fields, pos = {}, 1
  while pos <= #line do
    if line:sub(pos,pos) == '"' then
      local start, close = pos + 1, pos
      repeat
        close = line:find('"', close + 1, true)
        if not close then return end
        if line:sub(close+1,close+1) ~= '"' then break end
        close = close + 1
      until false
      fields[#fields+1] = line:sub(start,close-1):gsub('""','"')
      pos = close+1
      if pos <= #line and line:sub(pos,pos) ~= "," then return end
      pos = pos+1
    else
      local comma = line:find(",",pos,true) or #line+1
      fields[#fields+1] = line:sub(pos,comma-1)
      pos = comma+1
    end
  end
  if #fields == 6 then return fields end
end

local function collect(file)
  local matches = regions[normalized(file:sub(1,-5))]
  if not matches then return "no matching chapter region" end
  if #matches ~= 1 then return "multiple matching regions" end
  local region = matches[1]
  local f = io.open(folder .. "/" .. file, "rb")
  if not f then return "could not read file" end
  local content = f:read("*a")
  f:close()
  if not content then return "could not read file" end
  content = content:gsub("^\239\187\191", ""):gsub("\r\n","\n")
  local rows, number = {}, 0
  for line in content:gmatch("[^\n]+") do
    number = number + 1
    if number == 1 then
      if line ~= "#,Name,Start,End,Length,Color" then return "unexpected CSV header" end
    else
      local fields = parse(line)
      local start = fields and seconds(fields[3])
      local finish = fields and seconds(fields[4])
      if not start or not finish or finish < start or fields[2] == "" or not fields[6]:match("^%x%x%x%x%x%x$") then
        return "invalid pickup on row " .. number
      end
      if region.start + finish > region.finish + 0.001 then return "row " .. number .. " exceeds the chapter length" end
      local rgb = tonumber(fields[6], 16)
      local color = reaper.ColorToNative(rgb >> 16, (rgb >> 8) & 255, rgb & 255) | 0x1000000
      rows[#rows+1] = {name=fields[2], start=region.start+start, finish=region.start+finish, color=color, file=file}
    end
  end
  if #rows == 0 then return "no pickups" end
  for _, row in ipairs(rows) do pending[#pending+1] = row end
end

reaper.EnumerateFiles(folder, -1)
i = 0
while true do
  local file = reaper.EnumerateFiles(folder, i)
  if not file then break end
  if file:lower():match("%.csv$") then
    local problem = collect(file)
    if problem then issues[#issues+1] = file .. " — " .. problem end
  end
  i = i+1
end
if #pending == 0 and #issues == 0 then
  reaper.ShowMessageBox("Put the exported CSV files in this folder, unzipping them first if necessary:\n\n" .. folder, title, 0)
  return
end

for _, row in ipairs(pending) do
  local key = identity(row.name,row.start,row.finish)
  if existing[key] then
    duplicates = duplicates+1
  else
    if imported == 0 then reaper.Undo_BeginBlock() end
    local id = reaper.AddProjectMarker2(0, row.finish > row.start, row.start, row.finish, row.name, -1, row.color)
    if id >= 0 then
      imported = imported+1
      existing[key] = true
    else
      if imported == 0 then reaper.Undo_EndBlock(title, 0) end
      issues[#issues+1] = row.file .. " — REAPER could not add " .. row.name
    end
  end
end
if imported > 0 then
  reaper.Undo_EndBlock(title, -1)
  reaper.UpdateTimeline()
end
local summary = ("Imported %d pickups. Skipped %d duplicates."):format(imported, duplicates)
if #issues > 0 then summary = summary .. "\n\n" .. table.concat(issues, "\n") end
reaper.ShowMessageBox(summary, title, 0)
