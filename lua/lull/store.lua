-- lull local state: hidden conversations, pins, and favorite groups.
--
-- We deliberately store this LOCALLY rather than in Slack. Slack has no public
-- API for the "favorites/sections" and "followed threads" concepts we want, and
-- muting/starring via undocumented endpoints would change your Slack everywhere.
-- Local storage keeps lull's curation private to your editor and lets us model
-- things Slack can't (named favorite groups).
--
-- Layout on disk (JSON), keyed by Slack team id so multiple workspaces coexist:
--   {
--     ["T0123"] = {
--       hidden    = { "C1", "D2", "C3:1712.0001" },  -- group ids to suppress
--       pins      = { "C9", "C3:1712.0001" },          -- always-shown group ids
--       favorites = { { name = "team", ids = { "D2" } }, ... },
--     }
--   }
--
-- A "group id" is the stable identifier lull assigns each conversation/thread:
--   * DM / mpim / channel  -> the Slack conversation id (D…, C…, G…)
--   * thread               -> "<channel_id>:<thread_ts>"

local config = require("lull.config")

local M = {}

-- Whole-file cache: team_id -> workspace table. Loaded once, written on change.
local cache = nil

local function path()
  return config.state_path()
end

local function blank_workspace()
  return { hidden = {}, pins = {}, favorites = {} }
end

local function load()
  if cache then
    return cache
  end
  cache = {}
  local p = path()
  if vim.fn.filereadable(p) == 1 then
    local raw = table.concat(vim.fn.readfile(p), "\n")
    local ok, decoded = pcall(vim.json.decode, raw)
    if ok and type(decoded) == "table" then
      cache = decoded
    end
  end
  return cache
end

local function persist()
  local p = path()
  vim.fn.mkdir(vim.fn.fnamemodify(p, ":h"), "p")
  -- Pretty enough to hand-edit; Slack ids are opaque so no secrets leak here.
  vim.fn.writefile(vim.split(vim.json.encode(cache or {}), "\n"), p)
end

-- Get (creating if needed) the workspace table for a team id.
local function workspace(team_id)
  local c = load()
  team_id = team_id or "_default"
  if not c[team_id] then
    c[team_id] = blank_workspace()
  end
  local w = c[team_id]
  w.hidden = w.hidden or {}
  w.pins = w.pins or {}
  w.favorites = w.favorites or {}
  return w
end

local function index_of(list, value)
  for i, v in ipairs(list) do
    if v == value then
      return i
    end
  end
  return nil
end

local function contains(list, value)
  return index_of(list, value) ~= nil
end

-- Toggle membership of `id` in a plain list; returns the new boolean state.
local function toggle(list, id)
  local i = index_of(list, id)
  if i then
    table.remove(list, i)
    return false
  end
  list[#list + 1] = id
  return true
end

--- Public API ---------------------------------------------------------------

function M.is_hidden(team_id, id)
  return contains(workspace(team_id).hidden, id)
end

function M.is_pinned(team_id, id)
  return contains(workspace(team_id).pins, id)
end

-- Pinned ids that denote threads (they carry a "<channel>:<thread_ts>" shape).
function M.pinned_thread_ids(team_id)
  local out = {}
  for _, id in ipairs(workspace(team_id).pins) do
    if id:find(":", 1, true) then
      out[#out + 1] = id
    end
  end
  return out
end

-- Returns { name = "<group>", ... } list this id belongs to (may be empty).
function M.favorite_groups_of(team_id, id)
  local names = {}
  for _, fav in ipairs(workspace(team_id).favorites) do
    if contains(fav.ids or {}, id) then
      names[#names + 1] = fav.name
    end
  end
  return names
end

-- Ordered list of favorite groups: { { name, ids }, ... }.
function M.favorites(team_id)
  return workspace(team_id).favorites
end

function M.toggle_hidden(team_id, id)
  local state = toggle(workspace(team_id).hidden, id)
  persist()
  return state
end

function M.unhide_all(team_id)
  workspace(team_id).hidden = {}
  persist()
end

function M.toggle_pinned(team_id, id)
  local state = toggle(workspace(team_id).pins, id)
  persist()
  return state
end

-- Add/remove id in a named favorite group, creating the group on first use.
-- Returns true if the id is now in the group, false if it was removed.
function M.toggle_favorite(team_id, group_name, id)
  local favs = workspace(team_id).favorites
  local target
  for _, f in ipairs(favs) do
    if f.name == group_name then
      target = f
      break
    end
  end
  if not target then
    target = { name = group_name, ids = {} }
    favs[#favs + 1] = target
  end
  local state = toggle(target.ids, id)
  -- Drop empty groups so the favorites view stays clean.
  if #target.ids == 0 then
    table.remove(favs, index_of(favs, target))
  end
  persist()
  return state
end

-- Names of all favorite groups (for prompting the user which to add to).
function M.favorite_group_names(team_id)
  local names = {}
  for _, f in ipairs(workspace(team_id).favorites) do
    names[#names + 1] = f.name
  end
  return names
end

-- Test/manual-edit hook: forget the in-memory cache so the next call re-reads.
function M.reload()
  cache = nil
end

return M
