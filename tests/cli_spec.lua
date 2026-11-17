local fixtures = require("tests.fixtures")

local function with_fixture(callback)
  local fixture = fixtures.create()
  local ok, err = xpcall(function()
    callback(fixture)
  end, debug.traceback)

  fixture.cleanup()
  assert(ok, err)
end

test("source_path reads the source directory from an isolated chezmoi config", function()
  with_fixture(function(fixture)
    local cli = require("chezmoi_workbench.cli")
    cli.setup({ config = fixture.config, destination = fixture.destination, state = fixture.state })

    local path, error_message, callback_fast
    cli.source_path(function(value, err)
      path, error_message = value, err
      callback_fast = vim.in_fast_event()
    end)

    assert(
      vim.wait(5000, function()
        return path ~= nil or error_message ~= nil
      end),
      "source_path callback timed out"
    )
    assert(error_message == nil, tostring(error_message))
    assert(path == fixture.source, vim.inspect({ expected = fixture.source, actual = path }))
    assert(callback_fast == false, "source_path callback ran in a fast event")
  end)
end)

test("source_path passes exact argv and preserves a path with spaces", function()
  local cli = require("chezmoi_workbench.cli")
  local actual_argv

  cli.setup({
    config = "/tmp/config with spaces.toml",
    destination = "/tmp/live files",
    state = "/tmp/state with spaces.db",
    system = function(argv, _, callback)
      actual_argv = argv
      callback({ code = 0, stdout = "/tmp/source files\n", stderr = "" })
    end,
  })

  local path, error_message
  cli.source_path(function(value, err)
    path, error_message = value, err
  end)

  assert(
    vim.wait(1000, function()
      return path ~= nil or error_message ~= nil
    end),
    "source_path callback timed out"
  )
  assert(
    vim.deep_equal(actual_argv, {
      "chezmoi",
      "--config",
      "/tmp/config with spaces.toml",
      "--destination",
      "/tmp/live files",
      "--persistent-state",
      "/tmp/state with spaces.db",
      "source-path",
    }),
    vim.inspect(actual_argv)
  )
  assert(path == "/tmp/source files")
  assert(error_message == nil)
end)

test("source_path reports a chezmoi command failure", function()
  local cli = require("chezmoi_workbench.cli")

  cli.setup({
    system = function(_, _, callback)
      callback({ code = 7, stdout = "", stderr = "config is invalid\n" })
    end,
  })

  local path, error_message
  cli.source_path(function(value, err)
    path, error_message = value, err
  end)

  assert(
    vim.wait(1000, function()
      return path ~= nil or error_message ~= nil
    end),
    "source_path callback timed out"
  )
  assert(path == nil)
  assert(error_message == "config is invalid")
end)
