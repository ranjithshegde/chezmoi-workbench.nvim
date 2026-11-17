local file_safety = require("chezmoi_workbench.file_safety")

local M = {}
local HIGHLIGHTS = vim.api.nvim_create_namespace("chezmoi-workbench-untracked")
local FIRST_ITEM_ROW = 6

function M.scan(directory, cli, callback)
  local stat = directory and vim.uv.fs_lstat(directory)
  if not stat or stat.type ~= "directory" then
    callback(nil, "Choose an existing directory")
    return
  end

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

    local managed = {}
    for _, mapping in pairs(inventory) do
      managed[mapping.absolute] = true
    end

    local items = {}
    for name in vim.fs.dir(directory) do
      local path = vim.fs.joinpath(directory, name)
      local entry_stat = vim.uv.fs_lstat(path)

      if entry_stat and (entry_stat.type == "directory" or not managed[path]) then
        items[#items + 1] = {
          name = name,
          path = path,
          kind = entry_stat.type,
          eligible = entry_stat.type == "file",
          reason = entry_stat.type == "link" and "symlink" or nil,
        }
      end
    end

    table.sort(items, function(left, right)
      if (left.kind == "directory") ~= (right.kind == "directory") then
        return left.kind == "directory"
      end
      return left.name < right.name
    end)

    callback(items)
  end)
end

function M.add(item, cli, callback)
  local stat = item and item.path and vim.uv.fs_lstat(item.path)
  if not item or not item.eligible or not stat or stat.type ~= "file" then
    callback(false, "Only regular untracked files can be added")
    return
  end

  if file_safety.text_state(item.path) ~= true then
    callback(false, "Only readable text files can be added")
    return
  end

  local buf = vim.fn.bufnr(item.path)
  if buf ~= -1 and vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].modified then
    callback(false, "Save or discard the modified file buffer before tracking it")
    return
  end

  vim.ui.select({ "Track this file", "Cancel" }, {
    prompt = "Add to chezmoi: " .. item.path,
  }, function(choice)
    if choice ~= "Track this file" then
      callback(false, "Cancelled")
      return
    end

    local directory = vim.fs.dirname(item.path)
    M.scan(directory, cli, function(items, scan_error)
      if not items then
        callback(false, scan_error)
        return
      end

      local still_untracked = false
      for _, current in ipairs(items) do
        if current.path == item.path and current.eligible then
          still_untracked = true
          break
        end
      end

      if not still_untracked then
        callback(false, "File is no longer an untracked regular file")
        return
      end

      if file_safety.text_state(item.path) ~= true then
        callback(false, "File is no longer readable text; refresh and try again")
        return
      end

      cli.run({ "add", "--recursive=false", "--no-tty", "--", item.path }, {}, function(result)
        if result.code ~= 0 then
          callback(false, (result.stderr or "chezmoi add failed"):gsub("%s+$", ""))
          return
        end

        callback(true)
      end)
    end)
  end)
end

function M.open(scope, cli, on_added)
  local root = scope and vim.uv.fs_realpath(scope)
  local root_stat = root and vim.uv.fs_lstat(root)
  if not root_stat or root_stat.type ~= "directory" then
    return nil, "Choose an existing directory to browse"
  end

  vim.cmd("botright new")
  local buf = vim.api.nvim_get_current_buf()
  local win = vim.api.nvim_get_current_win()
  vim.api.nvim_buf_set_name(buf, "chezmoi-workbench://untracked/" .. buf)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "chezmoi-workbench-untracked"

  local state = {
    root = root,
    current = root,
    buf = buf,
    win = win,
    items = nil,
  }

  function state.row_for_item(index)
    return FIRST_ITEM_ROW + index - 1
  end

  local function render(items)
    if not vim.api.nvim_buf_is_valid(buf) then
      return
    end

    state.items = items
    local lines = {
      "Untracked files",
      "Scope: " .. root,
      "Directory: " .. state.current,
      "Enter open  a track file  h parent  r refresh  q close",
      "",
    }

    if #items == 0 then
      lines[#lines + 1] = "No untracked files here."
    else
      for _, item in ipairs(items) do
        local suffix = ""
        if item.kind == "directory" then
          suffix = "/"
        elseif item.reason then
          suffix = "  [" .. item.reason .. "]"
        end
        lines[#lines + 1] = item.name .. suffix
      end
    end

    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    vim.api.nvim_buf_clear_namespace(buf, HIGHLIGHTS, 0, -1)
    vim.api.nvim_buf_set_extmark(buf, HIGHLIGHTS, 0, 0, { end_col = #lines[1], hl_group = "Title" })
    vim.api.nvim_buf_set_extmark(
      buf,
      HIGHLIGHTS,
      3,
      0,
      { end_col = #lines[4], hl_group = "Comment" }
    )

    for index, item in ipairs(items) do
      local group = "DiagnosticWarn"
      if item.kind == "directory" then
        group = "Directory"
      elseif item.eligible then
        group = "Normal"
      end
      vim.api.nvim_buf_set_extmark(buf, HIGHLIGHTS, state.row_for_item(index) - 1, 0, {
        end_col = #lines[state.row_for_item(index)],
        hl_group = group,
      })
    end
  end

  function state.refresh()
    M.scan(state.current, cli, function(items, err)
      if not items then
        vim.notify("Chezmoi Workbench: " .. tostring(err), vim.log.levels.ERROR)
        return
      end
      render(items)
    end)
  end

  function state.current_item()
    local row = vim.api.nvim_win_get_cursor(0)[1]
    return state.items and state.items[row - FIRST_ITEM_ROW + 1]
  end

  function state.select()
    local item = state.current_item()
    if not item then
      return
    end

    if item.kind == "directory" then
      state.current = item.path
      state.refresh()
    elseif item.kind == "file" then
      vim.cmd("tabedit " .. vim.fn.fnameescape(item.path))
    else
      vim.notify("Chezmoi Workbench: " .. (item.reason or "unsupported entry"), vim.log.levels.INFO)
    end
  end

  function state.parent()
    if state.current ~= root then
      state.current = vim.fs.dirname(state.current)
      state.refresh()
    end
  end

  function state.add()
    local item = state.current_item()
    if not item then
      return
    end

    M.add(item, cli, function(success, err)
      if not success then
        if err ~= "Cancelled" then
          vim.notify("Chezmoi Workbench: " .. tostring(err), vim.log.levels.ERROR)
        end
        return
      end

      state.refresh()
      if on_added then
        on_added(item)
      end
    end)
  end

  function state.close()
    vim.api.nvim_win_close(0, true)
  end

  local key_opts = { buffer = buf, silent = true }
  vim.keymap.set("n", "<CR>", state.select, key_opts)
  vim.keymap.set("n", "a", state.add, key_opts)
  vim.keymap.set("n", "h", state.parent, key_opts)
  vim.keymap.set("n", "r", state.refresh, key_opts)
  vim.keymap.set("n", "q", state.close, key_opts)
  state.refresh()

  return state
end

return M
