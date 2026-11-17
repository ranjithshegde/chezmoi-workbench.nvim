local cli = require("chezmoi_workbench.cli")
local entries = require("chezmoi_workbench.entries")
local management = require("chezmoi_workbench.management")
local review = require("chezmoi_workbench.review")
local source_git = require("chezmoi_workbench.source_git")
local unmanaged = require("chezmoi_workbench.unmanaged")
local view = require("chezmoi_workbench.view")

local M = {}

local function open_template(entry, focus_source)
  review.open_template(entry, cli, function(session, err, controller)
    if not session then
      vim.notify("Chezmoi Workbench: " .. tostring(err), vim.log.levels.ERROR)
    elseif focus_source then
      controller.open_source()
    end
  end)
end

local function run_management(action, entry)
  management[action](entry, cli, function(success, err)
    if success then
      M.open()
    elseif err ~= "Cancelled" then
      vim.notify("Chezmoi Workbench: " .. tostring(err), vim.log.levels.ERROR)
    end
  end)
end

function M.open_git(kind)
  source_git.open(kind or "menu", cli, function(success, err)
    if not success then
      vim.notify("Chezmoi Workbench: " .. tostring(err), vim.log.levels.ERROR)
    end
  end)
end

function M.sync_git(kind)
  source_git.sync(kind, cli, function(success, message)
    if success then
      vim.notify("Chezmoi Workbench: source Git " .. kind .. " completed", vim.log.levels.INFO)
    elseif message ~= "Cancelled" then
      vim.notify("Chezmoi Workbench: " .. tostring(message), vim.log.levels.ERROR)
    end
  end)
end

function M.open_untracked(path)
  if not path or path == "" then
    vim.ui.input(
      { prompt = "Browse untracked files under: ", default = vim.fn.expand("~") },
      function(answer)
        if answer and answer ~= "" then
          M.open_untracked(answer)
        end
      end
    )
    return
  end

  local scope = vim.fs.normalize(vim.fn.expand(path))
  local state, err = unmanaged.open(scope, cli, function()
    entries.load(cli, function(result)
      if result.error then
        vim.notify("Chezmoi Workbench: " .. result.error, vim.log.levels.ERROR)
        return
      end

      view.update_existing(result.items)
    end)
  end)
  if not state then
    vim.notify("Chezmoi Workbench: " .. tostring(err), vim.log.levels.ERROR)
  end
end

function M.open()
  entries.load(cli, function(result)
    if result.error then
      vim.notify("Chezmoi Workbench: " .. result.error, vim.log.levels.ERROR)
      return
    end

    view.open(result.items, {
      review = function(entry)
        if entry.kind == "template" then
          open_template(entry, false)
          return
        end

        local session, err = review.open(entry)
        if not session then
          vim.notify("Chezmoi Workbench: " .. tostring(err), vim.log.levels.ERROR)
        end
      end,
      refresh = M.open,
      git = M.open_git,
      pull = function()
        M.sync_git("pull")
      end,
      push = function()
        M.sync_git("push")
      end,
      untracked = M.open_untracked,
      apply = function(entry)
        run_management("apply", entry)
      end,
      update_source = function(entry)
        if entry.kind == "template" then
          open_template(entry, true)
        else
          run_management("update_source", entry)
        end
      end,
      forget = function(entry)
        run_management("forget", entry)
      end,
    })
  end)
end

function M.setup(opts)
  cli.setup(opts)
  vim.api.nvim_create_user_command("ChezmoiWorkbench", M.open, { force = true })
  vim.api.nvim_create_user_command("ChezmoiWorkbenchGit", function()
    M.open_git("menu")
  end, { force = true })
  vim.api.nvim_create_user_command("ChezmoiWorkbenchUntracked", function(args)
    M.open_untracked(args.args)
  end, { nargs = "?", complete = "dir", force = true })
  vim.api.nvim_create_user_command("ChezmoiWorkbenchPull", function()
    M.sync_git("pull")
  end, { force = true })
  vim.api.nvim_create_user_command("ChezmoiWorkbenchPush", function()
    M.sync_git("push")
  end, { force = true })
end

return M
