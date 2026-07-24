-- Demo provider: static, offline sample data so you can test the zoom + TTS +
-- navigation experience with no token. Shape matches the slack provider exactly.
--
-- A "group" is one conversation (DM or a thread) you care about. Each has:
--   kind      "dm" | "thread"
--   title     human label (person name, or channel + thread topic)
--   unread    integer count of unread messages in the group
--   messages  list of { author, ts (unix seconds), text }

local M = {}

---@param cb fun(groups: table[], err: string?)
function M.fetch(cb)
  local groups = {
    {
      kind = "dm",
      title = "Dana Whitfield",
      unread = 2,
      messages = {
        { author = "Dana Whitfield", ts = 1753336800, text = "Hey, did you get a chance to look at the deploy?" },
        { author = "Dana Whitfield", ts = 1753337100, text = "No rush, but I'd love your eyes on it before EOD." },
      },
    },
    {
      kind = "thread",
      title = "#platform · re: incident postmortem",
      unread = 1,
      messages = {
        { author = "you", ts = 1753330000, text = "I think the root cause was the retry storm." },
        { author = "Marcus Lee", ts = 1753335500, text = "Agreed. Want me to draft the timeline section?" },
      },
    },
    {
      kind = "thread",
      title = "#design-review · re: accessibility pass",
      unread = 0,
      messages = {
        { author = "Priya N.", ts = 1753300000, text = "The contrast ratios all pass now, thanks for flagging." },
      },
    },
  }
  cb(groups, nil)
end

return M
