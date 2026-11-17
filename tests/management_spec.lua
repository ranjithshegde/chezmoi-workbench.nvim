test("whole-file live to source update previews and replaces only the selected file", function()
  local fixtures = require("tests.fixtures")
  local fixture = fixtures.create()
  local destination = vim.fn.getcwd()
    .. "/.test-destination-"
    .. vim.fn.fnamemodify(vim.fn.tempname(), ":t")
  vim.fn.mkdir(destination, "p")
  local source = fixture.source .. "/dot_alpha"
  local live = destination .. "/.alpha"
  vim.fn.writefile({ "old source" }, source)
  vim.fn.writefile({ "new live" }, live)

  local cli = require("chezmoi_workbench.cli")
  cli.setup({ config = fixture.config, destination = destination, state = fixture.state })

  local original_select = vim.ui.select
  local previewed = false
  vim.ui.select = function(choices, _, callback)
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    previewed = table.concat(lines, "\n"):find("new live", 1, true) ~= nil
    callback(choices[1])
  end

  local ok, err = xpcall(function()
    local result = nil
    require("chezmoi_workbench.management").update_source(
      {
        kind = "file",
        eligible = true,
        relative = ".alpha",
        source = source,
        destination = live,
      },
      cli,
      function(success, message)
        result = { success, message }
      end
    )

    assert(
      vim.wait(5000, function()
        return result ~= nil
      end),
      "update did not complete"
    )
    assert(result[1] == true, tostring(result[2]))
    assert(previewed, "update did not show the live content")
    assert(table.concat(vim.fn.readfile(source), "\n") == "new live")
    assert(table.concat(vim.fn.readfile(live), "\n") == "new live")
  end, debug.traceback)

  vim.ui.select = original_select
  pcall(vim.cmd, "only")
  fixture.cleanup()
  vim.fn.delete(destination, "rf")
  assert(ok, err)
end)

test("forget requires the exact managed path and leaves the live file", function()
  local fixtures = require("tests.fixtures")
  local fixture = fixtures.create()
  local destination = vim.fn.getcwd()
    .. "/.test-destination-"
    .. vim.fn.fnamemodify(vim.fn.tempname(), ":t")
  vim.fn.mkdir(destination, "p")
  local source = fixture.source .. "/dot_alpha"
  local live = destination .. "/.alpha"
  vim.fn.writefile({ "managed" }, source)
  vim.fn.writefile({ "live" }, live)

  local cli = require("chezmoi_workbench.cli")
  cli.setup({ config = fixture.config, destination = destination, state = fixture.state })

  local original_input = vim.ui.input
  vim.ui.input = function(_, callback)
    callback(".alpha")
  end

  local ok, err = xpcall(function()
    local result = nil
    require("chezmoi_workbench.management").forget(
      {
        kind = "file",
        eligible = true,
        relative = ".alpha",
        source = source,
        destination = live,
      },
      cli,
      function(success, message)
        result = { success, message }
      end
    )

    assert(
      vim.wait(5000, function()
        return result ~= nil
      end),
      "forget did not complete"
    )
    assert(result[1] == true, tostring(result[2]))
    assert(vim.fn.filereadable(source) == 0)
    assert(table.concat(vim.fn.readfile(live), "\n") == "live")
  end, debug.traceback)

  vim.ui.input = original_input
  fixture.cleanup()
  vim.fn.delete(destination, "rf")
  assert(ok, err)
end)

