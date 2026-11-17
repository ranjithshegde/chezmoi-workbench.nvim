test("source Git opens DiffBandit in the chezmoi source directory", function()
  local fixtures = require("tests.fixtures")
  local fixture = fixtures.create()
  local cli = require("chezmoi_workbench.cli")
  cli.setup({ config = fixture.config, destination = fixture.destination, state = fixture.state })

  local original = package.loaded.diffbandit
  local seen = nil
  package.loaded.diffbandit = {
    git_menu = function(opts)
      seen = opts.root
      return true
    end,
  }

  local ok, err = xpcall(function()
    local result = nil
    require("chezmoi_workbench.source_git").open("menu", cli, function(success, message)
      result = { success, message }
    end)

    assert(
      vim.wait(5000, function()
        return result ~= nil
      end),
      "Git menu callback did not run"
    )
    assert(result[1] == true, tostring(result[2]))
    assert(seen == fixture.source, vim.inspect(seen))
  end, debug.traceback)

  package.loaded.diffbandit = original
  fixture.cleanup()
  assert(ok, err)
end)

test("source Git pull confirms the upstream and runs only in the source repository", function()
  local original_system = vim.system
  local original_select = vim.ui.select
  local seen = {}
  local prompt = nil
  local root = "/tmp/chezmoi source with spaces"

  vim.system = function(argv, _, callback)
    seen[#seen + 1] = argv
    local operation = argv[4]
    local stdout = operation == "rev-parse" and "origin/main\n" or ""
    callback({ code = 0, stdout = stdout, stderr = "" })
    return {}
  end
  vim.ui.select = function(choices, opts, callback)
    prompt = opts.prompt
    callback(choices[1])
  end

  local ok, err = xpcall(function()
    local result = nil
    require("chezmoi_workbench.source_git").sync("pull", {
      source_path = function(callback)
        callback(root)
      end,
    }, function(success, message)
      result = { success, message }
    end)

    assert(
      vim.wait(5000, function()
        return result ~= nil
      end),
      "pull did not complete"
    )
    assert(result[1] == true, tostring(result[2]))
    assert(prompt:find("origin/main", 1, true), prompt)
    assert(vim.deep_equal(seen[#seen], { "git", "-C", root, "pull", "--ff-only" }))
  end, debug.traceback)

  vim.system = original_system
  vim.ui.select = original_select
  assert(ok, err)
end)

test("source Git push does not run when confirmation is cancelled", function()
  local original_system = vim.system
  local original_select = vim.ui.select
  local seen = {}

  vim.system = function(argv, _, callback)
    seen[#seen + 1] = argv
    callback({ code = 0, stdout = "origin/main\n", stderr = "" })
    return {}
  end
  vim.ui.select = function(_, _, callback)
    callback(nil)
  end

  local ok, err = xpcall(function()
    local result = nil
    require("chezmoi_workbench.source_git").sync("push", {
      source_path = function(callback)
        callback("/tmp/source")
      end,
    }, function(success, message)
      result = { success, message }
    end)

    assert(
      vim.wait(5000, function()
        return result ~= nil
      end),
      "push confirmation did not complete"
    )
    assert(result[1] == false and result[2] == "Cancelled")
    assert(#seen == 1, "push ran without confirmation")
  end, debug.traceback)

  vim.system = original_system
  vim.ui.select = original_select
  assert(ok, err)
end)
