-- Demo provider: static, offline data so the whole UI — sorting, hide, pin,
-- favorites, thread rendering — is exercisable with no token. Shape matches
-- the slack provider's group contract exactly (see providers/slack.lua).
--
-- The fake workspace descriptor has no real token; write actions will fail
-- gracefully against it, which is fine for a UI smoke test.

local M = {}

local WS = { name = "demo", token = "", gov = false }
local TEAM = "T_DEMO"
local ARCHIVE = "https://demo.slack.com/"

local function msg(author, user_id, ts, text, reactions, reply_count)
  return {
    author = author,
    user_id = user_id,
    ts = ts,
    ts_raw = string.format("%d.000100", ts),
    text = text,
    reactions = reactions or {},
    reply_count = reply_count or 0,
  }
end

local function group(fields)
  fields.workspace = WS.name
  fields.ws = WS
  fields.team_id = TEAM
  fields.archive = ARCHIVE
  fields.last_ts = fields.messages[#fields.messages] and fields.messages[#fields.messages].ts or 0
  return fields
end

---@param cb fun(groups: table[], err: string?)
function M.fetch(cb)
  local groups = {
    group({
      id = "D100",
      kind = "dm",
      title = "Dana Whitfield",
      unread = 2,
      channel_id = "D100",
      messages = {
        msg("Dana Whitfield", "U_DANA", 1753336800, "Hey, did you get a chance to look at the deploy?"),
        msg("Dana Whitfield", "U_DANA", 1753337100, "No rush, but I'd love your eyes on it before EOD.", {
          { name = "eyes", count = 1 },
        }),
      },
    }),
    group({
      id = "C200:1753330000.000100",
      kind = "thread",
      title = "#platform · re: incident postmortem",
      unread = 1,
      channel_id = "C200",
      thread_ts = "1753330000.000100",
      messages = {
        msg("you", "U_ME", 1753330000, "I think the root cause was the retry storm.", nil, 2),
        msg("Marcus Lee", "U_MARC", 1753335500, "Agreed. Want me to draft the timeline section?"),
      },
    }),
    group({
      id = "C300",
      kind = "channel",
      title = "#design-review",
      unread = 0,
      channel_id = "C300",
      messages = {
        msg("Priya N.", "U_PRIYA", 1753300000, "The contrast ratios all pass now, thanks for flagging.", {
          { name = "tada", count = 3 },
        }),
      },
    }),
    group({
      id = "G400",
      kind = "mpim",
      title = "Marcus, Priya, you",
      unread = 0,
      channel_id = "G400",
      messages = {
        msg("Marcus Lee", "U_MARC", 1753290000, "Lunch before the offsite?"),
      },
    }),
  }
  cb(groups, nil)
end

return M
