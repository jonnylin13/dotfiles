local M = {}

local function get_options(opts)
  local config = require("antigravity_cli")
  return vim.tbl_deep_extend("force", config.options, opts or {})
end

---@param opts antigravity_cli.Config
---@return string[]
local function create_cmd(opts)
  local cmd = { opts.cmd }
  vim.list_extend(cmd, opts.args or {})
  return cmd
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
  if not (term and term:buf_valid()) then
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
local function send_when_ready(term, payload, attempts)
  attempts = attempts or 0
  if not (term and term:buf_valid()) then
    return
  end

  if buffer_has_output(term.buf) then
    vim.defer_fn(function()
      send_payload(term, payload)
    end, 250)
  elseif attempts < 50 then
    vim.defer_fn(function()
      send_when_ready(term, payload, attempts + 1)
    end, 100)
  else
    send_payload(term, payload)
  end
end

---Toggle Antigravity CLI terminal visibility
---@param opts? antigravity_cli.Config
---@return snacks.win?
function M.toggle(opts)
  local snacks = require("snacks.terminal")
  local merged = get_options(opts)
  return snacks.toggle(create_cmd(merged), merged)
end

---Send text to Antigravity CLI terminal (auto-opens terminal if not running)
---@param text string Text to send
---@param opts? antigravity_cli.Config
---@param multi_line? boolean Whether to send using bracketed paste (default: true)
function M.send(text, opts, multi_line)
  multi_line = multi_line == nil and true or multi_line
  local merged = get_options(opts)
  local cmd = create_cmd(merged)

  local term, created = require("snacks.terminal").get(cmd, merged)
  if not (term and term:buf_valid()) then
    vim.notify("Failed to open Antigravity CLI terminal.", vim.log.levels.ERROR)
    return
  end

  if not created and not term:win_valid() then
    term:show()
  end

  local payload
  if multi_line then
    payload = "\27[200~" .. text .. "\27[201~\r"
  else
    payload = text:gsub("\n", " ") .. "\r"
  end

  if created then
    send_when_ready(term, payload)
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
  M.send(line, opts, false)
end

return M
