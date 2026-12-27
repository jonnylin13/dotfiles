local M = {}

local terminal = require("antigravity_cli.terminal")

local slash_commands = {
  clear = {
    value = "/clear",
    description = "Clear the terminal and reset active conversation context",
    category = "direct",
  },
  compact = {
    value = "/compact",
    description = "Summarize conversation into a compaction checkpoint",
    category = "input",
  },
  config = {
    value = "/config",
    description = "Open the interactive Settings Editor overlay",
    category = "direct",
  },
  context = {
    value = "/context",
    description = "Open the context usage visualization panel",
    category = "direct",
  },
  copy = {
    value = "/copy",
    description = "Copy the last agent response",
    category = "direct",
  },
  diff = {
    value = "/diff",
    description = "Open the interactive diff viewer",
    category = "direct",
  },
  effort = {
    value = "/effort",
    description = "Set or inspect the active reasoning effort level",
    category = "input",
  },
  fork = {
    value = "/fork",
    description = "Branch the current conversation into a new session",
    category = "direct",
  },
  help = {
    value = "/help",
    description = "Open the help panel showing commands and shortcuts",
    category = "direct",
  },
  plan = {
    value = "/plan",
    description = "Plan before executing complex changes",
    category = "input",
  },
  usage = {
    value = "/usage",
    description = "Show account quota usage summary",
    category = "direct",
  },
}

---@return string|nil
local function get_absolute_path()
  local buftype = vim.bo.buftype
  local filepath = vim.fn.expand("%")
  if filepath == "" or buftype ~= "" then
    return nil
  end
  return vim.fn.fnamemodify(filepath, ":p")
end

---@param diag vim.Diagnostic
---@return string
local function format_single_diagnostic(diag)
  local severity_map = {
    [vim.diagnostic.severity.ERROR] = "ERROR",
    [vim.diagnostic.severity.WARN] = "WARN",
    [vim.diagnostic.severity.INFO] = "INFO",
    [vim.diagnostic.severity.HINT] = "HINT",
  }
  local severity_str = severity_map[diag.severity] or "UNKNOWN"

  local location_str = string.format("L%d:C%d", diag.lnum + 1, diag.col + 1)
  if diag.end_lnum ~= nil and diag.end_col ~= nil and diag.end_lnum >= diag.lnum then
    if diag.end_lnum > diag.lnum or diag.end_col > diag.col then
      location_str = location_str .. string.format("-L%d:C%d", diag.end_lnum + 1, diag.end_col + 1)
    end
  end

  local source_str = diag.source or ""
  local code_str = diag.code ~= nil and tostring(diag.code) or ""
  local message_str = (diag.message or ""):gsub("\n", "\\n"):gsub("|", "\\|")

  return table.concat({ severity_str, location_str, source_str, code_str, message_str }, "|")
end

---Run health check
function M.health_check()
  vim.cmd("checkhealth antigravity_cli")
end

---Toggle Antigravity CLI terminal
---@param opts? antigravity_cli.Config
function M.toggle_terminal(opts)
  terminal.toggle(opts)
end

---Send text to Antigravity CLI terminal (supports normal mode, visual selection, and command ranges)
---@param text? string
---@param opts? antigravity_cli.Config
---@param cmd_opts? table Command opts passed by nvim_create_user_command
function M.send_to_terminal(text, opts, cmd_opts)
  local mode = vim.fn.mode()
  local selected_text = text or ""

  if vim.tbl_contains({ "v", "V", "\22" }, mode) then
    local lines = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = mode })
    selected_text = table.concat(lines, "\n")
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)

    vim.ui.input({ prompt = "Add a prompt to your selection (empty to skip): " }, function(input)
      if input ~= nil then
        if input ~= "" then
          selected_text = selected_text .. "\n> " .. input
        end
        terminal.send(selected_text, opts, true)
      end
    end)
  elseif cmd_opts and cmd_opts.range == 2 and selected_text == "" then
    local lines = vim.api.nvim_buf_get_lines(0, cmd_opts.line1 - 1, cmd_opts.line2, false)
    selected_text = table.concat(lines, "\n")

    vim.ui.input({ prompt = "Add a prompt to your selection (empty to skip): " }, function(input)
      if input ~= nil then
        if input ~= "" then
          selected_text = selected_text .. "\n> " .. input
        end
        terminal.send(selected_text, opts, true)
      end
    end)
  else
    if selected_text == "" then
      vim.ui.input({ prompt = "Send to Antigravity: " }, function(input)
        if input and input ~= "" then
          terminal.send(input, opts, true)
        end
      end)
    else
      terminal.send(selected_text, opts, true)
    end
  end
