return {
  {
    "mfussenegger/nvim-dap",
    cond = function() return not vim.g.vscode end,
    dependencies = {
      -- UI
      {
        "rcarriga/nvim-dap-ui",
        dependencies = { "nvim-neotest/nvim-nio" }, -- dap-ui必須
      },
      -- 変数の値をvirtual text表示
      { "theHamsta/nvim-dap-virtual-text" },

      -- mason連携（デバッガのインストール＆プリセット設定）
      {
        "jay-babu/mason-nvim-dap.nvim",
        dependencies = { "williamboman/mason.nvim" },
      },
    },
    config = function()
      local dap = require("dap")
      local dapui = require("dapui")

      -- 見た目（好みで変えてOK）
      vim.fn.sign_define("DapBreakpoint", { text = "●", texthl = "DiagnosticError" })
      vim.fn.sign_define("DapStopped", { text = "▶", texthl = "DiagnosticWarn", linehl = "Visual" })
      vim.fn.sign_define("DapBreakpointRejected", { text = "○", texthl = "DiagnosticHint" })

      -- dap-ui
      dapui.setup()

      -- セッション開始/終了でUIを自動開閉（定番）
      dap.listeners.after.event_initialized["dapui_config"] = function()
        dapui.open()
      end
      dap.listeners.before.event_terminated["dapui_config"] = function()
        dapui.close()
      end
      dap.listeners.before.event_exited["dapui_config"] = function()
        dapui.close()
      end

      -- virtual text（標準はこれで十分）
      require("nvim-dap-virtual-text").setup({
        commented = true,
      })

      local function python_path()
        local venv = vim.env.VIRTUAL_ENV or vim.env.CONDA_PREFIX
        if venv and venv ~= "" then
          local executable = vim.fn.has("win32") == 1 and "Scripts/python.exe" or "bin/python"
          return venv .. "/" .. executable
        end
        local python = vim.fn.exepath("python3")
        if python == "" then
          python = vim.fn.exepath("python")
        end
        assert(python ~= "", "Python interpreter not found in PATH")
        return python
      end

      require("mason-nvim-dap").setup({
        ensure_installed = { "python" },
        handlers = {
          python = function(config)
            for _, configuration in ipairs(config.configurations or {}) do
              configuration.pythonPath = python_path
            end
            require("mason-nvim-dap").default_setup(config)
          end,
        },
      })

      dap.adapters.gdb = {
        type = "executable",
        command = "gdb",
        args = { "--interpreter=dap", "--eval-command", "set print pretty on" },
      }

      local function pick_executable()
        return vim.fn.input("Executable: ", vim.fn.getcwd() .. "/build/", "file")
      end

      local native_configurations = {
        {
          name = "Launch executable",
          type = "gdb",
          request = "launch",
          program = pick_executable,
          cwd = "${workspaceFolder}",
          stopAtBeginningOfMainSubprogram = false,
        },
        {
          name = "Attach to process",
          type = "gdb",
          request = "attach",
          program = pick_executable,
          pid = require("dap.utils").pick_process,
          cwd = "${workspaceFolder}",
        },
      }

      dap.configurations.c = native_configurations
      dap.configurations.cpp = native_configurations
    end,
  },
}