test("whole-file source to live apply previews and changes only the selected file", function()
  local fixtures = require("tests.fixtures")
  local fixture = fixtures.create()
  local destination = vim.fn.getcwd()
    .. "/.test-destination-"
    .. vim.fn.fnamemodify(vim.fn.tempname(), ":t")
  vim.fn.mkdir(destination, "p")
  local source = fixture.source .. "/dot_alpha"
  local live = destination .. "/.alpha"
  vim.fn.writefile({ "new source" }, source)
  vim.fn.writefile({ "old live" }, live)
  local live_buf = vim.fn.bufadd(live)
  vim.fn.bufload(live_buf)

  local cli = require("chezmoi_workbench.cli")
  cli.setup({ config = fixture.config, destination = destination, state = fixture.state })

  local original_select = vim.ui.select
  vim.ui.select = function(choices, _, callback)
    callback(choices[1])
  end

  local ok, err = xpcall(function()
    local result = nil
    require("chezmoi_workbench.management").apply(
      {
        kind = "file",
        eligible = true,
        relative = ".alpha",
        source = source,
        destination = live,
      },
      cli,
      function(success, message)
        result = { success, message }
      end
    )

    assert(
      vim.wait(5000, function()
        return result ~= nil
      end),
      "apply did not complete"
    )
    assert(result[1] == true, tostring(result[2]))
    assert(table.concat(vim.fn.readfile(source), "\n") == "new source")
    assert(table.concat(vim.fn.readfile(live), "\n") == "new source")
    assert(table.concat(vim.api.nvim_buf_get_lines(live_buf, 0, -1, false), "\n") == "new source")
  end, debug.traceback)

  vim.ui.select = original_select
  pcall(vim.cmd, "only")
  fixture.cleanup()
  vim.fn.delete(destination, "rf")
  assert(ok, err)
end)

test("whole-file update stops when a file changes during the preview", function()
  local fixtures = require("tests.fixtures")
  local fixture = fixtures.create()
  local source = fixture.source .. "/dot_alpha"
  local live = fixture.destination .. "/.alpha"
  vim.fn.writefile({ "source" }, source)
  vim.fn.writefile({ "live" }, live)

  local original_select = vim.ui.select
  vim.ui.select = function(choices, _, callback)
    vim.fn.writefile({ "changed after preview" }, live)
    callback(choices[1])
  end

  local ok, err = xpcall(function()
    local result = nil
    require("chezmoi_workbench.management").update_source({
      kind = "file",
      eligible = true,
      relative = ".alpha",
      source = source,
      destination = live,
    }, {
      run = function()
        error("chezmoi should not run after a stale preview")
      end,
    }, function(success, message)
      result = { success, message }
    end)

    assert(result and result[1] == false)
    assert(result[2]:find("changed since the preview", 1, true))
    assert(table.concat(vim.fn.readfile(source), "\n") == "source")
  end, debug.traceback)

  vim.ui.select = original_select
  pcall(vim.cmd, "only")
  fixture.cleanup()
  assert(ok, err)
end)

test("whole-file actions reject a file that became binary after the status scan", function()
  local fixtures = require("tests.fixtures")
  local fixture = fixtures.create()
  local source = fixture.source .. "/dot_alpha"
  local live = fixture.destination .. "/.alpha"
  vim.fn.writefile({ "source" }, source)
  local file = assert(io.open(live, "wb"))
  file:write("binary\0content")
  file:close()

  local original_select = vim.ui.select
  vim.ui.select = function(_, _, callback)
    callback(nil)
  end

  local result = nil
  require("chezmoi_workbench.management").update_source({
    kind = "file",
    eligible = true,
    relative = ".alpha",
    source = source,
    destination = live,
  }, {
    run = function()
      error("chezmoi should not run for binary data")
    end,
  }, function(success, message)
    result = { success, message }
  end)

  assert(result and result[1] == false)
  assert(result[2]:find("text", 1, true))
  vim.ui.select = original_select
  pcall(vim.cmd, "only")
  fixture.cleanup()
end)

