local file_safety = require("chezmoi_workbench.file_safety")

local M = {}

local function read_file(path)
  local file = io.open(path, "rb")
  if not file then
    return nil
  end

  local contents = file:read("*a")
  file:close()
  return contents
end

local function modified_buffer(path)
  local buf = vim.fn.bufnr(path)
  return buf ~= -1 and vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].modified
end

local function reload_unmodified_buffer(path)
  local buf = vim.fn.bufnr(path)
  if buf == -1 or not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].modified then
    return
  end

  vim.api.nvim_buf_call(buf, function()
    vim.cmd("edit!")
  end)
end

local function eligible_file(entry, allow_template)
  if
    not entry
    or not entry.eligible
    or (entry.kind ~= "file" and not (allow_template and entry.kind == "template"))
  then
    return false
  end

  local source = entry.source and vim.uv.fs_lstat(entry.source)
  local live = entry.destination and vim.uv.fs_lstat(entry.destination)
  return source
    and source.type == "file"
    and live
    and live.type == "file"
    and file_safety.text_state(entry.source) == true
    and file_safety.text_state(entry.destination) == true
end

local function show_preview(title, before, after, callback)
  local diff = vim.diff(before, after, { result_type = "unified" })
  local lines = { title, "", "The complete file will be replaced.", "" }
  vim.list_extend(lines, vim.split(diff, "\n", { plain = true }))

  vim.cmd("botright new")
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "diff"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false

  vim.ui.select({ "Replace the file", "Cancel" }, {
    prompt = title,
  }, function(choice)
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
    callback(choice == "Replace the file")
  end)
end

function M.update_source(entry, cli, callback)
  if not eligible_file(entry) then
    callback(false, "Only existing ordinary text files can update source")
    return
  end

  if modified_buffer(entry.source) or modified_buffer(entry.destination) then
    callback(false, "Save or discard modified file buffers before a whole-file update")
    return
  end

  local source = read_file(entry.source)
  local live = read_file(entry.destination)
  if not source or not live then
    callback(false, "Source or live file could not be read")
    return
  end

  show_preview("Replace source from live: " .. entry.relative, source, live, function(confirmed)
    if not confirmed then
      callback(false, "Cancelled")
      return
    end

    if
      read_file(entry.source) ~= source
      or read_file(entry.destination) ~= live
      or modified_buffer(entry.source)
      or modified_buffer(entry.destination)
    then
      callback(false, "A file changed since the preview; refresh and try again")
      return
    end

    cli.run(
      { "add", "--recursive=false", "--no-tty", "--", entry.destination },
      {},
      function(result)
        if result.code ~= 0 then
          callback(false, (result.stderr or "chezmoi add failed"):gsub("%s+$", ""))
          return
        end

        reload_unmodified_buffer(entry.source)
        callback(true)
      end
    )
  end)
end

function M.apply(entry, cli, callback)
  if not eligible_file(entry, true) then
    callback(false, "Only existing ordinary or template text files can be applied")
    return
  end

  if modified_buffer(entry.source) or modified_buffer(entry.destination) then
    callback(false, "Save or discard modified file buffers before a whole-file apply")
    return
  end

  local source = read_file(entry.source)
  local live = read_file(entry.destination)
  if not source or not live then
    callback(false, "Source or live file could not be read")
    return
  end

  local function run_apply()
    cli.run(
      { "apply", "--recursive=false", "--no-tty", "--", entry.destination },
      {},
      function(result)
        if result.code ~= 0 then
          callback(false, (result.stderr or "chezmoi apply failed"):gsub("%s+$", ""))
          return
        end

        reload_unmodified_buffer(entry.destination)
        callback(true)
      end
    )
  end

  local function preview(target)
    show_preview("Replace live from source: " .. entry.relative, live, target, function(confirmed)
      if not confirmed then
        callback(false, "Cancelled")
        return
      end

      if
        read_file(entry.source) ~= source
        or read_file(entry.destination) ~= live
        or modified_buffer(entry.source)
        or modified_buffer(entry.destination)
      then
        callback(false, "A file changed since the preview; refresh and try again")
        return
      end

      if entry.kind ~= "template" then
        run_apply()
        return
      end

      cli.run({ "cat", "--", entry.destination }, {}, function(result)
        if result.code ~= 0 or result.stdout ~= target then
          callback(false, "The rendered template changed since the preview; refresh and try again")
          return
        end

        run_apply()
      end)
    end)
  end

  if entry.kind == "template" then
    cli.run({ "cat", "--", entry.destination }, {}, function(result)
      if result.code ~= 0 then
        callback(false, (result.stderr or "chezmoi cat failed"):gsub("%s+$", ""))
        return
      end

      if result.stdout:find("\0", 1, true) then
        callback(false, "Template renders binary content")
        return
      end

      preview(result.stdout)
    end)
  else
    preview(source)
  end
end

function M.forget(entry, cli, callback)
  if not eligible_file(entry) then
    callback(false, "Only existing ordinary text files can be forgotten")
    return
  end

  if modified_buffer(entry.source) then
    callback(false, "Save or discard the modified source buffer before forgetting it")
    return
  end

  local source = read_file(entry.source)
  vim.ui.input({
    prompt = "Type " .. entry.relative .. " to stop managing it (live file stays): ",
  }, function(answer)
    if answer ~= entry.relative then
      callback(false, "Cancelled")
      return
    end

    if read_file(entry.source) ~= source then
      callback(false, "Source changed since confirmation; refresh and try again")
      return
    end

    cli.run({ "forget", "--no-tty", "--", entry.destination }, { stdin = "y\n" }, function(result)
      if result.code ~= 0 then
        callback(false, (result.stderr or "chezmoi forget failed"):gsub("%s+$", ""))
        return
      end

      callback(true)
    end)
  end)
end

return M
