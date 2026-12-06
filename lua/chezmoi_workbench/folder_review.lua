local M = {}
local management = require("chezmoi_workbench.management")
local review = require("chezmoi_workbench.review")
local unmanaged = require("chezmoi_workbench.unmanaged")

local function remove_snapshot(root, archive)
  if root then
    vim.fn.delete(root, "rf")
  end
  if archive then
    vim.fn.delete(archive)
  end
end

local function render_snapshot(entry, cli, callback)
  local root = vim.fn.tempname() .. "-chezmoi-folder"
  local archive = root .. ".tar"
  vim.fn.mkdir(root, "p")

  cli.run(
    { "archive", "--format=tar", "--output", archive, "--", entry.destination },
    {},
    function(result)
      if result.code ~= 0 then
        remove_snapshot(root, archive)
        callback(nil, (result.stderr or "chezmoi archive failed"):gsub("%s+$", ""))
        return
      end

      vim.system({ "tar", "-xf", archive, "-C", root }, { text = true }, function(extracted)
        vim.schedule(function()
          if extracted.code ~= 0 then
            remove_snapshot(root, archive)
            callback(nil, (extracted.stderr or "tar failed"):gsub("%s+$", ""))
            return
          end

          local target = vim.fs.joinpath(root, entry.relative)
          local target_stat = vim.uv.fs_lstat(target)
          if not target_stat or target_stat.type ~= "directory" then
            remove_snapshot(root, archive)
            callback(nil, "Chezmoi archive did not contain the selected directory")
            return
          end

          callback({ root = root, archive = archive, target = target })
        end)
      end)
    end
  )
end

local function notify_error(message)
  if message and message ~= "Cancelled" then
    vim.notify("Chezmoi Workbench: " .. message, vim.log.levels.ERROR)
  end
end

local function selected_managed_file(folder, cli, callback)
  local row = folder:row_under_cursor()
  if not row or row.kind == "directory" or not row.rel then
    callback(nil, "Select a managed file")
    return
  end

  local destination = vim.fs.joinpath(folder.right_root, row.rel)
  cli.run({ "managed", "--format=json", "--path-style=all" }, {}, function(result)
    if result.code ~= 0 then
      callback(nil, (result.stderr or "chezmoi managed failed"):gsub("%s+$", ""))
      return
    end

    local ok, inventory = pcall(vim.json.decode, result.stdout)
    if not ok or type(inventory) ~= "table" then
      callback(nil, "chezmoi managed returned invalid JSON")
      return
    end

    for relative, mapping in pairs(inventory) do
      if mapping.absolute == destination then
        local source = mapping.sourceAbsolute
        local stat = source and vim.uv.fs_lstat(source)
        if not stat or stat.type ~= "file" then
          callback(nil, "Selected target has no regular source file")
          return
        end

        local template = mapping.sourceRelative and mapping.sourceRelative:sub(-5) == ".tmpl"
        callback({
          source = source,
          destination = destination,
          relative = relative,
          kind = template and "template" or "file",
          eligible = true,
        })
        return
      end
    end

    callback(nil, "Selected file is not managed by chezmoi")
  end)
end

