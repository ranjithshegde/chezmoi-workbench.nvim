local cli = require("chezmoi_workbench.cli")
local entries = require("chezmoi_workbench.entries")
local folder_review = require("chezmoi_workbench.folder_review")
local management = require("chezmoi_workbench.management")
local review = require("chezmoi_workbench.review")
local source_git = require("chezmoi_workbench.source_git")
local unmanaged = require("chezmoi_workbench.unmanaged")
local view = require("chezmoi_workbench.view")

local M = {}

local function open_template(entry, focus_source, callback)
  review.open_template(entry, cli, function(session, err, controller)
    if not session then
      vim.notify("Chezmoi Workbench: " .. tostring(err), vim.log.levels.ERROR)
    elseif focus_source then
      controller.open_source()
    end
    if callback then
      callback(session, controller)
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

    local view_state

    local function index_of(entry)
      for index, item in ipairs(result.items) do
        if item == entry then
          return index
        end
      end
    end

    local function open_review(index, previous, on_failure, focus_source)
      local entry = result.items[index]

      local function after_open(session, controller)
        if not session then
          if on_failure then
            on_failure()
          end
          return
        end

        local moving = false
        local function move(direction)
          if moving or session.disposed then
            return
          end

          local next_index = index + direction
          while
            result.items[next_index]
            and (
              not result.items[next_index].eligible
              or result.items[next_index].kind == "directory"
            )
          do
            next_index = next_index + direction
          end
          if not result.items[next_index] then
            vim.notify(
              "Chezmoi Workbench: no "
                .. (direction > 0 and "next" or "previous")
                .. " reviewable file",
              vim.log.levels.INFO
            )
            return
          end

          moving = true
          open_review(next_index, session, function()
            moving = false
          end)
        end

        local buffers = { session.left_buf, session.right_buf }
        if controller then
          buffers[#buffers + 1] = controller.source_buf
        end
        for _, buf in ipairs(buffers) do
          session:set_buffer_keymap("n", buf, "]f", function()
            move(1)
          end, { silent = true, desc = "Next changed chezmoi file" })
          session:set_buffer_keymap("n", buf, "[f", function()
            move(-1)
          end, { silent = true, desc = "Previous changed chezmoi file" })
        end

        if previous and not previous.disposed then
          previous:close()
        end
        if view_state and vim.api.nvim_win_is_valid(view_state.win) then
          vim.api.nvim_win_set_cursor(view_state.win, { view_state.row_for_item(index), 0 })
        end
      end

      if entry.kind == "template" then
        open_template(entry, focus_source, after_open)
      else
        local session, err = review.open(entry)
        if not session then
          vim.notify("Chezmoi Workbench: " .. tostring(err), vim.log.levels.ERROR)
        end
        after_open(session)
      end
    end

    view_state = view.open(result.items, {
      review = function(entry)
        if entry.kind == "directory" then
          folder_review.open(entry, cli, function(folder, err)
            if not folder then
              vim.notify("Chezmoi Workbench: " .. tostring(err), vim.log.levels.ERROR)
            end
          end)
          return
        end
        local index = index_of(entry)
        if index then
          open_review(index)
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
        if entry.kind == "directory" then
          vim.notify(
            "Chezmoi Workbench: open the folder and select a file to apply",
            vim.log.levels.INFO
          )
          return
        end
        run_management("apply", entry)
      end,
      update_source = function(entry)
        if entry.kind == "directory" then
          vim.notify(
            "Chezmoi Workbench: open the folder and select a file to update",
            vim.log.levels.INFO
          )
          return
        end
        if entry.kind == "template" then
          local index = index_of(entry)
          if index then
            open_review(index, nil, nil, true)
          end
        else
          run_management("update_source", entry)
        end
      end,
      forget = function(entry)
        if entry.kind == "directory" then
          vim.notify("Chezmoi Workbench: select an individual file to forget", vim.log.levels.INFO)
          return
        end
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
