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

local tree_filetypes = {
  ["neo-tree"] = true,
  NvimTree = true,
  oil = true,
  minifiles = true,
  snacks_picker_list = true,
}

---@return boolean
local function is_tree_buffer()
  return tree_filetypes[vim.bo.filetype] == true
end

---@return boolean
local function is_visual_mode(mode)
  return mode == "v" or mode == "V" or mode == "\22"
end

local function exit_visual_mode()
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
end

---@return string|nil
local function get_absolute_path()
  local buftype = vim.bo.buftype
  local filepath = vim.fn.expand("%")
  if filepath == "" or buftype ~= "" then
    return nil
  end
  return vim.fn.fnamemodify(filepath, ":p")
end

---@param raw_path string
---@return string
local function resolve_path(raw_path)
  local expanded = raw_path
  if raw_path:match("^[%%#<]") then
    expanded = vim.fn.expand(raw_path)
  elseif raw_path:sub(1, 1) == "~" then
    expanded = vim.fn.expand("~") .. raw_path:sub(2)
  end
  return vim.fn.fnamemodify(expanded, ":p")
end

---@param filepath string
---@param start_line? integer
---@param end_line? integer
---@return string
local function format_mention(filepath, start_line, end_line)
  if start_line and end_line and end_line ~= start_line then
    return string.format("@%s#L%d-L%d", filepath, start_line, end_line)
  elseif start_line then
    return string.format("@%s#L%d", filepath, start_line)
  end
  return "@" .. filepath
end

---@return string[]
local function get_neotree_files()
  local ok, manager = pcall(require, "neo-tree.sources.manager")
  if not ok then
    return {}
  end

  local source = vim.b.neo_tree_source or "filesystem"
  local state = manager.get_state(source) or manager.get_state("filesystem")
  if not (state and state.tree) then
    return {}
  end

  local files = {}
  local mode = vim.fn.mode()
  if is_visual_mode(mode) then
    local start_line = vim.fn.getpos("v")[2]
    local end_line = vim.fn.getpos(".")[2]
    if start_line > end_line then
      start_line, end_line = end_line, start_line
    end
    for line = start_line, end_line do
      local node = state.tree:get_node(line)
      if node and (node.type == "file" or node.type == "directory") and node.path and node.path ~= "" then
        table.insert(files, node.path)
      end
    end
    exit_visual_mode()
    if #files > 0 then
      return files
    end
  end

  local node = state.tree:get_node()
  if node and (node.type == "file" or node.type == "directory") and node.path and node.path ~= "" then
    return { node.path }
  end
  return {}
end

