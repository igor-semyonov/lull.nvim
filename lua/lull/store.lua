-- Hidden/pins/favorites, stored LOCALLY: Slack has no API for these concepts and
-- editing via undocumented endpoints would change Slack everywhere.
--
-- JSON keyed by team id: { ["T0123"] = { hidden={}, pins={}, favorites={{name,ids}} } }.
-- A group id is a conversation id (D…/C…/G…) or "<channel_id>:<thread_ts>" for threads.

local config = require("lull.config")

local M = {}

local cache = nil -- team_id -> workspace table; loaded once, written on change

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
	vim.fn.writefile(vim.split(vim.json.encode(cache or {}), "\n"), p)
end

-- Workspace table for a team id, created if absent.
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

-- Toggle `id` in a list; returns the new membership state.
local function toggle(list, id)
	local i = index_of(list, id)
	if i then
		table.remove(list, i)
		return false
	end
	list[#list + 1] = id
	return true
end

function M.is_hidden(team_id, id)
	return contains(workspace(team_id).hidden, id)
end

function M.is_pinned(team_id, id)
	return contains(workspace(team_id).pins, id)
end

-- Pinned ids of thread shape "<channel>:<thread_ts>".
function M.pinned_thread_ids(team_id)
	local out = {}
	for _, id in ipairs(workspace(team_id).pins) do
		if id:find(":", 1, true) then
			out[#out + 1] = id
		end
	end
	return out
end

-- Favorite group names this id belongs to (may be empty).
function M.favorite_groups_of(team_id, id)
	local names = {}
	for _, fav in ipairs(workspace(team_id).favorites) do
		if contains(fav.ids or {}, id) then
			names[#names + 1] = fav.name
		end
	end
	return names
end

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

-- Toggle id in a named group, creating it on first use. Empty groups are dropped.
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
	if #target.ids == 0 then
		table.remove(favs, index_of(favs, target))
	end
	persist()
	return state
end

function M.favorite_group_names(team_id)
	local names = {}
	for _, f in ipairs(workspace(team_id).favorites) do
		names[#names + 1] = f.name
	end
	return names
end

-- Forget the cache so the next call re-reads from disk.
function M.reload()
	cache = nil
end

return M
