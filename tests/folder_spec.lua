local fixtures = require("tests.fixtures")

local function press(buf, key)
  for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
    if mapping.lhs == key then
      assert(type(mapping.callback) == "function")
      mapping.callback()
      return
    end
  end
  error(key .. " is not mapped")
end

local function open_folder(fixture, override_cli)
  local source = fixture.source .. "/dot_folder_actions"
  local destination = fixture.destination .. "/.folder_actions"
  vim.fn.mkdir(source, "p")
  vim.fn.mkdir(destination, "p")

  local cli = require("chezmoi_workbench.cli")
  cli.setup({ config = fixture.config, destination = fixture.destination, state = fixture.state })
  cli = override_cli or cli

  local folder, error_message
  require("chezmoi_workbench.folder_review").open(
    {
      relative = ".folder_actions",
      source = source,
      destination = destination,
      kind = "directory",
    },
    cli,
    function(opened, err)
      folder, error_message = opened, err
    end
  )

  assert(
    vim.wait(5000, function()
      return folder ~= nil or error_message ~= nil
    end),
    "folder view timed out"
  )
  assert(folder, tostring(error_message))
  return folder, source, destination
end

local function select_row(folder, relative)
  assert(
    vim.wait(5000, function()
      for _, row in ipairs(folder.visible_rows or {}) do
        if row.rel == relative then
          return true
        end
      end
      return false
    end),
    "folder row missing: " .. relative
  )

  for index, row in ipairs(folder.visible_rows) do
    if row.rel == relative then
      folder:set_selected_index(index)
      vim.api.nvim_set_current_win(folder.left_win)
      return
    end
  end
end

test("folder refresh rebuilds the rendered source snapshot", function()
  local fixture = fixtures.create()
  local folder
  local ok, err = xpcall(function()
    local source = fixture.source .. "/dot_folder_actions"
    local destination = fixture.destination .. "/.folder_actions"
    vim.fn.mkdir(source, "p")
    vim.fn.mkdir(destination, "p")
    vim.fn.writefile({ "before" }, source .. "/dot_file")
    vim.fn.writefile({ "live" }, destination .. "/.file")

    folder = open_folder(fixture)
    vim.fn.writefile({ "after" }, source .. "/dot_file")
    press(folder.left_buf, "R")

    assert(
      vim.wait(5000, function()
        return vim.fn.readfile(folder.left_root .. "/.file")[1] == "after"
      end),
      "rendered folder was not rebuilt"
    )
  end, debug.traceback)

  if folder and not folder.disposed then
    folder:close()
  end
  fixture.cleanup()
  assert(ok, err)
end)