---@return string[]
local function get_snacks_picker_files()
  local ok, snacks = pcall(require, "snacks")
  if not ok then
    return {}
  end
  local probe_ok, picker_mod, util_path = pcall(function()
    return snacks.picker, snacks.picker.util.path
  end)
  if not probe_ok or type(util_path) ~= "function" then
    return {}
  end

  local pickers = picker_mod.get({ tab = true })
  if not pickers or #pickers == 0 then
    return {}
  end

  local current_win = vim.api.nvim_get_current_win()
  local picker = pickers[#pickers]
  for _, p in ipairs(pickers) do
    local lw = p.list and p.list.win and p.list.win.win
    if lw == current_win then
      picker = p
      break
    end
  end

  local ok_sel, items = pcall(function()
    return picker:selected({ fallback = true })
  end)
  if not ok_sel or type(items) ~= "table" then
    return {}
  end

  local files = {}
  for _, item in ipairs(items) do
    if item and type(item.file) == "string" then
      local path_ok, path = pcall(util_path, item)
      if not path_ok or not path then
        path = (type(item.cwd) == "string") and (item.cwd .. "/" .. item.file) or item.file
      end
      if path and path ~= "" and (vim.fn.filereadable(path) == 1 or vim.fn.isdirectory(path) == 1) then
        table.insert(files, path)
      end
    end
  end
  return files
end

---@return string[]
local function get_nvim_tree_files()
  local ok, api = pcall(require, "nvim-tree.api")
  if not ok then
    return {}
  end

  local files = {}
  local marks = api.marks.list()
  if marks and #marks > 0 then
    for _, mark in ipairs(marks) do
      if (mark.type == "file" or mark.type == "directory") and mark.absolute_path and mark.absolute_path ~= "" then
        table.insert(files, mark.absolute_path)
      end
    end
    if #files > 0 then
      return files
    end
  end

  local node = api.tree.get_node_under_cursor()
  if node and (node.type == "file" or node.type == "directory") and node.absolute_path and node.absolute_path ~= "" then
    return { node.absolute_path }
  end
  return {}
end

---@return string[]
local function get_oil_files()
  local ok, oil = pcall(require, "oil")
  if not ok then
    return {}
  end

  local bufnr = vim.api.nvim_get_current_buf()
  local dir_ok, current_dir = pcall(oil.get_current_dir, bufnr)
  if not dir_ok or not current_dir then
    return {}
  end

  local files = {}
  local mode = vim.fn.mode()
  if is_visual_mode(mode) then
    local start_line = vim.fn.getpos("v")[2]
    local end_line = vim.fn.getpos(".")[2]
    if start_line > end_line then
      start_line, end_line = end_line, start_line
    end
    for line = start_line, end_line do
      local entry_ok, entry = pcall(oil.get_entry_on_line, bufnr, line)
      if entry_ok and entry and entry.name and entry.name ~= "." and entry.name ~= ".." then
        table.insert(files, current_dir .. entry.name)
      end
    end
    exit_visual_mode()
    return files
  end

  local entry_ok, entry = pcall(oil.get_cursor_entry)
  if entry_ok and entry and entry.name and entry.name ~= "." and entry.name ~= ".." then
    return { current_dir .. entry.name }
  end
  return {}
end

---@return string[]
local function get_minifiles_files()
  local ok, mini_files = pcall(require, "mini.files")
  if not ok then
    return {}
  end

  local bufnr = vim.api.nvim_get_current_buf()
  local entry_ok, entry = pcall(mini_files.get_fs_entry, bufnr)
  if entry_ok and entry and entry.path and entry.path ~= "" then
    local real_path = entry.path:gsub("^minifiles://[^/]*/", "")
    if vim.fn.filereadable(real_path) == 1 or vim.fn.isdirectory(real_path) == 1 then
      return { real_path }
    end
  end
  return {}
end

---@return string[]
local function get_tree_files()
  local ft = vim.bo.filetype
  if ft == "neo-tree" then
    return get_neotree_files()
  elseif ft == "snacks_picker_list" then
    return get_snacks_picker_files()
  elseif ft == "NvimTree" then
    return get_nvim_tree_files()
  elseif ft == "oil" then
    return get_oil_files()
  elseif ft == "minifiles" then
    return get_minifiles_files()
  end
  return {}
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

---Smart focus/toggle Antigravity CLI terminal (focus if unfocused/hidden, hide if focused)
---@param opts? antigravity_cli.Config
function M.focus_terminal(opts)
  terminal.focus(opts)
end

---Close Antigravity CLI terminal
function M.close_terminal()
  terminal.close()
end

---Resume a previous Antigravity conversation (`agy --resume [id]`)
---@param conversation_id? string
---@param opts? antigravity_cli.Config
function M.resume_session(conversation_id, opts)
  if terminal.is_running() then
    vim.notify(
      "Antigravity CLI is already running. Focusing existing session (run :Antigravity close first to start a new one).",
      vim.log.levels.INFO
    )
    terminal.open(opts)
    return
  end
  local extra_args = { "--resume" }
  if conversation_id and conversation_id ~= "" then
    table.insert(extra_args, conversation_id)
  end
  terminal.open(opts, extra_args)
end

---Continue the most recent Antigravity conversation (`agy --continue`)
---@param opts? antigravity_cli.Config
function M.continue_session(opts)
  if terminal.is_running() then
    vim.notify(
      "Antigravity CLI is already running. Focusing existing session (run :Antigravity close first to start a new one).",
      vim.log.levels.INFO
    )
    terminal.open(opts)
    return
  end
  terminal.open(opts, { "--continue" })
end

---Send text to Antigravity CLI terminal (supports normal mode, visual selection, and command ranges)
---@param text? string
---@param opts? antigravity_cli.Config
---@param cmd_opts? table Command opts passed by nvim_create_user_command
function M.send_to_terminal(text, opts, cmd_opts)
  local mode = vim.fn.mode()
  local selected_text = text or ""

  if is_visual_mode(mode) then
    local lines = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = mode })
    selected_text = table.concat(lines, "\n")
    exit_visual_mode()

    vim.ui.input({ prompt = "Add a prompt to your selection (empty to skip): " }, function(input)
      if input ~= nil then
        if input ~= "" then
          selected_text = selected_text .. "\n> " .. input
        end
        terminal.send(selected_text, opts, { multi_line = true, submit = true, focus = true })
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
        terminal.send(selected_text, opts, { multi_line = true, submit = true, focus = true })
      end
    end)
  else
    if selected_text == "" then
      vim.ui.input({ prompt = "Send to Antigravity: " }, function(input)
        if input and input ~= "" then
          terminal.send(input, opts, { multi_line = true, submit = true, focus = true })
        end
      end)
    else
      terminal.send(selected_text, opts, { multi_line = true, submit = true, focus = true })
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
      terminal.send(selected_text, opts, { multi_line = true, submit = true, focus = true })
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
      terminal.send(final_output, opts, { multi_line = true, submit = true, focus = true })
    end
  end)
