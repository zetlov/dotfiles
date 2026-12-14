local plugins_dir = assert(arg[1], "Neovim plugin directory is required")

local adapter_options
package.preload["neotest-python"] = function()
  return function(options)
    adapter_options = options
    return { name = "neotest-python" }
  end
end

local test_spec = dofile(plugins_dir .. "/test.lua")[1]
local test_options = type(test_spec.opts) == "function" and test_spec.opts() or test_spec.opts
assert(#test_options.adapters == 1, "neotest should receive one adapter in its array")
assert(test_options.adapters[1].name == "neotest-python", "neotest should receive the Python adapter")
assert(adapter_options.runner == "pytest", "Python tests should use pytest")

local formatter_spec = dofile(plugins_dir .. "/formatting.lua")[1]
local python_formatters = formatter_spec.opts.formatters_by_ft.python
assert(python_formatters[1] == "ruff_organize_imports", "Ruff should organize imports before formatting")
assert(python_formatters[2] == "ruff_format", "Ruff should format Python after organizing imports")

local lint_config
package.preload.lint = function()
  lint_config = {}
  return lint_config
end
_G.vim = {
  g = {},
  api = { nvim_create_autocmd = function() end },
}
dofile(plugins_dir .. "/linting.lua")[1].config()
assert(lint_config.linters_by_ft.python == nil, "Ruff LSP should own Python diagnostics")
assert(lint_config.linters_by_ft.lua[1] == "luacheck", "Lua linting should remain enabled")
assert(lint_config.linters_by_ft.tex[1] == "chktex", "LaTeX linting should remain enabled")

local dap = {
  listeners = { after = { event_initialized = {} }, before = { event_terminated = {}, event_exited = {} } },
  adapters = {},
  configurations = {},
}
local python_handler
package.preload.dap = function() return dap end
package.preload.dapui = function() return { setup = function() end } end
package.preload["nvim-dap-virtual-text"] = function() return { setup = function() end } end
package.preload["mason-nvim-dap"] = function()
  return {
    setup = function(options)
      python_handler = options.handlers.python
    end,
    default_setup = function(config) dap.configurations.python = config.configurations end,
  }
end
package.preload["dap.utils"] = function() return { pick_process = function() end } end
vim.env = { VIRTUAL_ENV = "/first/venv" }
vim.fn = {
  sign_define = function() end,
  getcwd = function() return "/tmp" end,
  has = function() return 0 end,
  exepath = function() return "/usr/bin/python3" end,
}
dofile(plugins_dir .. "/debug.lua")[1].config()
assert(type(python_handler) == "function", "Python DAP setup should register an install handler")
python_handler({ name = "python", configurations = { { name = "Python: Launch file", pythonPath = "/old/python" } } })
local python_path = dap.configurations.python[1].pythonPath
assert(type(python_path) == "function", "Python debugger should resolve the interpreter at launch")
assert(python_path() == "/first/venv/bin/python", "Python debugger should use the selected venv")
vim.env.VIRTUAL_ENV = "/second/venv"
assert(python_path() == "/second/venv/bin/python", "Python debugger should follow venv changes")
vim.env.VIRTUAL_ENV = nil
vim.env.CONDA_PREFIX = "/conda/env"
assert(python_path() == "/conda/env/bin/python", "Python debugger should use the selected conda env")
vim.env.CONDA_PREFIX = nil
assert(python_path() == "/usr/bin/python3", "Python debugger should use PATH without a selected venv")
vim.env.VIRTUAL_ENV = "/windows/venv"
vim.fn.has = function() return 1 end
assert(python_path() == "/windows/venv/Scripts/python.exe", "Python debugger should use Windows venv paths")
