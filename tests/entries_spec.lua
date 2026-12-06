local fixtures = require("tests.fixtures")

local function wait_for_result(start)
  local result
  start(function(value)
    result = value
  end)

  assert(
    vim.wait(5000, function()
      return result ~= nil
    end),
    "entries callback timed out"
  )

  return result
end

test("entries joins real chezmoi inventory and status for a changed file", function()
  local fixture = fixtures.create()
  local ok, err = xpcall(function()
    vim.fn.writefile({ "source" }, fixture.source .. "/dot_alpha")
    vim.fn.writefile({ "live" }, fixture.destination .. "/.alpha")
    vim.fn.writefile({ "same" }, fixture.source .. "/dot_same")
    vim.fn.writefile({ "same" }, fixture.destination .. "/.same")
    vim.fn.writefile({ "template" }, fixture.source .. "/dot_beta.tmpl")
    vim.fn.writefile({ "live" }, fixture.destination .. "/.beta")
    local binary_source = assert(vim.uv.fs_open(fixture.source .. "/dot_binary", "w", 420))
    assert(vim.uv.fs_write(binary_source, "source\0bytes", 0))
    assert(vim.uv.fs_close(binary_source))
    vim.fn.writefile({ "live" }, fixture.destination .. "/.binary")

    local cli = require("chezmoi_workbench.cli")
    cli.setup({ config = fixture.config, destination = fixture.destination, state = fixture.state })

    local result = wait_for_result(function(callback)
      require("chezmoi_workbench.entries").load(cli, callback)
    end)

    assert(result.error == nil, tostring(result.error))
    assert(#result.items == 3, vim.inspect(result.items))
    assert(result.items[1].relative == ".alpha")
    assert(result.items[1].destination == fixture.destination .. "/.alpha")
    assert(result.items[1].source == fixture.source .. "/dot_alpha")
    assert(result.items[1].status == " M")
    assert(result.items[1].eligible == true)
    assert(result.items[2].relative == ".beta")
    assert(result.items[2].kind == "template")
    assert(result.items[2].eligible == true)
    assert(result.items[3].relative == ".binary")
    assert(result.items[3].eligible == false)
    assert(result.items[3].reason == "binary file")
  end, debug.traceback)
  fixture.cleanup()
  assert(ok, err)
end)

test("entries keeps unsupported changed targets visible with reasons", function()
  local fixture = fixtures.create()
  local ok, err = xpcall(function()
    local names = {
      ordinary = "dot_regular",
      template = "dot_template.tmpl",
      encrypted = "encrypted_dot_secret",
      symlink = "symlink_dot_link",
      directory = "dot_folder",
      missing_source = "dot_no_source",
      missing_live = "dot_no_live",
      ["- leading space"] = "dot_- leading space",
    }

    local inventory = {}
    for relative, source_name in pairs(names) do
      local source = fixture.source .. "/" .. source_name
      local destination = fixture.destination .. "/" .. relative
      inventory[relative] = {
        absolute = destination,
        sourceAbsolute = source,
        sourceRelative = source_name,
      }

      if relative ~= "missing_source" then
        vim.fn.writefile({ "source" }, source)
      end
      if relative ~= "missing_live" then
        vim.fn.writefile({ "live" }, destination)
      end
    end

    local status_lines = {}
    for _, item in pairs(inventory) do
      status_lines[#status_lines + 1] = " M " .. item.absolute
    end

    local seen = {}
    local cli = {
      run = function(args, _, callback)
        seen[#seen + 1] = args
        local output
        if args[1] == "status" then
          output = table.concat(status_lines, "\n") .. "\n"
        elseif args[4] == "--include=files" then
          output = vim.json.encode(inventory)
        elseif args[4] == "--include=encrypted" then
          output = vim.json.encode({ encrypted = inventory.encrypted })
        elseif args[4] == "--include=symlinks" then
          output = vim.json.encode({ symlink = inventory.symlink })
        elseif args[4] == "--include=dirs" then
          output = vim.json.encode({ directory = inventory.directory })
        else
          output = vim.json.encode(inventory)
        end

        callback({ code = 0, stdout = output, stderr = "" })
      end,
    }

    local result = wait_for_result(function(callback)
      require("chezmoi_workbench.entries").load(cli, callback)
    end)

    assert(result.error == nil, tostring(result.error))
    assert(#result.items == 8, vim.inspect(result.items))

    local by_name = {}
    for _, item in ipairs(result.items) do
      by_name[item.relative] = item
    end

    assert(by_name.ordinary.eligible)
    assert(by_name.template.eligible)
    assert(by_name.template.kind == "template")
    assert(by_name["- leading space"].eligible)
    for relative, reason in pairs({
      encrypted = "encrypted",
      symlink = "symlink",
      directory = "source and live must both be directories",
      missing_source = "source file is missing",
      missing_live = "live file is missing",
    }) do
      assert(by_name[relative].eligible == false, relative)
      assert(by_name[relative].reason == reason, vim.inspect(by_name[relative]))
    end
  end, debug.traceback)
  fixture.cleanup()
  assert(ok, err)
end)

test("entries reports chezmoi failures instead of showing an empty list", function()
  local cli = {
    run = function(_, _, callback)
      callback({ code = 1, stdout = "", stderr = "bad config" })
    end,
  }

  local result = wait_for_result(function(callback)
    require("chezmoi_workbench.entries").load(cli, callback)
  end)

  assert(result.error == "bad config")
  assert(#result.items == 0)
end)
