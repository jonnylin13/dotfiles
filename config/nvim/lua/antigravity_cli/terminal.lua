local M = {}

---@class antigravity_cli.SendOpts
---@field multi_line? boolean Use bracketed paste (default: true)
---@field submit? boolean Append carriage return to submit prompt (default: true)
---@field focus? boolean Focus terminal window and enter insert mode (default: false)

---@type snacks.win?
local active_term = nil

local function get_options(opts)
  local config = require("antigravity_cli")
  return vim.tbl_deep_extend("force", config.options, opts or {})
end

---@param opts antigravity_cli.Config
---@param extra_args? string[]
---@return string[]
local function create_cmd(opts, extra_args)
  local cmd = { opts.cmd }
  vim.list_extend(cmd, opts.args or {})
  if extra_args and #extra_args > 0 then
    vim.list_extend(cmd, extra_args)
  end
  return cmd
end

---@param term? snacks.win
---@return boolean
local function is_term_valid(term)
  return term ~= nil and term:buf_valid()
end

---@param term? snacks.win
local function start_insert(term)
  if
    is_term_valid(term)
    and term:win_valid()
    and vim.api.nvim_get_current_win() == term.win
    and vim.bo[term.buf].buftype == "terminal"
  then
    vim.cmd("startinsert")
  end
end

---@param term? snacks.win
local function focus_term(term)
  if not is_term_valid(term) then
    return
  end
  if not term:win_valid() then
    term:show()
  end
  term:focus()
  vim.schedule(function()
    start_insert(term)
  end)
end

---@param opts antigravity_cli.Config
---@param extra_args? string[]
---@return snacks.win?, boolean
local function get_or_open(opts, extra_args)
  if is_term_valid(active_term) then
    return active_term, false
  end

  local snacks = require("snacks.terminal")
  local cmd = create_cmd(opts, extra_args)
  local term = snacks.open(cmd, opts)
  if not is_term_valid(term) then
    return nil, false
  end

  active_term = term
  term:on("BufWipeout", function()
    if active_term == term then
      active_term = nil
    end
  end, { buf = true })

  return term, true
end

---@param buf integer
---@return boolean
local function buffer_has_output(buf)
  if not vim.api.nvim_buf_is_valid(buf) then
    return false
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for _, line in ipairs(lines) do
    if line:match("%S") then
      return true
    end
  end
  return false
end

---@param term snacks.win
---@param payload string
local function send_payload(term, payload)
  if not is_term_valid(term) then
    vim.notify("Antigravity CLI terminal buffer is no longer valid.", vim.log.levels.ERROR)
    return
  end

  local ok, chan = pcall(vim.api.nvim_buf_get_var, term.buf, "terminal_job_id")
  if ok and chan then
    vim.api.nvim_chan_send(chan, payload)
  else
    vim.notify("No Antigravity CLI terminal job found!", vim.log.levels.ERROR)
  end
end

---Wait for a newly spawned agy TUI to render before sending initial input
---@param term snacks.win
---@param payload string
---@param attempts? integer
---@param focus? boolean
local function send_when_ready(term, payload, attempts, focus)
  attempts = attempts or 0
  if not is_term_valid(term) then
    return
  end

  if buffer_has_output(term.buf) then
    vim.defer_fn(function()
      send_payload(term, payload)
      if focus then
        focus_term(term)
      end
    end, 250)
  elseif attempts < 50 then
    vim.defer_fn(function()
      send_when_ready(term, payload, attempts + 1, focus)
    end, 100)
  else
    send_payload(term, payload)
    if focus then
      focus_term(term)
    end
  end
end

---Check whether an Antigravity CLI terminal session is currently running
---@return boolean
function M.is_running()
  return is_term_valid(active_term)
end

---Open (or focus existing) Antigravity CLI terminal
---@param opts? antigravity_cli.Config
---@param extra_args? string[]
---@return snacks.win?, boolean
function M.open(opts, extra_args)
  local merged = get_options(opts)
  local term, created = get_or_open(merged, extra_args)
  if not is_term_valid(term) then
    vim.notify("Failed to open Antigravity CLI terminal.", vim.log.levels.ERROR)
    return nil, false
  end
  if not created then
    focus_term(term)
  end
  return term, created
end

---Close the active Antigravity CLI terminal
function M.close()
  if is_term_valid(active_term) then
    local term = active_term
    active_term = nil
    term:close({ buf = true })
  end
end

---Toggle Antigravity CLI terminal visibility (simple show/hide)
---@param opts? antigravity_cli.Config
---@return snacks.win?
function M.toggle(opts)
  if is_term_valid(active_term) then
    if active_term:win_valid() then
      active_term:hide()
    else
      focus_term(active_term)
    end
    return active_term
  end

  local merged = get_options(opts)
  local term = get_or_open(merged)
  return term
end

---Smart focus/toggle: opens or focuses terminal if not focused, hides if currently focused
---@param opts? antigravity_cli.Config
---@return snacks.win?
function M.focus(opts)
  local merged = get_options(opts)
  local term, created = get_or_open(merged)
  if not is_term_valid(term) then
    vim.notify("Failed to open Antigravity CLI terminal.", vim.log.levels.ERROR)
    return nil
  end

  if not created and term:win_valid() and vim.api.nvim_get_current_win() == term.win then
    term:hide()
    return term
  end

  if not created then
    focus_term(term)
  else
    vim.schedule(function()
      start_insert(term)
    end)
  end
  return term
end

---Send text to Antigravity CLI terminal (auto-opens terminal if not running)
---@param text string Text to send
---@param opts? antigravity_cli.Config
---@param send_opts? boolean|antigravity_cli.SendOpts Boolean for legacy multi_line, or options table
function M.send(text, opts, send_opts)
  local multi_line = true
  local submit = true
  local focus = false

  if type(send_opts) == "boolean" then
    multi_line = send_opts
  elseif type(send_opts) == "table" then
    if send_opts.multi_line ~= nil then
      multi_line = send_opts.multi_line
    end
    if send_opts.submit ~= nil then
      submit = send_opts.submit
    end
    if send_opts.focus ~= nil then
      focus = send_opts.focus
    end
  end

  local merged = get_options(opts)
  local term, created = get_or_open(merged)
  if not is_term_valid(term) then
    vim.notify("Failed to open Antigravity CLI terminal.", vim.log.levels.ERROR)
    return
  end

  if not created then
    if focus then
      focus_term(term)
    elseif not term:win_valid() then
      term:show()
    end
  elseif focus then
    vim.schedule(function()
      start_insert(term)
    end)
  end

  local suffix = submit and "\r" or ""
  local payload
  if multi_line then
    payload = "\27[200~" .. text .. "\27[201~" .. suffix
  else
    payload = text:gsub("\n", " ") .. suffix
  end

  if created then
    send_when_ready(term, payload, 0, focus)
  else
    send_payload(term, payload)
  end
end

---Send a slash command to Antigravity CLI terminal
---@param command string Slash command (e.g. "/compact")
---@param text? string Optional argument text
---@param opts? antigravity_cli.Config
function M.command(command, text, opts)
  local line = command
  if text and text ~= "" then
    line = line .. " " .. text
  end
  M.send(line, opts, { multi_line = false, submit = true })
end

return M