test("template apply previews rendered output and preserves the source template", function()
  local fixture = require("tests.fixtures").create()
  local source = fixture.source .. "/dot_alpha.tmpl"
  local live = fixture.destination .. "/.alpha"
  vim.fn.writefile({ 'setting = {{ "rendered" }}' }, source)
  vim.fn.writefile({ "setting = live" }, live)

  local cli = require("chezmoi_workbench.cli")
  cli.setup({ config = fixture.config, destination = fixture.destination, state = fixture.state })

  local original_select = vim.ui.select
  local previewed = false
  vim.ui.select = function(choices, _, callback)
    local lines = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    previewed = lines:find("setting = rendered", 1, true) ~= nil
    callback(choices[1])
  end

  local ok, err = xpcall(function()
    local result
    require("chezmoi_workbench.management").apply(
      {
        kind = "template",
        eligible = true,
        relative = ".alpha",
        source = source,
        destination = live,
      },
      cli,
      function(success, message)
        result = { success, message }
      end
    )

    assert(
      vim.wait(5000, function()
        return result ~= nil
      end),
      "template apply timed out"
    )
    assert(result[1], tostring(result[2]))
    assert(previewed)
    assert(vim.fn.readfile(live)[1] == "setting = rendered")
    assert(vim.fn.readfile(source)[1] == 'setting = {{ "rendered" }}')
  end, debug.traceback)

  vim.ui.select = original_select
  pcall(vim.cmd, "only")
  fixture.cleanup()
  assert(ok, err)
end)

test("template apply rejects a changed render after preview", function()
  local fixture = require("tests.fixtures").create()
  local source = fixture.source .. "/dot_alpha.tmpl"
  local live = fixture.destination .. "/.alpha"
  vim.fn.writefile({ 'setting = {{ "rendered" }}' }, source)
  vim.fn.writefile({ "setting = live" }, live)

  local cli = require("chezmoi_workbench.cli")
  cli.setup({ config = fixture.config, destination = fixture.destination, state = fixture.state })
  local original_select = vim.ui.select
  vim.ui.select = function(choices, _, callback)
    vim.fn.writefile({ 'setting = {{ "changed" }}' }, source)
    callback(choices[1])
  end

  local ok, err = xpcall(function()
    local result
    require("chezmoi_workbench.management").apply(
      {
        kind = "template",
        eligible = true,
        relative = ".alpha",
        source = source,
        destination = live,
      },
      cli,
      function(success, message)
        result = { success, message }
      end
    )

    assert(
      vim.wait(5000, function()
        return result ~= nil
      end),
      "template apply timed out"
    )
    assert(result[1] == false)
    assert(result[2]:find("changed since the preview", 1, true))
    assert(vim.fn.readfile(live)[1] == "setting = live")
  end, debug.traceback)

  vim.ui.select = original_select
  pcall(vim.cmd, "only")
  fixture.cleanup()
  assert(ok, err)
end)

test("template apply rejects changed template data without touching either file", function()
  local fixture = require("tests.fixtures").create()
  local source = fixture.source .. "/dot_alpha.tmpl"
  local live = fixture.destination .. "/.alpha"
  vim.fn.writefile({ "setting = {{ .value }}" }, source)
  vim.fn.writefile({ "setting = live" }, live)

  local calls = {}
  local renders = { "setting = first\n", "setting = second\n" }
  local cli = {
    run = function(args, _, callback)
      calls[#calls + 1] = args[1]
      if args[1] == "cat" then
        callback({ code = 0, stdout = table.remove(renders, 1), stderr = "" })
      else
        error("apply must not run after rendered data changes")
      end
    end,
  }

  local original_select = vim.ui.select
  vim.ui.select = function(choices, _, callback)
    callback(choices[1])
  end

  local ok, err = xpcall(function()
    local result
    require("chezmoi_workbench.management").apply(
      {
        kind = "template",
        eligible = true,
        relative = ".alpha",
        source = source,
        destination = live,
      },
      cli,
      function(success, message)
        result = { success, message }
      end
    )

    assert(result and result[1] == false)
    assert(result[2]:find("rendered template changed", 1, true))
    assert(vim.deep_equal(calls, { "cat", "cat" }))
    assert(vim.fn.readfile(source)[1] == "setting = {{ .value }}")
    assert(vim.fn.readfile(live)[1] == "setting = live")
  end, debug.traceback)

  vim.ui.select = original_select
  pcall(vim.cmd, "only")
  fixture.cleanup()
  assert(ok, err)
end)