test("folder action tracks one live-only regular file", function()
  local fixture = fixtures.create()
  local original_select = vim.ui.select
  local folder
  local ok, err = xpcall(function()
    local source = fixture.source .. "/dot_folder_actions"
    local destination = fixture.destination .. "/.folder_actions"
    vim.fn.mkdir(source, "p")
    vim.fn.mkdir(destination, "p")
    vim.fn.writefile({ "managed" }, source .. "/dot_managed")
    vim.fn.writefile({ "managed" }, destination .. "/.managed")
    vim.fn.writefile({ "new" }, destination .. "/.new")

    local cli = require("chezmoi_workbench.cli")
    local action_cli = {
      run = function(args, opts, callback)
        if args[1] == "add" then
          assert(args[#args] == destination .. "/.new")
          vim.fn.writefile({ "new" }, source .. "/dot_new")
          callback({ code = 0, stdout = "", stderr = "" })
          return
        end
        cli.run(args, opts, callback)
      end,
    }

    folder = open_folder(fixture, action_cli)
    select_row(folder, ".new")
    vim.ui.select = function(items, _, callback)
      callback(items[1])
    end
    press(folder.left_buf, "a")

    assert(
      vim.wait(5000, function()
        return vim.uv.fs_stat(source .. "/dot_new") ~= nil
      end),
      "selected file was not tracked"
    )
    assert(vim.uv.fs_stat(source .. "/dot_managed"))
    assert(
      vim.wait(5000, function()
        return vim.uv.fs_stat(folder.left_root .. "/.new") ~= nil
      end),
      "rendered folder was not refreshed"
    )
  end, debug.traceback)
  vim.ui.select = original_select
  if folder and not folder.disposed then
    folder:close()
  end
  fixture.cleanup()
  assert(ok, err)
end)

test("folder stage action stages only the selected chezmoi source file", function()
  local fixture = fixtures.create()
  local folder
  local ok, err = xpcall(function()
    local source = fixture.source .. "/dot_folder_actions"
    local destination = fixture.destination .. "/.folder_actions"
    vim.fn.mkdir(source, "p")
    vim.fn.mkdir(destination, "p")
    vim.fn.writefile({ "first source" }, source .. "/dot_first")
    vim.fn.writefile({ "first live" }, destination .. "/.first")
    vim.fn.writefile({ "second source" }, source .. "/dot_second")
    vim.fn.writefile({ "second live" }, destination .. "/.second")
    assert(vim.system({ "git", "-C", fixture.source, "init", "-q" }):wait().code == 0)

    folder = open_folder(fixture)
    select_row(folder, ".first")
    press(folder.left_buf, "S")

    assert(
      vim.wait(5000, function()
        local staged = vim
          .system({ "git", "-C", fixture.source, "diff", "--cached", "--name-only" }, {
            text = true,
          })
          :wait()
        return staged.stdout == "dot_folder_actions/dot_first\n"
      end),
      "only the selected source file should be staged"
    )
  end, debug.traceback)
  if folder and not folder.disposed then
    folder:close()
  end
  fixture.cleanup()
  assert(ok, err)
end)

test("folder apply action replaces only the selected live file", function()
  local fixture = fixtures.create()
  local original_select = vim.ui.select
  local folder
  local ok, err = xpcall(function()
    local source = fixture.source .. "/dot_folder_actions"
    local destination = fixture.destination .. "/.folder_actions"
    vim.fn.mkdir(source, "p")
    vim.fn.mkdir(destination, "p")
    vim.fn.writefile({ "first source" }, source .. "/dot_first")
    vim.fn.writefile({ "first live" }, destination .. "/.first")
    vim.fn.writefile({ "second source" }, source .. "/dot_second")
    vim.fn.writefile({ "second live" }, destination .. "/.second")

    folder = open_folder(fixture)
    select_row(folder, ".first")
    vim.ui.select = function(items, _, callback)
      callback(items[1])
    end
    press(folder.left_buf, "A")

    assert(
      vim.wait(5000, function()
        return vim.fn.readfile(destination .. "/.first")[1] == "first source"
      end),
      "selected live file was not applied"
    )
    assert(vim.fn.readfile(destination .. "/.second")[1] == "second live")
  end, debug.traceback)
  vim.ui.select = original_select
  if folder and not folder.disposed then
    folder:close()
  end
  fixture.cleanup()
  assert(ok, err)
end)

test("folder update action replaces only the selected ordinary source", function()
  local fixture = fixtures.create()
  local original_select = vim.ui.select
  local folder
  local ok, err = xpcall(function()
    local source = fixture.source .. "/dot_folder_actions"
    local destination = fixture.destination .. "/.folder_actions"
    vim.fn.mkdir(source, "p")
    vim.fn.mkdir(destination, "p")
    vim.fn.writefile({ "first source" }, source .. "/dot_first")
    vim.fn.writefile({ "first live" }, destination .. "/.first")
    vim.fn.writefile({ "second source" }, source .. "/dot_second")
    vim.fn.writefile({ "second live" }, destination .. "/.second")

    local cli = require("chezmoi_workbench.cli")
    local action_cli = {
      run = function(args, opts, callback)
        if args[1] == "add" then
          assert(args[#args] == destination .. "/.first")
          vim.fn.writefile({ "first live" }, source .. "/dot_first")
          callback({ code = 0, stdout = "", stderr = "" })
          return
        end
        cli.run(args, opts, callback)
      end,
    }

    folder = open_folder(fixture, action_cli)
    select_row(folder, ".first")
    vim.ui.select = function(items, _, callback)
      callback(items[1])
    end
    press(folder.left_buf, "U")

    assert(
      vim.wait(5000, function()
        return vim.fn.readfile(source .. "/dot_first")[1] == "first live"
      end),
      "selected source file was not updated"
    )
    assert(vim.fn.readfile(source .. "/dot_second")[1] == "second source")
    assert(
      vim.wait(5000, function()
        return vim.fn.readfile(folder.left_root .. "/.first")[1] == "first live"
      end),
      "rendered folder was not refreshed"
    )
  end, debug.traceback)
  vim.ui.select = original_select
  if folder and not folder.disposed then
    folder:close()
  end
  fixture.cleanup()
  assert(ok, err)
end)

test("folder update action opens template source without replacing expressions", function()
  local fixture = fixtures.create()
  local folder
  local ok, err = xpcall(function()
    local source = fixture.source .. "/dot_folder_actions"
    local destination = fixture.destination .. "/.folder_actions"
    local expression = 'value = {{ "rendered" }}'
    vim.fn.mkdir(source, "p")
    vim.fn.mkdir(destination, "p")
    vim.fn.writefile({ expression }, source .. "/dot_templated.tmpl")
    vim.fn.writefile({ "value = live" }, destination .. "/.templated")

    folder = open_folder(fixture)
    select_row(folder, ".templated")
    press(folder.left_buf, "U")

    assert(
      vim.wait(5000, function()
        return vim.api.nvim_buf_get_name(0) == source .. "/dot_templated.tmpl"
      end),
      "template source editor did not open"
    )
    assert(vim.fn.readfile(source .. "/dot_templated.tmpl")[1] == expression)
  end, debug.traceback)
  if type(package.loaded.diffbandit) == "table" then
    local current = require("diffbandit.state").sessions[vim.api.nvim_get_current_tabpage()]
    if current and current ~= folder then
      current:close()
    end
  end
  if folder and not folder.disposed then
    folder:close()
  end
  fixture.cleanup()
  assert(ok, err)
end)

test("managed folder review compares rendered target names and templates", function()
  local fixture = fixtures.create()
  local ok, err = xpcall(function()
    local source_dir = fixture.source .. "/dot_folder_review"
    local live_dir = fixture.destination .. "/.folder_review"
    vim.fn.mkdir(source_dir, "p")
    vim.fn.mkdir(live_dir, "p")
    vim.fn.writefile({ "target" }, source_dir .. "/dot_plain")
    vim.fn.writefile({ 'value = {{ "rendered" }}' }, source_dir .. "/dot_rendered.tmpl")
    vim.fn.writefile({ "live" }, live_dir .. "/.plain")
    vim.fn.writefile({ "value = live" }, live_dir .. "/.rendered")

    require("chezmoi_workbench").setup({
      config = fixture.config,
      destination = fixture.destination,
      state = fixture.state,
    })
    vim.cmd("ChezmoiWorkbench")
    assert(
      vim.wait(5000, function()
        local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
        return vim.iter(lines):any(function(line)
          return line:match("^..  %.folder_review$") ~= nil
        end)
      end),
      "managed folder row did not appear"
    )

    local status_buf = vim.api.nvim_get_current_buf()
    local lines = vim.api.nvim_buf_get_lines(status_buf, 0, -1, false)
    for index, line in ipairs(lines) do
      if line:match("^..  %.folder_review$") then
        vim.api.nvim_win_set_cursor(0, { index, 0 })
        break
      end
    end
    press(status_buf, "<CR>")

    assert(
      vim.wait(5000, function()
        local folder = require("diffbandit.state").sessions[vim.api.nvim_get_current_tabpage()]
        return folder and folder.left_root and folder.right_root == live_dir
      end),
      "DiffBandit folder review did not open"
    )

    local folder = require("diffbandit.state").sessions[vim.api.nvim_get_current_tabpage()]
    assert(vim.uv.fs_stat(folder.left_root .. "/.plain"))
    assert(vim.fn.readfile(folder.left_root .. "/.rendered")[1] == "value = rendered")
    assert(folder.editable_right == false)
    folder:close()
    assert(vim.uv.fs_stat(folder.left_root) == nil, "rendered snapshot was not removed")
  end, debug.traceback)
  fixture.cleanup()
  assert(ok, err)
end)