end

---Send slash command to Antigravity CLI terminal
---@param command string
---@param input? string
---@param opts? antigravity_cli.Config
function M.send_command(command, input, opts)
  terminal.command(command, input, opts)
end

---Send buffer contents with optional prompt
---@param opts? antigravity_cli.Config
function M.send_buffer_with_prompt(opts)
  local selected_text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")

  vim.ui.input({ prompt = "Add a prompt to your buffer (empty to skip): " }, function(input)
    if input ~= nil then
      if input ~= "" then
        selected_text = selected_text .. "\n> " .. input
      end
      terminal.send(selected_text, opts, true)
    end
  end)
end

---Send current buffer diagnostics with optional prompt
---@param opts? antigravity_cli.Config
function M.send_diagnostics_with_prompt(opts)
  local current_diagnostics = vim.diagnostic.get(0)
  if not current_diagnostics or #current_diagnostics == 0 then
    vim.notify("No diagnostics found in the current buffer.", vim.log.levels.INFO)
    return
  end

  local formatted_lines = {}
  for _, diag in ipairs(current_diagnostics) do
    table.insert(formatted_lines, format_single_diagnostic(diag))
  end
  local formatted_diagnostics = table.concat(formatted_lines, "\n")
  local buf_name = vim.fn.bufname("%")

  vim.ui.input({
    prompt = "Add a prompt for the diagnostics: ",
    default = "Here are the diagnostics for " .. buf_name .. ":",
  }, function(input)
    if input ~= nil then
      local final_output = formatted_diagnostics
      if input ~= "" then
        final_output = input .. "\n" .. final_output
      end
      terminal.send(final_output, opts, true)
    end
  end)
end

---Add specific file to session using @<filepath>
---@param filepath string
---@param opts? antigravity_cli.Config
function M.add_file(filepath, opts)
  if filepath then
    terminal.send("@" .. filepath, opts, true)
  else
    vim.notify("No file path provided", vim.log.levels.ERROR)
  end
end

---Add current file to session using @<filepath>
---@param opts? antigravity_cli.Config
function M.add_current_file(opts)
  local filepath = get_absolute_path()
  if filepath then
    M.add_file(filepath, opts)
  else
    vim.notify("No valid file in current buffer", vim.log.levels.INFO)
  end
end

---Open slash command picker
---@param opts? antigravity_cli.Config
---@param callback? function
function M.open_command_picker(opts, callback)
  local config = require("antigravity_cli")
  local merged = vim.tbl_deep_extend("force", config.options, opts or {})

  local items = {}
  local longest_cmd = 0
  for cmd_name, cmd_data in pairs(slash_commands) do
    table.insert(items, {
      text = cmd_data.value,
      description = cmd_data.description,
      category = cmd_data.category,
      name = cmd_name,
    })
    longest_cmd = math.max(longest_cmd, #cmd_data.value)
  end

  table.sort(items, function(a, b)
    return a.text < b.text
  end)

  longest_cmd = longest_cmd + 2

  require("snacks.picker")({
    items = items,
    layout = merged.picker_cfg,
    format = function(item)
      return {
        { ("%-" .. longest_cmd .. "s"):format(item.text), "Function" },
        { " " .. item.description, "Comment" },
      }
    end,
    prompt = "Antigravity Slash Commands > ",
    confirm = callback or function(picker_instance, item)
      picker_instance:close()
      if not item then
        return
      end
      if item.category == "input" then
        vim.ui.input({ prompt = "Enter input for `" .. item.text .. "` (empty to skip): " }, function(input)
          if input ~= nil then
            terminal.command(item.text, input, opts)
          end
        end)
      else
        terminal.command(item.text, nil, opts)
      end
    end,
  })
end

return M
