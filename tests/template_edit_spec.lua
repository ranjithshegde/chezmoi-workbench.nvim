test("literal template hunk maps to one source span", function()
  local edit = require("chezmoi_workbench.template_edit")
  local source = {
    "host = {{ .chezmoi.hostname }}",
    "color = blue",
    "padding = 4",
  }
  local rendered = { "host = machine", "color = blue", "padding = 4" }
  local live = { "host = machine", "color = red", "padding = 4" }

  local change, err = edit.find_literal_hunk(source, rendered, live, 2)

  assert(change ~= nil, tostring(err))
  assert(change.start == 2)
  assert(change.count == 1)
  assert(vim.deep_equal(change.replacement, { "color = red" }))
end)

test("a safe live hunk changes the template buffer and saves only on write", function()
  local fixtures = require("tests.fixtures")
  local fixture = fixtures.create()
  local ok, err = xpcall(function()
    local source = fixture.source .. "/dot_alpha.tmpl"
    local destination = fixture.destination .. "/.alpha"
    local source_lines = {
      "host = {{ .chezmoi.hostname }}",
      "color = blue",
      "padding = 4",
    }
    local rendered = { "host = machine", "color = blue", "padding = 4" }
    local live_lines = { "host = machine", "color = red", "padding = 4" }

    vim.fn.writefile(source_lines, source)
    vim.fn.writefile(live_lines, destination)

    local live_buf = vim.fn.bufadd(destination)
    vim.fn.bufload(live_buf)
    vim.cmd("enew!")
    vim.api.nvim_win_set_buf(0, live_buf)
    vim.api.nvim_win_set_cursor(0, { 2, 0 })

    local edit = require("chezmoi_workbench.template_edit")
    local controller = edit.attach(source, rendered, live_buf)
    local transferred, reason = controller.transfer()

    assert(transferred, tostring(reason))
    assert(vim.api.nvim_buf_get_lines(controller.source_buf, 1, 2, false)[1] == "color = red")
    assert(vim.fn.readfile(source)[2] == "color = blue")
    assert(vim.bo[controller.source_buf].modified)

    vim.api.nvim_buf_call(controller.source_buf, function()
      vim.cmd("write")
    end)
    assert(vim.fn.readfile(source)[2] == "color = red")
    assert(vim.fn.readfile(source)[1] == source_lines[1])

    controller.detach()
  end, debug.traceback)

  vim.cmd("tabonly!")
  fixture.cleanup()
  assert(ok, err)
end)

test("dynamic or ambiguous template hunks require manual editing", function()
  local edit = require("chezmoi_workbench.template_edit")
  local rendered = { "color = blue" }
  local live = { "color = red" }

  local dynamic = { "color = {{ .color }}" }
  local change = edit.find_literal_hunk(dynamic, rendered, live, 1)
  assert(change == nil)

  local duplicate = { "color = blue", "color = blue" }
  change = edit.find_literal_hunk(duplicate, rendered, live, 1)
  assert(change == nil)

  local repeated_rendered = { "color = blue", "color = blue" }
  local one_changed = { "color = red", "color = blue" }
  change = edit.find_literal_hunk({ "color = blue" }, repeated_rendered, one_changed, 1)
  assert(change == nil)

  local expression = { "color = blue" }
  change = edit.find_literal_hunk(expression, rendered, { "color = {{ .color }}" }, 1)
  assert(change == nil)
end)

test("template transfer stops if the source changed on disk", function()
  local fixtures = require("tests.fixtures")
  local fixture = fixtures.create()
  local ok, err = xpcall(function()
    local source = fixture.source .. "/dot_alpha.tmpl"
    local destination = fixture.destination .. "/.alpha"
    vim.fn.writefile({ "color = blue" }, source)
    vim.fn.writefile({ "color = red" }, destination)

    local live_buf = vim.fn.bufadd(destination)
    vim.fn.bufload(live_buf)
    vim.cmd("enew!")
    vim.api.nvim_win_set_buf(0, live_buf)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    local controller =
      require("chezmoi_workbench.template_edit").attach(source, { "color = blue" }, live_buf)
    vim.fn.writefile({ "color = external" }, source)

    local transferred, reason = controller.transfer()
    assert(not transferred)
    assert(reason:find("changed on disk", 1, true))
    assert(vim.api.nvim_buf_get_lines(controller.source_buf, 0, 1, false)[1] == "color = blue")
    controller.detach()
  end, debug.traceback)

  fixture.cleanup()
  assert(ok, err)
end)
