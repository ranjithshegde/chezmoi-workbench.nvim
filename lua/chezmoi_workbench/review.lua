local file_safety = require("chezmoi_workbench.file_safety")
local template_edit = require("chezmoi_workbench.template_edit")

local M = {}

local function load_diffbandit()
  local loaded, diffbandit = pcall(require, "diffbandit")

  if not loaded then
    local added = pcall(vim.cmd, "packadd diffbandit.nvim")
    if added then
      loaded, diffbandit = pcall(require, "diffbandit")
    end
  end

  if not loaded or type(diffbandit) ~= "table" then
    return nil, "DiffBandit is not available"
  end

  return diffbandit
end

local function regular_file(path)
  local stat = path and vim.uv.fs_lstat(path)
  return stat and stat.type == "file"
end

function M.open(entry)
  if not entry or not entry.eligible then
    return nil, entry and entry.reason or "This entry cannot be reviewed"
  end

  if not regular_file(entry.source) or not regular_file(entry.destination) then
    return nil, "Source and live must both be regular files"
  end

  if
    file_safety.text_state(entry.source) ~= true
    or file_safety.text_state(entry.destination) ~= true
  then
    return nil, "Source and live must both be readable text files"
  end

  local diffbandit, load_error = load_diffbandit()
  if not diffbandit or type(diffbandit.files) ~= "function" then
    return nil, load_error or "DiffBandit file review is not available"
  end

  local ok, session, err = pcall(diffbandit.files, entry.source, entry.destination, {
    editable_left = true,
    left_label = "source: " .. entry.source,
    right_label = "live: " .. entry.destination,
  })

  if not ok then
    return nil, tostring(session)
  end

  return session, err
end

local function rendered_buffer(contents, destination)
  if contents == "" then
    return nil, "Template rendered an empty target"
  end

  if contents:find("\0", 1, true) then
    return nil, "Template rendered binary content"
  end

  local bom = contents:sub(1, 3) == "\239\187\191"
  if bom then
    contents = contents:sub(4)
  end

  local crlf = contents:find("\r\n", 1, true) and not contents:gsub("\r\n", ""):find("\n", 1, true)
  local endofline = contents:sub(-1) == "\n"
  local lines = vim.split(contents, "\n", { plain = true })
  if endofline then
    table.remove(lines)
  end

  if crlf then
    for index, line in ipairs(lines) do
      lines[index] = line:gsub("\r$", "")
    end
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].undofile = false
  vim.bo[buf].fileformat = crlf and "dos" or "unix"
  vim.bo[buf].endofline = endofline
  vim.bo[buf].fixendofline = false
  vim.bo[buf].bomb = bom
  vim.bo[buf].filetype = vim.filetype.match({ filename = destination }) or ""
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false

  return buf
end

