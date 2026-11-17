local M = {}

local function has_template_marker(lines)
  for _, line in ipairs(lines) do
    if line:find("{{", 1, true) or line:find("}}", 1, true) then
      return true
    end
  end

  return false
end

local function text_for_diff(lines)
  return table.concat(lines, "\n") .. "\n"
end

local function slice(lines, first, count)
  local result = {}

  for index = first, first + count - 1 do
    result[#result + 1] = lines[index]
  end

  return result
end

local function unique_span(lines, expected)
  local match_start

  for start = 1, #lines - #expected + 1 do
    local matches = true

    for offset = 1, #expected do
      if lines[start + offset - 1] ~= expected[offset] then
        matches = false
        break
      end
    end

    if matches then
      if match_start then
        return nil, true
      end

      match_start = start
    end
  end

  return match_start, false
end

function M.find_literal_hunk(source, rendered, live, live_row)
  local hunks = vim.diff(text_for_diff(rendered), text_for_diff(live), {
    result_type = "indices",
  })

  for _, hunk in ipairs(hunks) do
    local rendered_start, rendered_count, live_start, live_count = unpack(hunk)

    if live_count > 0 and live_row >= live_start and live_row < live_start + live_count then
      if rendered_count == 0 then
        return nil, "This insertion has no literal template lines to replace"
      end

      local original = slice(rendered, rendered_start, rendered_count)
      local replacement = slice(live, live_start, live_count)

      if has_template_marker(original) or has_template_marker(replacement) then
        return nil, "This hunk contains template syntax"
      end

      local rendered_start_match, repeated_rendered = unique_span(rendered, original)
      if not rendered_start_match or repeated_rendered then
        return nil, "These lines appear more than once in the rendered target"
      end

      local match_start, repeated_source = unique_span(source, original)
      if repeated_source then
        return nil, "These literal lines appear more than once in the template"
      end

      if not match_start then
        return nil, "This hunk does not map to literal template text"
      end

      return {
        start = match_start,
        count = rendered_count,
        replacement = replacement,
      }
    end
  end

  return nil, "No live hunk is under the cursor"
end

local function disk_text(path)
  local stat = vim.uv.fs_stat(path)
  if not stat or stat.type ~= "file" then
    return nil
  end

  local file = vim.uv.fs_open(path, "r", 0)
  if not file then
    return nil
  end

  local contents = vim.uv.fs_read(file, stat.size, 0)
  vim.uv.fs_close(file)
  return contents
end

function M.attach(source_path, rendered, live_buf)
  local source_buf = vim.fn.bufadd(source_path)
  vim.fn.bufload(source_buf)

  local controller = {
    source_buf = source_buf,
    live_buf = live_buf,
    source_path = source_path,
    rendered = rendered,
    disk_snapshot = disk_text(source_path),
    source_tick = vim.api.nvim_buf_get_changedtick(source_buf),
    source_was_modified = vim.bo[source_buf].modified,
    stale = false,
    detached = false,
  }

  local function update_label()
    if controller.source_win and vim.api.nvim_win_is_valid(controller.source_win) then
      vim.wo[controller.source_win].winbar = controller.stale
          and "Source template [rendered view stale]"
        or "Source template"
    end
  end

  function controller.mark_stale()
    controller.stale = true
    update_label()
  end

  function controller.accept_render(lines)
    controller.rendered = lines
    controller.disk_snapshot = disk_text(source_path)
    controller.source_tick = vim.api.nvim_buf_get_changedtick(source_buf)
    controller.source_was_modified = false
    controller.stale = false
    controller.render_error = nil
    update_label()
  end

  function controller.source_matches_render()
    return not controller.stale
      and not vim.bo[source_buf].modified
      and disk_text(source_path) == controller.disk_snapshot
  end

  function controller.source_disk_text()
    return disk_text(source_path)
  end

  function controller.open_source()
    if controller.source_win and vim.api.nvim_win_is_valid(controller.source_win) then
      vim.api.nvim_set_current_win(controller.source_win)
      return
    end

    vim.cmd("tabnew")
    vim.api.nvim_win_set_buf(0, source_buf)
  end

  function controller.transfer()
    if controller.stale then
      return false, "The rendered view is stale; save or refresh the template first"
    end

    if controller.source_was_modified then
      return false, "The template buffer already has unsaved edits; edit it manually"
    end

    if disk_text(source_path) ~= controller.disk_snapshot then
      return false, "The template changed on disk; refresh the review"
    end

    if vim.api.nvim_buf_get_changedtick(source_buf) ~= controller.source_tick then
      return false, "The template buffer changed; refresh the review"
    end

    local source_lines = vim.api.nvim_buf_get_lines(source_buf, 0, -1, false)
    local live_lines = vim.api.nvim_buf_get_lines(live_buf, 0, -1, false)
    local row = vim.api.nvim_win_get_cursor(0)[1]
    local change, reason = M.find_literal_hunk(source_lines, rendered, live_lines, row)

    if not change then
      return false, reason
    end

    vim.api.nvim_buf_set_lines(
      source_buf,
      change.start - 1,
      change.start - 1 + change.count,
      false,
      change.replacement
    )
    controller.source_tick = vim.api.nvim_buf_get_changedtick(source_buf)
    controller.open_source()
    return true
  end

  local detached = false
  local autocmd

  vim.api.nvim_buf_attach(source_buf, false, {
    on_lines = function()
      if detached then
        return true
      end
      controller.mark_stale()
    end,
  })

  function controller.detach()
    if detached then
      return
    end

    detached = true
    controller.detached = true
    pcall(vim.keymap.del, "n", "<leader>ct", { buffer = live_buf })
    pcall(vim.keymap.del, "n", "<leader>ce", { buffer = live_buf })
    if autocmd then
      pcall(vim.api.nvim_del_autocmd, autocmd)
    end
    if controller.write_autocmd then
      pcall(vim.api.nvim_del_autocmd, controller.write_autocmd)
    end
  end

  vim.keymap.set("n", "<leader>ct", function()
    local transferred, reason = controller.transfer()
    if not transferred then
      vim.notify(
        "Chezmoi Workbench: " .. reason .. ". Use <leader>ce to edit the template.",
        vim.log.levels.WARN
      )
    end
  end, { buffer = live_buf, silent = true, desc = "Copy a safe live hunk into the template" })

  vim.keymap.set("n", "<leader>ce", controller.open_source, {
    buffer = live_buf,
    silent = true,
    desc = "Edit the template source",
  })

  autocmd = vim.api.nvim_create_autocmd("BufWinLeave", {
    buffer = live_buf,
    once = true,
    callback = controller.detach,
  })

  return controller
end

return M