end

---Add specific file to session using @<filepath> without submitting, and focus CLI
---@param filepath string
---@param opts? antigravity_cli.Config
---@param start_line? integer
---@param end_line? integer
function M.add_file(filepath, opts, start_line, end_line)
  if not filepath or filepath == "" then
    vim.notify("No file path provided", vim.log.levels.ERROR)
    return
  end

  local resolved = resolve_path(filepath)
  local mention = format_mention(resolved, start_line, end_line) .. " "
  terminal.send(mention, opts, { multi_line = true, submit = false, focus = true })
end

---Add selected file(s) from a supported file tree explorer without submitting, and focus CLI
---@param opts? antigravity_cli.Config
function M.add_tree_files(opts)
  if not is_tree_buffer() then
    vim.notify("Not in a supported file tree buffer (" .. vim.bo.filetype .. ")", vim.log.levels.INFO)
    return
  end

  local files = get_tree_files()
  if not files or #files == 0 then
    vim.notify("No file selected in " .. vim.bo.filetype, vim.log.levels.INFO)
    return
  end

  local mentions = {}
  for _, path in ipairs(files) do
    table.insert(mentions, "@" .. resolve_path(path))
  end
  terminal.send(table.concat(mentions, " ") .. " ", opts, { multi_line = true, submit = false, focus = true })
end

---Add current file (or explicit path/range or tree selection) to CLI without submitting, and focus CLI
---@param opts? antigravity_cli.Config
---@param cmd_opts? table
---@param raw_args? string
function M.add_current_file(opts, cmd_opts, raw_args)
  if raw_args and vim.trim(raw_args) ~= "" then
    local parts = vim.split(vim.trim(raw_args), "%s+")
    local resolved = resolve_path(parts[1])
    local start_line = parts[2] and tonumber(parts[2]) or nil
    local end_line = parts[3] and tonumber(parts[3]) or nil

    if vim.fn.filereadable(resolved) == 0 and vim.fn.isdirectory(resolved) == 0 then
      vim.notify("File or directory does not exist: " .. resolved, vim.log.levels.ERROR)
      return
    end
    M.add_file(resolved, opts, start_line, end_line)
    return
  end

  if is_tree_buffer() then
    M.add_tree_files(opts)
    return
  end

  local filepath = get_absolute_path()
  if not filepath then
    vim.notify("No valid file in current buffer", vim.log.levels.INFO)
    return
  end

  local mode = vim.fn.mode()
  if is_visual_mode(mode) then
    local start_line = vim.fn.getpos("v")[2]
    local end_line = vim.fn.getpos(".")[2]
    if start_line > end_line then
      start_line, end_line = end_line, start_line
    end
    exit_visual_mode()
    M.add_file(filepath, opts, start_line, end_line)
  elseif cmd_opts and cmd_opts.range == 2 then
    M.add_file(filepath, opts, cmd_opts.line1, cmd_opts.line2)
  else
    M.add_file(filepath, opts)
  end
end

---Add visual selection (as @filepath#Lstart-Lend or raw text for unnamed buffers) without submitting, and focus CLI
---@param opts? antigravity_cli.Config
---@param cmd_opts? table
function M.send_selection(opts, cmd_opts)
  if is_tree_buffer() then
    M.add_tree_files(opts)
    return
  end

  local mode = vim.fn.mode()
  local start_line, end_line, lines

  if is_visual_mode(mode) then
    start_line = vim.fn.getpos("v")[2]
    end_line = vim.fn.getpos(".")[2]
    if start_line > end_line then
      start_line, end_line = end_line, start_line
    end
    lines = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = mode })
    exit_visual_mode()
  elseif cmd_opts and cmd_opts.range == 2 then
    start_line = cmd_opts.line1
    end_line = cmd_opts.line2
    lines = vim.api.nvim_buf_get_lines(0, start_line - 1, end_line, false)
  else
    M.add_current_file(opts, cmd_opts)
    return
  end

  local filepath = get_absolute_path()
  if filepath then
    M.add_file(filepath, opts, start_line, end_line)
  elseif lines and #lines > 0 then
    terminal.send(table.concat(lines, "\n") .. "\n", opts, { multi_line = true, submit = false, focus = true })
  else
    vim.notify("No selection to send", vim.log.levels.INFO)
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
