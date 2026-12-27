local M = {}

local health = vim.health or require("health")

function M.check()
  health.start("Antigravity CLI Dependencies")
  local options = require("antigravity_cli").options

  if vim.fn.executable(options.cmd) == 1 then
    local version_output = vim.fn.systemlist({ options.cmd, "--version" })
    if version_output and vim.v.shell_error == 0 and #version_output > 0 then
      local version_str = vim.trim(version_output[#version_output]:gsub("\x1b%[.-m", ""))
      local ok, version = pcall(vim.version.parse, version_str)
      if ok and version then
        health.ok(string.format("%s v%d.%d.%d found", options.cmd, version.major, version.minor, version.patch))
      else
        health.ok(string.format("%s found (%s)", options.cmd, version_str))
      end
    else
      health.warn("Found executable '" .. options.cmd .. "', but could not determine version.")
    end
  else
    health.error("Executable '" .. options.cmd .. "' not found in PATH.", {
      "Install via Homebrew: brew install --cask antigravity-cli",
    })
  end

  local has_snacks = pcall(require, "snacks")
  if has_snacks then
    health.ok("snacks.nvim plugin found")
  else
    health.error("snacks.nvim plugin not found", {
      "Install folke/snacks.nvim using your plugin manager",
    })
  end

  health.start("Optional Features")

  if options.auto_reload then
    if not vim.o.autoread then
      health.warn("auto_reload enabled, but 'autoread' is off.", {
        "Run ':set autoread' or add 'vim.o.autoread = true' to your config.",
      })
    else
      health.ok("auto_reload enabled and 'autoread' is set.")
    end
  else
    health.info("auto_reload disabled.")
  end

  if vim.fn.has("clipboard") == 1 then
    health.ok("System clipboard support (optional)")
  else
    health.info("No system clipboard support (optional)")
  end
end

return M
