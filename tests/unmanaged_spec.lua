test("scoped browser lists only direct untracked files and navigable directories", function()
  local fixtures = require("tests.fixtures")
  local fixture = fixtures.create()
  vim.fn.writefile({ "tracked" }, fixture.source .. "/dot_alpha")
  vim.fn.writefile({ "tracked" }, fixture.destination .. "/.alpha")
  vim.fn.writefile({ "untracked" }, fixture.destination .. "/.beta")
  vim.fn.mkdir(fixture.destination .. "/nested", "p")
  vim.fn.writefile({ "inside" }, fixture.destination .. "/nested/file")

  local cli = require("chezmoi_workbench.cli")
  cli.setup({ config = fixture.config, destination = fixture.destination, state = fixture.state })

  local ok, err = xpcall(function()
    local result = nil
    require("chezmoi_workbench.unmanaged").scan(fixture.destination, cli, function(items, message)
      result = { items = items, message = message }
    end)

    assert(
      vim.wait(5000, function()
        return result ~= nil
      end),
      "browser scan did not complete"
    )
    assert(result.items, tostring(result.message))

    local names = {}
    for _, item in ipairs(result.items) do
      names[#names + 1] = item.name
    end
    assert(vim.deep_equal(names, { "nested", ".beta" }), vim.inspect(names))
  end, debug.traceback)

  fixture.cleanup()
  assert(ok, err)
end)

test("untracked browser navigates within its chosen scope", function()
  local fixtures = require("tests.fixtures")
  local fixture = fixtures.create()
  vim.fn.mkdir(fixture.destination .. "/nested", "p")
  vim.fn.writefile({ "inside" }, fixture.destination .. "/nested/file")

  local cli = require("chezmoi_workbench.cli")
  cli.setup({ config = fixture.config, destination = fixture.destination, state = fixture.state })

  local ok, err = xpcall(function()
    local state = require("chezmoi_workbench.unmanaged").open(
      fixture.destination,
      cli,
      function() end
    )
    assert(
      vim.wait(5000, function()
        return state.items and #state.items == 1
      end),
      "browser did not list the directory"
    )

    vim.api.nvim_win_set_cursor(state.win, { state.row_for_item(1), 0 })
    state.select()
    assert(
      vim.wait(5000, function()
        return state.current == fixture.destination .. "/nested"
      end),
      "browser did not enter the directory"
    )

    state.parent()
    assert(state.current == fixture.destination)
    state.parent()
    assert(state.current == fixture.destination, "browser escaped its scope")
    state.close()
  end, debug.traceback)

  pcall(vim.cmd, "only")
  fixture.cleanup()
  assert(ok, err)
end)

test("scoped browser adds one selected file without recursive tracking", function()
  local fixtures = require("tests.fixtures")
  local fixture = fixtures.create()
  local destination = vim.fn.getcwd()
    .. "/.test-destination-"
    .. vim.fn.fnamemodify(vim.fn.tempname(), ":t")
  vim.fn.mkdir(destination .. "/nested", "p")
  local live = destination .. "/.new file"
  vim.fn.writefile({ "selected" }, live)
  vim.fn.writefile({ "not selected" }, destination .. "/nested/file")

  local cli = require("chezmoi_workbench.cli")
  cli.setup({ config = fixture.config, destination = destination, state = fixture.state })

  local original_select = vim.ui.select
  vim.ui.select = function(choices, _, callback)
    callback(choices[1])
  end

  local ok, err = xpcall(function()
    local result = nil
    require("chezmoi_workbench.unmanaged").add(
      {
        name = ".new file",
        path = live,
        kind = "file",
        eligible = true,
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
      "add did not complete"
    )
    assert(result[1] == true, tostring(result[2]))
    assert(table.concat(vim.fn.readfile(fixture.source .. "/dot_new file"), "\n") == "selected")
    assert(vim.fn.filereadable(fixture.source .. "/nested/file") == 0)
  end, debug.traceback)

  vim.ui.select = original_select
  fixture.cleanup()
  vim.fn.delete(destination, "rf")
  assert(ok, err)
end)

test("untracked browser does not add a binary file", function()
  local fixtures = require("tests.fixtures")
  local fixture = fixtures.create()
  local path = fixture.destination .. "/binary"
  local file = assert(io.open(path, "wb"))
  file:write("one\0two")
  file:close()

  local original_select = vim.ui.select
  vim.ui.select = function(_, _, callback)
    callback(nil)
  end

  local result = nil
  require("chezmoi_workbench.unmanaged").add({
    name = "binary",
    path = path,
    kind = "file",
    eligible = true,
  }, {
    run = function()
      error("chezmoi should not add binary data")
    end,
  }, function(success, message)
    result = { success, message }
  end)

  assert(result and result[1] == false)
  assert(result[2]:find("text", 1, true))
  vim.ui.select = original_select
  fixture.cleanup()
end)

test("untracked browser rechecks a file after add confirmation", function()
  local fixtures = require("tests.fixtures")
  local fixture = fixtures.create()
  local path = fixture.destination .. "/changed"
  vim.fn.writefile({ "text" }, path)

  local original_select = vim.ui.select
  vim.ui.select = function(choices, _, callback)
    local file = assert(io.open(path, "wb"))
    file:write("binary\0now")
    file:close()
    callback(choices[1])
  end

  local cli = require("chezmoi_workbench.cli")
  cli.setup({ config = fixture.config, destination = fixture.destination, state = fixture.state })

  local result = nil
  require("chezmoi_workbench.unmanaged").add(
    {
      name = "changed",
      path = path,
      kind = "file",
      eligible = true,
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
    "add did not complete"
  )
  assert(result[1] == false)
  assert(result[2]:find("text", 1, true), tostring(result[2]))
  assert(vim.fn.filereadable(fixture.source .. "/changed") == 0)
  vim.ui.select = original_select
  fixture.cleanup()
end)
