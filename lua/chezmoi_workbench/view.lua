local M = {}

local BUFFER_NAME = "chezmoi-workbench://status"
local FIRST_ITEM_ROW = 5
local HIGHLIGHTS = vim.api.nvim_create_namespace("chezmoi-workbench-status")
local last_state = nil

local function highlight(buf, row, start_col, end_col, group)
  vim.api.nvim_buf_set_extmark(buf, HIGHLIGHTS, row, start_col, {
    end_col = end_col,
    hl_group = group,
  })
end

local function render(buf, items)
  local lines = {
    "Chezmoi Workbench",
    "Changed managed files | source and live diff review",
    "Enter review  A apply live  U update source  F forget  t track  g Git  p pull  P push  r refresh  ? help  q close",
    "",
  }

  if #items == 0 then
    lines[#lines + 1] = "No changed managed files."
  else
    for _, item in ipairs(items) do
      local line = item.status .. "  " .. item.relative
      if item.reason then
        line = line .. "  [" .. item.reason .. "]"
      end
      lines[#lines + 1] = line
    end
  end

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(buf, HIGHLIGHTS, 0, -1)
  highlight(buf, 0, 0, #lines[1], "Title")
  highlight(buf, 1, 0, #lines[2], "Comment")
  highlight(buf, 2, 0, #lines[3], "Comment")

  if #items == 0 then
    highlight(buf, FIRST_ITEM_ROW - 1, 0, #lines[FIRST_ITEM_ROW], "Comment")
    return
  end

  for index, item in ipairs(items) do
    local row = FIRST_ITEM_ROW + index - 2
    local path_start = #item.status + 2
    local path_end = path_start + #item.relative
    local state_group = item.reason and "DiagnosticWarn" or "DiagnosticInfo"

    highlight(buf, row, 0, #item.status, state_group)
    highlight(buf, row, path_start, path_end, "Directory")

    if item.reason then
      highlight(buf, row, path_end + 2, #lines[row + 1], "DiagnosticWarn")
    end
  end
end

function M.open(items, actions)
  local buf = vim.api.nvim_get_current_buf()

  if vim.api.nvim_buf_get_name(buf) ~= BUFFER_NAME then
    local existing = vim.fn.bufnr(BUFFER_NAME)

    if existing ~= -1 and vim.api.nvim_buf_is_valid(existing) then
      local existing_win = vim.fn.bufwinid(existing)
      if existing_win ~= -1 then
        vim.api.nvim_set_current_win(existing_win)
      else
        vim.cmd("botright split")
        vim.api.nvim_win_set_buf(0, existing)
      end
      buf = existing
    else
      vim.cmd("botright new")
      buf = vim.api.nvim_get_current_buf()
      vim.api.nvim_buf_set_name(buf, BUFFER_NAME)
      vim.bo[buf].buftype = "nofile"
      vim.bo[buf].bufhidden = "wipe"
      vim.bo[buf].swapfile = false
      vim.bo[buf].filetype = "chezmoi-workbench"
    end
  end

  local win = vim.api.nvim_get_current_win()
  render(buf, items)

  local state = { buf = buf, win = win, items = items }

  function state.row_for_item(index)
    return FIRST_ITEM_ROW + index - 1
  end

  function state.current_item()
    local row = vim.api.nvim_win_get_cursor(0)[1]
    return state.items[row - FIRST_ITEM_ROW + 1]
  end

  function state.select()
    local item = state.current_item()

    if not item then
      return
    end

    if not item.eligible then
      vim.notify(
        "Chezmoi Workbench: review unavailable for " .. (item.reason or "this entry"),
        vim.log.levels.INFO
      )
      return
    end

    actions.review(item)
  end

  function state.refresh()
    actions.refresh()
  end

  function state.git()
    if actions.git then
      actions.git()
    end
  end

  function state.untracked()
    if actions.untracked then
      actions.untracked()
    end
  end

  function state.pull()
    if actions.pull then
      actions.pull()
    end
  end

  function state.push()
    if actions.push then
      actions.push()
    end
  end

  function state.apply()
    local item = state.current_item()
    if item and actions.apply then
      actions.apply(item)
    end
  end

  function state.update_source()
    local item = state.current_item()
    if item and actions.update_source then
      actions.update_source(item)
    end
  end

  function state.forget()
    local item = state.current_item()
    if item and actions.forget then
      actions.forget(item)
    end
  end

  function state.close()
    vim.api.nvim_win_close(0, true)
  end

  local key_opts = { buffer = buf, silent = true }
  vim.keymap.set("n", "<CR>", state.select, key_opts)
  vim.keymap.set("n", "r", state.refresh, key_opts)
  vim.keymap.set("n", "g", state.git, key_opts)
  vim.keymap.set("n", "t", state.untracked, key_opts)
  vim.keymap.set("n", "p", state.pull, key_opts)
  vim.keymap.set("n", "P", state.push, key_opts)
  vim.keymap.set("n", "A", state.apply, key_opts)
  vim.keymap.set("n", "U", state.update_source, key_opts)
  vim.keymap.set("n", "F", state.forget, key_opts)
  vim.keymap.set("n", "q", state.close, key_opts)
  vim.keymap.set("n", "?", function()
    vim.notify(
      "Enter: review | A: apply source to live | U: update source from live | F: forget | t: browse untracked | g: source Git | p: pull | P: push | r: refresh | q: close",
      vim.log.levels.INFO
    )
  end, key_opts)

  last_state = state
  return state
end

function M.update_existing(items)
  if not last_state or not vim.api.nvim_buf_is_valid(last_state.buf) then
    return false
  end

  last_state.items = items
  render(last_state.buf, items)
  return true
end

return M
