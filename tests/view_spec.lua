test("status view maps rows, blocks unsupported review, refreshes, and closes", function()
  local view = require("chezmoi_workbench.view")
  local reviewed, refreshed = nil, 0
  local items = {
    { relative = ".alpha", status = " M", eligible = true, destination = "/tmp/.alpha" },
    { relative = ".encrypted", status = " A", eligible = false, reason = "encrypted" },
    { relative = ".link", status = " M", eligible = false, reason = "symlink" },
  }

  local state = view.open(items, {
    review = function(item)
      reviewed = item
    end,
    refresh = function()
      refreshed = refreshed + 1
    end,
  })

  local lines = vim.api.nvim_buf_get_lines(state.buf, 0, -1, false)
  assert(vim.bo[state.buf].modifiable == false)
  assert(table.concat(lines, "\n"):find("%.encrypted.*encrypted"))
  assert(table.concat(lines, "\n"):find("%.link.*symlink"))

  vim.api.nvim_win_set_cursor(state.win, { state.row_for_item(1), 0 })
  state.select()
  assert(reviewed == items[1])

  vim.api.nvim_win_set_cursor(state.win, { state.row_for_item(2), 0 })
  state.select()
  assert(reviewed == items[1])

  state.refresh()
  assert(refreshed == 1)
  state.close()
  assert(not vim.api.nvim_win_is_valid(state.win))
end)

test("Enter explains why an unsupported entry cannot open review", function()
  local view = require("chezmoi_workbench.view")
  local item = {
    relative = ".secret",
    status = "MM",
    eligible = false,
    reason = "encrypted",
  }
  local reviewed = false
  local original_notify = vim.notify
  local message = nil

  local state = view.open({ item }, {
    review = function()
      reviewed = true
    end,
    refresh = function() end,
  })

  vim.notify = function(text)
    message = text
  end

  local ok, err = xpcall(function()
    vim.api.nvim_win_set_cursor(0, { state.row_for_item(1), 0 })
    state.select()
    assert(not reviewed)
    assert(message == "Chezmoi Workbench: review unavailable for encrypted")
  end, debug.traceback)

  vim.notify = original_notify
  state.close()
  assert(ok, err)
end)

test("status view actions use the window currently displaying the buffer", function()
  local view = require("chezmoi_workbench.view")
  local item = { relative = ".alpha", status = " M", eligible = true }
  local reviewed = nil

  local state = view.open({ item }, {
    review = function(selected)
      reviewed = selected
    end,
    refresh = function() end,
  })

  vim.cmd("vsplit")
  local current_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_close(state.win, true)

  local ok, err = xpcall(function()
    vim.api.nvim_win_set_cursor(current_win, { state.row_for_item(1), 0 })
    state.select()
    assert(reviewed == item)

    state.close()
    assert(not vim.api.nvim_win_is_valid(current_win))
  end, debug.traceback)

  if vim.api.nvim_win_is_valid(current_win) then
    vim.api.nvim_win_close(current_win, true)
  end

  assert(ok, err)
end)

