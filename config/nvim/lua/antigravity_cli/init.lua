local M = {}

---@class antigravity_cli.Config: snacks.terminal.Opts
---@field auto_reload? boolean Automatically reload buffers changed by Antigravity CLI (requires vim.o.autoread = true)
---@field cmd? string Executable command for Antigravity CLI
---@field args? string[] Command-line arguments passed to agy
---@field win? snacks.win.Config
---@field picker_cfg? snacks.picker.layout.Config
M.defaults = {
  auto_reload = false,
  cmd = "agy",
  args = {},
  win = {
    wo = { winbar = "Antigravity" },
    style = "antigravity_cli",
    position = "right",
  },
  picker_cfg = {
    preset = "vscode",
  },
}

---@type antigravity_cli.Config
M.options = vim.deepcopy(M.defaults)

local commands = {
  health = {
    doc = "Run antigravity-cli health check",
    impl = function()
      require("antigravity_cli.api").health_check()
    end,
  },
  toggle = {
    doc = "Toggle Antigravity CLI terminal",
    impl = function()
      require("antigravity_cli.api").toggle_terminal()
    end,
  },
  focus = {
    doc = "Focus Antigravity CLI terminal (hides if already focused)",
    impl = function()
      require("antigravity_cli.api").focus_terminal()
    end,
  },
  close = {
    doc = "Close Antigravity CLI terminal",
    impl = function()
      require("antigravity_cli.api").close_terminal()
    end,
  },
  resume = {
    doc = "Resume a previous Antigravity conversation",
    impl = function(input)
      require("antigravity_cli.api").resume_session(input)
    end,
  },
  continue = {
    doc = "Continue the most recent Antigravity conversation",
    impl = function()
      require("antigravity_cli.api").continue_session()
    end,
  },
  ask = {
    doc = "Ask a question",
    impl = function(input, cmd_opts)
      require("antigravity_cli.api").send_to_terminal(input, nil, cmd_opts)
    end,
  },
  add_file = {
    doc = "Add current file to Antigravity CLI prompt without submitting",
    impl = function(input, cmd_opts)
      require("antigravity_cli.api").add_current_file(nil, cmd_opts, input)
    end,
  },
  send = {
    doc = "Add visual selection to Antigravity CLI prompt without submitting",
    impl = function(_, cmd_opts)
      require("antigravity_cli.api").send_selection(nil, cmd_opts)
    end,
  },
  tree_add = {
    doc = "Add selected file(s) from file tree without submitting",
    impl = function()
      require("antigravity_cli.api").add_tree_files()
    end,
  },
  diagnostics = {
    doc = "Send current buffer diagnostics",
    impl = function()
      require("antigravity_cli.api").send_diagnostics_with_prompt()
    end,
  },
  buffer = {
    doc = "Send current buffer contents with optional prompt",
    impl = function()
      require("antigravity_cli.api").send_buffer_with_prompt()
    end,
  },
  command = {
    doc = "Show Antigravity slash commands",
    impl = function()
      require("antigravity_cli.api").open_command_picker()
    end,
  },
}

function M.menu()
  local items = {}
  local longest_cmd = 0
  local original_win = vim.api.nvim_get_current_win()
  local original_buf = vim.api.nvim_get_current_buf()

  local wrapped_commands = {}
  for name, cmd in pairs(commands) do
    local new_cmd = vim.deepcopy(cmd)
    new_cmd.impl = function()
      if vim.api.nvim_win_is_valid(original_win) then
        vim.api.nvim_set_current_win(original_win)
      end
      if vim.api.nvim_buf_is_valid(original_buf) then
        vim.api.nvim_set_current_buf(original_buf)
      end
      cmd.impl()
    end
    wrapped_commands[name] = new_cmd
  end

  for name, cmd in pairs(wrapped_commands) do
    table.insert(items, {
      text = name,
      description = cmd.doc,
      category = "command",
      name = name,
    })
    longest_cmd = math.max(longest_cmd, #name)
  end

  table.sort(items, function(a, b)
    return a.name < b.name
  end)

  longest_cmd = longest_cmd + 2

  require("snacks.picker")({
    items = items,
    layout = M.options.picker_cfg,
    format = function(item)
      return {
        { ("%-" .. longest_cmd .. "s"):format(item.text), "Function" },
        { " " .. item.description, "Comment" },
      }
    end,
    prompt = "Antigravity Commands > ",
    confirm = function(picker_instance, item)
      picker_instance:close()
      if item then
        wrapped_commands[item.name].impl()
      end
    end,
  })
end

local function load_command(args, cmd_opts)
  local cmd = args[1]
  if commands[cmd] then
    local rest = vim.list_slice(args, 2)
    local text = #rest > 0 and table.concat(rest, " ") or nil
    commands[cmd].impl(text, cmd_opts)
  else
    vim.notify("Invalid Antigravity command: " .. (cmd or ""), vim.log.levels.INFO)
  end
end

local function register_command()
  vim.api.nvim_create_user_command("Antigravity", function(cmd_opts)
    if #cmd_opts.fargs == 0 then
      M.menu()
    else
      load_command(cmd_opts.fargs, cmd_opts)
    end
  end, {
    desc = "Antigravity CLI command interface",
    nargs = "*",
    range = true,
    complete = function(arg_lead, line)
      local parts = vim.split(line:gsub("%s+", " "), " ")
      if #parts == 3 and parts[2] == "add_file" then
        return vim.fn.getcompletion(arg_lead, "file")
      end
      if #parts > 2 then
        return {}
      end
      local matches = {}
      for key in pairs(commands) do
        if key:find(arg_lead, 1, true) == 1 then
          table.insert(matches, key)
        end
      end
      table.sort(matches)
      return matches
    end,
  })
end

---@param opts? antigravity_cli.Config
function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})

  local ok_snacks, snacks = pcall(require, "snacks")
  if ok_snacks and snacks.config and snacks.config.style then
    snacks.config.style("antigravity_cli", {})
  end

  register_command()

  if M.options.auto_reload then
    if not vim.o.autoread then
      vim.notify_once(
        "antigravity-cli: auto-reload disabled because the 'autoread' option is off.\n"
          .. "Run :set autoread (or add vim.o.autoread = true) to enable live-reload.",
        vim.log.levels.WARN,
        { title = "antigravity-cli" }
      )
    else
      local grp = vim.api.nvim_create_augroup("AntigravityAutoRefresh", { clear = true })
      vim.api.nvim_create_autocmd({ "FocusGained", "BufEnter", "CursorHold", "CursorHoldI", "TermClose" }, {
        group = grp,
        pattern = "*",
        callback = function()
          if vim.fn.mode():match("[ciR!t]") == nil and vim.fn.getcmdwintype() == "" then
            vim.cmd("checktime")
          end
        end,
        desc = "Reload buffer if the underlying file was changed by Antigravity CLI",
      })
    end
  end
end

M.api = setmetatable({}, {
  __index = function(_, key)
    return require("antigravity_cli.api")[key]
  end,
})

return M
