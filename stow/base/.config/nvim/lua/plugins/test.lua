return {
  {
    "nvim-neotest/neotest",
    cond = function() return not vim.g.vscode end,
    dependencies = {
      "nvim-neotest/nvim-nio",
      "nvim-lua/plenary.nvim",
      "antoinemadec/FixCursorHold.nvim",
      "nvim-treesitter/nvim-treesitter",
      "nvim-neotest/neotest-python",
    },
    opts = function()
      return {
        adapters = {
          require("neotest-python")({ runner = "pytest" }),
        },
      }
    end,
  },
}