test("status view highlights headings, paths, states, and reasons", function()
  local view = require("chezmoi_workbench.view")
  local item = {
    relative = ".config/example",
    status = " M",
    eligible = false,
    reason = "binary file",
  }
  local actions = { review = function() end, refresh = function() end }
  local state = view.open({ item }, actions)
  local namespace = vim.api.nvim_get_namespaces()["chezmoi-workbench-status"]

  assert(namespace, "status highlight namespace is missing")

  local function highlights()
    local result = {}
    for _, mark in
      ipairs(vim.api.nvim_buf_get_extmarks(state.buf, namespace, 0, -1, { details = true }))
    do
      local details = mark[4]
      result[#result + 1] = { row = mark[2], group = details.hl_group }
    end
    return result
  end

  local marks = highlights()
  assert(vim.iter(marks):any(function(mark)
    return mark.row == 0 and mark.group == "Title"
  end))
  assert(vim.iter(marks):any(function(mark)
    return mark.row == 4 and mark.group == "Directory"
  end))
  assert(vim.iter(marks):any(function(mark)
    return mark.row == 4 and mark.group == "DiagnosticWarn"
  end))

  view.open({ item }, actions)
  assert(#highlights() == #marks, "refresh duplicated status highlights")
  state.close()
end)

test("status view opens source Git from its local action", function()
  local view = require("chezmoi_workbench.view")
  local opened = 0
  local state = view.open({}, {
    review = function() end,
    refresh = function() end,
    git = function()
      opened = opened + 1
    end,
  })

  state.git()
  assert(opened == 1)
  state.close()
end)

test("status view sends the selected file to whole-file actions", function()
  local view = require("chezmoi_workbench.view")
  local item = { relative = ".alpha", status = " M", eligible = true }
  local selected = {}
  local state = view.open({ item }, {
    review = function() end,
    refresh = function() end,
    apply = function(entry)
      selected.apply = entry
    end,
    update_source = function(entry)
      selected.update_source = entry
    end,
    forget = function(entry)
      selected.forget = entry
    end,
  })

  vim.api.nvim_win_set_cursor(state.win, { state.row_for_item(1), 0 })
  state.apply()
  state.update_source()
  state.forget()

  assert(selected.apply == item)
  assert(selected.update_source == item)
  assert(selected.forget == item)
  state.close()
end)

test("status view opens the scoped untracked browser", function()
  local view = require("chezmoi_workbench.view")
  local opened = 0
  local state = view.open({}, {
    review = function() end,
    refresh = function() end,
    untracked = function()
      opened = opened + 1
    end,
  })

  state.untracked()
  assert(opened == 1)
  state.close()
end)

test("status view exposes explicit source Git sync actions", function()
  local view = require("chezmoi_workbench.view")
  local called = {}
  local state = view.open({}, {
    review = function() end,
    refresh = function() end,
    pull = function()
      called[#called + 1] = "pull"
    end,
    push = function()
      called[#called + 1] = "push"
    end,
  })

  state.pull()
  state.push()
  assert(vim.deep_equal(called, { "pull", "push" }))
  state.close()
end)

test("an external refresh updates selection in an already open status list", function()
  local view = require("chezmoi_workbench.view")
  local first = { relative = ".first", status = " M", eligible = true }
  local second = { relative = ".second", status = " M", eligible = true }
  local reviewed = nil
  local state = view.open({ first }, {
    review = function(item)
      reviewed = item
    end,
    refresh = function() end,
  })

  assert(view.update_existing({ second }))
  vim.api.nvim_win_set_cursor(state.win, { state.row_for_item(1), 0 })
  state.select()
  assert(reviewed == second)
  state.close()
end)

test("opening status from another window reuses the existing list", function()
  local view = require("chezmoi_workbench.view")
  local actions = { review = function() end, refresh = function() end }
  local first = view.open({}, actions)
  vim.cmd("botright new")
  local second = view.open({}, actions)

  assert(second.buf == first.buf)
  assert(vim.api.nvim_win_is_valid(first.win))
  second.close()
  pcall(vim.cmd, "only")
end)

test("ChezmoiWorkbench command opens a changed-file list from an isolated fixture", function()
  local fixtures = require("tests.fixtures")
  local fixture = fixtures.create()
  local ok, err = xpcall(function()
    vim.fn.writefile({ "source" }, fixture.source .. "/dot_alpha")
    vim.fn.writefile({ "live" }, fixture.destination .. "/.alpha")

    local workbench = require("chezmoi_workbench")
    workbench.setup({
      config = fixture.config,
      destination = fixture.destination,
      state = fixture.state,
    })
    vim.cmd("ChezmoiWorkbench")

    assert(
      vim.wait(5000, function()
        return vim.api.nvim_buf_get_name(0):find("chezmoi%-workbench://status") ~= nil
      end),
      "workbench did not open"
    )

    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    assert(table.concat(lines, "\n"):find("%.alpha"), vim.inspect(lines))
    assert(table.concat(lines, "\n"):find(" M "), vim.inspect(lines))
  end, debug.traceback)

  if vim.fn.exists(":ChezmoiWorkbench") == 2 then
    pcall(vim.cmd, "only")
  end
  fixture.cleanup()
  assert(ok, err)
end)