local function attach_actions(folder, entry, cli)
  local keyhelp = require("diffbandit.util.keyhelp")

  function folder:refresh_snapshot()
    render_snapshot(entry, cli, function(snapshot, err)
      if self.disposed then
        if snapshot then
          remove_snapshot(snapshot.root, snapshot.archive)
        end
        return
      end
      if not snapshot then
        notify_error(err)
        return
      end

      self.snapshots[#self.snapshots + 1] = snapshot
      self.left_root = snapshot.target
      self:refresh()
    end)
  end

  local function track()
    local row = folder:row_under_cursor()
    if not row or row.left or not row.right or row.right.kind ~= "file" then
      vim.notify("Chezmoi Workbench: select a live-only regular file to track", vim.log.levels.INFO)
      return
    end

    unmanaged.add({ path = row.right.path, eligible = true }, cli, function(ok, err)
      if ok then
        folder:refresh_snapshot()
      else
        notify_error(err)
      end
    end)
  end

  local function stage()
    selected_managed_file(folder, cli, function(selected, err)
      if not selected then
        notify_error(err)
        return
      end

      cli.source_path(function(root, source_error)
        if not root then
          notify_error(source_error)
          return
        end

        local relative = vim.fs.relpath(root, selected.source)
        if not relative then
          notify_error("Selected source is outside the chezmoi source directory")
          return
        end

        vim.system({ "git", "-C", root, "add", "--", relative }, { text = true }, function(result)
          vim.schedule(function()
            if result.code == 0 then
              vim.notify("Chezmoi Workbench: staged " .. relative, vim.log.levels.INFO)
            else
              notify_error((result.stderr or "git add failed"):gsub("%s+$", ""))
            end
          end)
        end)
      end)
    end)
  end

  local function apply()
    selected_managed_file(folder, cli, function(selected, err)
      if not selected then
        notify_error(err)
        return
      end

      management.apply(selected, cli, function(ok, action_error)
        if ok then
          folder:refresh_snapshot()
        else
          notify_error(action_error)
        end
      end)
    end)
  end

  local function update_source()
    selected_managed_file(folder, cli, function(selected, err)
      if not selected then
        notify_error(err)
        return
      end

      if selected.kind == "template" then
        review.open_template(selected, cli, function(session, review_error, controller)
          if session then
            controller.open_source()
          else
            notify_error(review_error)
          end
        end)
        return
      end

      management.update_source(selected, cli, function(ok, action_error)
        if ok then
          folder:refresh_snapshot()
        else
          notify_error(action_error)
        end
      end)
    end)
  end

  for _, buf in ipairs({ folder.left_buf, folder.right_buf }) do
    local function action_opts(section, desc)
      return keyhelp.opts(buf, section, desc, { buffer = buf, silent = true })
    end

    vim.keymap.set(
      "n",
      "a",
      track,
      action_opts("Folder", "Track selected live-only file with chezmoi")
    )
    vim.keymap.set("n", "S", stage, action_opts("Folder", "Stage selected chezmoi source file"))
    vim.keymap.set("n", "A", apply, action_opts("Folder", "Apply selected chezmoi file to live"))
    vim.keymap.set(
      "n",
      "U",
      update_source,
      action_opts("Folder", "Update selected chezmoi source from live")
    )
    vim.keymap.set("n", "R", function()
      folder:refresh_snapshot()
    end, action_opts("Folder", "Rebuild rendered chezmoi folder and compare again"))
  end
end

function M.open(entry, cli, callback)
  local source_stat = entry and entry.source and vim.uv.fs_lstat(entry.source)
  local live_stat = entry and entry.destination and vim.uv.fs_lstat(entry.destination)
  if
    not entry
    or entry.kind ~= "directory"
    or not source_stat
    or source_stat.type ~= "directory"
    or not live_stat
    or live_stat.type ~= "directory"
  then
    callback(nil, "Source and live must both be directories")
    return
  end

  render_snapshot(entry, cli, function(snapshot, snapshot_error)
    if not snapshot then
      callback(nil, snapshot_error)
      return
    end

    local loaded, diffbandit = pcall(require, "diffbandit")
    if not loaded then
      pcall(vim.cmd, "packadd diffbandit.nvim")
      loaded, diffbandit = pcall(require, "diffbandit")
    end
    if not loaded or type(diffbandit.folder_diff) ~= "function" then
      remove_snapshot(snapshot.root, snapshot.archive)
      callback(nil, "DiffBandit folder view is not available")
      return
    end

    local ok, folder, err = pcall(diffbandit.folder_diff, snapshot.target, entry.destination)
    if not ok or not folder then
      remove_snapshot(snapshot.root, snapshot.archive)
      callback(nil, ok and err or tostring(folder))
      return
    end

    folder.snapshots = { snapshot }
    local dispose = folder.dispose
    folder.dispose = function(self)
      dispose(self)
      for _, saved in ipairs(self.snapshots) do
        remove_snapshot(saved.root, saved.archive)
      end
    end
    attach_actions(folder, entry, cli)
    callback(folder)
  end)
end

return M