function M.open_template(entry, cli, callback)
  if not entry or not entry.eligible or entry.kind ~= "template" then
    callback(nil, entry and entry.reason or "This entry cannot be reviewed")
    return
  end

  if not regular_file(entry.source) or not regular_file(entry.destination) then
    callback(nil, "Source and live must both be regular files")
    return
  end

  if
    file_safety.text_state(entry.source) ~= true
    or file_safety.text_state(entry.destination) ~= true
  then
    callback(nil, "Source and live must both be readable text files")
    return
  end

  cli.run({ "cat", "--", entry.destination }, {}, function(result)
    if result.code ~= 0 then
      local message = result.stderr:gsub("%s+$", "")
      callback(nil, message ~= "" and message or "chezmoi cat failed")
      return
    end

    local rendered, render_error = rendered_buffer(result.stdout, entry.destination)
    if not rendered then
      callback(nil, render_error)
      return
    end

    local diffbandit, load_error = load_diffbandit()
    if not diffbandit or type(diffbandit.buffers) ~= "function" then
      vim.api.nvim_buf_delete(rendered, { force = true })
      callback(nil, load_error or "DiffBandit buffer review is not available")
      return
    end

    local live = vim.fn.bufadd(entry.destination)
    vim.fn.bufload(live)

    local ok, session, err = pcall(diffbandit.buffers, rendered, live, {
      left_label = "rendered: " .. entry.destination,
      right_label = "live: " .. entry.destination,
    })

    local rendered_lines = vim.api.nvim_buf_get_lines(rendered, 0, -1, false)
    vim.api.nvim_buf_delete(rendered, { force = true })

    if not ok or not session then
      callback(nil, ok and err or tostring(session))
      return
    end

    local source_buf = vim.fn.bufadd(entry.source)
    vim.fn.bufload(source_buf)
    local opened, source_win = pcall(vim.api.nvim_open_win, source_buf, false, {
      split = "left",
      win = session.left_win,
      width = math.max(18, math.floor(vim.o.columns / 3)),
    })
    if not opened then
      pcall(diffbandit.close)
      callback(nil, tostring(source_win))
      return
    end
    vim.wo[source_win].winbar = "Source template"

    local attached, controller = pcall(template_edit.attach, entry.source, rendered_lines, live)
    if not attached then
      if vim.api.nvim_win_is_valid(source_win) then
        vim.api.nvim_win_close(source_win, true)
      end
      pcall(diffbandit.close)
      callback(nil, tostring(controller))
      return
    end

    controller.source_win = source_win

    local function block_stale(method)
      local original = session[method]
      if type(original) ~= "function" then
        return
      end

      session[method] = function(self, ...)
        if not controller.source_matches_render() then
          vim.notify(
            "Chezmoi Workbench: rendered view is stale; save or refresh the template first",
            vim.log.levels.WARN
          )
          return false
        end

        return original(self, ...)
      end
    end

    block_stale("apply_left_hunk")
    block_stale("apply_left_range")
    block_stale("apply_left_others")

    function controller.refresh()
      if controller.detached then
        return false, "Template review is closed"
      end

      if vim.bo[controller.source_buf].modified then
        controller.mark_stale()
        return false, "Save the template before refreshing its rendered view"
      end

      local source_before = controller.source_disk_text()
      local tick_before = vim.api.nvim_buf_get_changedtick(controller.source_buf)
      cli.run({ "cat", "--", entry.destination }, {}, function(render_result)
        if controller.detached then
          return
        end

        if
          vim.bo[controller.source_buf].modified
          or vim.api.nvim_buf_get_changedtick(controller.source_buf) ~= tick_before
          or controller.source_disk_text() ~= source_before
        then
          controller.mark_stale()
          vim.notify(
            "Chezmoi Workbench: template changed while rendering; refresh again",
            vim.log.levels.WARN
          )
          return
        end

        if render_result.code ~= 0 then
          controller.render_error = render_result.stderr:gsub("%s+$", "")
          controller.mark_stale()
          vim.notify("Chezmoi Workbench: " .. controller.render_error, vim.log.levels.ERROR)
          return
        end

        local fresh_buf, fresh_error = rendered_buffer(render_result.stdout, entry.destination)
        if not fresh_buf then
          controller.render_error = fresh_error
          controller.mark_stale()
          vim.notify("Chezmoi Workbench: " .. fresh_error, vim.log.levels.ERROR)
          return
        end

        local fresh_lines = vim.api.nvim_buf_get_lines(fresh_buf, 0, -1, false)
        local source_mod = require("diffbandit.util.source")
        local left_source = source_mod.from_buffer(fresh_buf, "rendered: " .. entry.destination)
        vim.api.nvim_buf_delete(fresh_buf, { force = true })

        local replaced, replace_error = session:replace_sources({
          left = left_source,
          right = session.right,
        }, { preserve_view = true })
        if not replaced then
          controller.render_error = tostring(replace_error)
          controller.mark_stale()
          vim.notify("Chezmoi Workbench: " .. controller.render_error, vim.log.levels.ERROR)
          return
        end

        controller.accept_render(fresh_lines)
      end)
      return true
    end

    controller.write_autocmd = vim.api.nvim_create_autocmd("BufWritePost", {
      buffer = controller.source_buf,
      callback = controller.refresh,
    })

    vim.keymap.set("n", "<leader>cr", function()
      local refreshed, refresh_error = controller.refresh()
      if not refreshed then
        vim.notify("Chezmoi Workbench: " .. refresh_error, vim.log.levels.WARN)
      end
    end, {
      buffer = controller.source_buf,
      silent = true,
      desc = "Refresh rendered template after saving source",
    })

    callback(session, nil, controller)
  end)
end

return M
