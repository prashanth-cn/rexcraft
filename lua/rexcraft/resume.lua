-- rexcraft/resume.lua — program resume rules for agy, omp, droid, nvim, detected TUIs and dev servers

local util = require("rexcraft.util")

local M = {}

function M.setup()
  -- 1. Antigravity CLI (agy) via OSC 7577 hook (rexcraft agy-plugin)
  if util.cfg.resume.agy == true then
    rex.set("resume.trust.agy", {
      command = { "agy", "--conversation", rex.match.uuid },
      dir = "~",
      flags = {
        ["--model"]         = { "keep", values = 1 },
        ["--mode"]          = { "keep", values = 1 },
        ["--effort"]        = { "keep", values = 1 },
        ["--agent"]         = { "keep", values = 1 },
        ["--project"]       = { "keep", values = 1 },
        ["--add-dir"]       = { "keep", values = 1 },
        ["--settings"]      = { "keep", values = 1 },
        ["--sandbox"]       = "keep",
        ["--remote-agent"]  = "keep",
        ["--remote-control"]= "keep",
        -- Drop one-shot / resume selector flags because --conversation handles resumption
        ["--continue"]           = "drop",
        ["-c"]                   = "drop",
        ["--resume"]             = { "drop", values = 1 },
        ["-r"]                   = { "drop", values = 1 },
        ["--new-project"]        = "drop",
        ["--log-file"]           = { "drop", values = 1 },
        ["--prompt-interactive"] = { "drop", values = 1 },
        ["-i"]                   = { "drop", values = 1 },
        -- Refuse non-interactive print runs & dangerous skip-permissions
        ["--print"]                        = "refuse",
        ["-p"]                             = "refuse",
        ["--prompt"]                       = "refuse",
        ["--output-format"]                = "refuse",
        ["--input-format"]                 = "refuse",
        ["--json-schema"]                  = "refuse",
        ["--print-timeout"]                = "refuse",
        ["--disable-slash-commands"]       = "refuse",
        ["--dangerously-skip-permissions"] = "drop",
      },
    })
  end

  -- 2. Neovim saved sessions (paired with optional SessionWritePost OSC 7577 autocmd)
  if util.cfg.resume.nvim == true then
    rex.set("resume.trust.nvim", {
      command = { "nvim", "-S", rex.match.under("~/.local/state/nvim/sessions") },
    })
  end

  -- 3. Detected programs (no OSC 7577 required)
  if util.cfg.resume.lazygit == true then
    rex.set("resume.trust.lazygit", {
      command = { "lazygit" },
      dir = util.cfg.projects_dir,
      detect = true,
    })
  end

  if util.cfg.resume.htop == true then
    rex.set("resume.trust.htop", {
      command = { "htop" },
      detect = true,
    })
  end

  if util.cfg.resume.omp == true then
    rex.set("resume.trust.omp", { command = { "omp", "--resume", rex.match.uuid }, dir = "~" })
  end

  if util.cfg.resume.droid == true then
    rex.set("resume.trust.droid", { command = { "droid", "--resume", rex.match.uuid }, dir = "~" })
  end

  -- Resume Vite / dev servers inside the projects dir
  if util.cfg.resume.npm_dev == true then
    rex.set("resume.trust.npm_dev", {
      command = { "npm run dev" },
      run = { "npm", "run", "dev" },
      dir = util.cfg.projects_dir,
      detect = true,
    })
  end
end

return M
