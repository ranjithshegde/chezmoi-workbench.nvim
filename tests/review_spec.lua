local fixtures = require("tests.fixtures")

local function with_fixture(callback)
  local fixture = fixtures.create()
  local ok, err = xpcall(function()
    callback(fixture)
  end, debug.traceback)

  if type(package.loaded.diffbandit) == "table" then
    local diffbandit = require("diffbandit")
    if diffbandit.has_session() then
      pcall(diffbandit.close)
    end
  end
  fixture.cleanup()
  assert(ok, err)
end

local function pair(fixture, source_lines, live_lines)
  local source = fixture.source .. "/dot_file with spaces"
  local destination = fixture.destination .. "/.file with spaces"
  vim.fn.writefile(source_lines, source)
  vim.fn.writefile(live_lines, destination)

  return {
    source = source,
    destination = destination,
    relative = ".file with spaces",
    eligible = true,
    kind = "file",
  }
end

local function buffer_for(path)
  local bufnr = vim.fn.bufnr(path)
  assert(bufnr > 0, "DiffBandit did not open " .. path)
  return bufnr
end

local function window_for(bufnr)
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_get_buf(win) == bufnr then
      return win
    end
  end
  error("DiffBandit did not display buffer " .. bufnr)
end

local function press_buffer_key(bufnr, key)
  for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(bufnr, "n")) do
    if mapping.lhs == key then
      assert(type(mapping.callback) == "function", key .. " has no callback")
      mapping.callback()
      return
    end
  end
  error(key .. " is not mapped in buffer " .. bufnr)
end

local function active_review()
  return require("diffbandit.state").sessions[vim.api.nvim_get_current_tabpage()]
end

test("review file keys follow changed files and keep unsaved edits", function()
  with_fixture(function(fixture)
    vim.fn.writefile({ "alpha source" }, fixture.source .. "/dot_nav_alpha")
    vim.fn.writefile({ "alpha live" }, fixture.destination .. "/.nav_alpha")
    vim.fn.writefile({ "beta source" }, fixture.source .. "/dot_nav_beta")
    vim.fn.writefile({ "beta live" }, fixture.destination .. "/.nav_beta")
    local binary = assert(vim.uv.fs_open(fixture.source .. "/dot_nav_gamma", "w", 420))
    assert(vim.uv.fs_write(binary, "binary\0source", 0))
    assert(vim.uv.fs_close(binary))
    vim.fn.writefile({ "gamma live" }, fixture.destination .. "/.nav_gamma")

    require("chezmoi_workbench").setup({
      config = fixture.config,
      destination = fixture.destination,
      state = fixture.state,
    })
    vim.cmd("ChezmoiWorkbench")
    assert(vim.wait(5000, function()
      return vim.api.nvim_buf_get_lines(0, 4, 5, false)[1]:find(".nav_alpha", 1, true)
    end))

    local status_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_cursor(status_win, { 5, 0 })
    press_buffer_key(vim.api.nvim_get_current_buf(), "<CR>")
    assert(vim.wait(5000, function()
      return require("diffbandit").has_session()
    end))

    local alpha_buf = buffer_for(fixture.destination .. "/.nav_alpha")
    vim.api.nvim_buf_set_lines(alpha_buf, 0, 1, false, { "unsaved alpha" })
    press_buffer_key(alpha_buf, "]f")
    assert(vim.wait(5000, function()
      return active_review()
        and vim.api.nvim_buf_get_name(active_review().right_buf)
          == fixture.destination .. "/.nav_beta"
    end))
    assert(vim.api.nvim_buf_get_lines(alpha_buf, 0, 1, false)[1] == "unsaved alpha")
    assert(vim.api.nvim_win_get_cursor(status_win)[1] == 6)

    local beta_buf = buffer_for(fixture.destination .. "/.nav_beta")
    press_buffer_key(beta_buf, "]f")
    assert(
      vim.api.nvim_buf_get_name(active_review().right_buf) == fixture.destination .. "/.nav_beta"
    )
    press_buffer_key(beta_buf, "[f")
    assert(vim.wait(5000, function()
      return active_review()
        and vim.api.nvim_buf_get_name(active_review().right_buf)
          == fixture.destination .. "/.nav_alpha"
    end))
    assert(vim.api.nvim_win_get_cursor(status_win)[1] == 5)
    active_review():close()
    assert(vim.api.nvim_get_current_win() == status_win)
  end)
end)

test("review file keys move between templates and ordinary files", function()
  with_fixture(function(fixture)
    local template_source = fixture.source .. "/dot_nav_template_alpha.tmpl"
    vim.fn.writefile({ 'value = {{ "source" }}' }, template_source)
    vim.fn.writefile({ "value = live" }, fixture.destination .. "/.nav_template_alpha")
    vim.fn.writefile({ "beta source" }, fixture.source .. "/dot_nav_template_beta")
    vim.fn.writefile({ "beta live" }, fixture.destination .. "/.nav_template_beta")

    require("chezmoi_workbench").setup({
      config = fixture.config,
      destination = fixture.destination,
      state = fixture.state,
    })
    vim.cmd("ChezmoiWorkbench")
    assert(vim.wait(5000, function()
      return vim.api.nvim_buf_get_lines(0, 4, 5, false)[1]:find(".nav_template_alpha", 1, true)
    end))

    vim.api.nvim_win_set_cursor(0, { 5, 0 })
    press_buffer_key(vim.api.nvim_get_current_buf(), "<CR>")
    assert(vim.wait(5000, function()
      return require("diffbandit").has_session()
    end))
    assert(window_for(buffer_for(template_source)))

    vim.api.nvim_buf_set_lines(buffer_for(template_source), 0, 1, false, { "unsaved template" })
    press_buffer_key(buffer_for(template_source), "]f")
    assert(vim.wait(5000, function()
      return active_review()
        and vim.api.nvim_buf_get_name(active_review().right_buf)
          == fixture.destination .. "/.nav_template_beta"
    end))
    assert(
      vim.api.nvim_buf_get_lines(buffer_for(template_source), 0, 1, false)[1] == "unsaved template"
    )

    press_buffer_key(buffer_for(fixture.destination .. "/.nav_template_beta"), "[f")
    assert(vim.wait(5000, function()
      return active_review()
        and vim.api.nvim_buf_get_name(active_review().right_buf)
          == fixture.destination .. "/.nav_template_alpha"
    end))
    assert(window_for(buffer_for(template_source)))
  end)
end)

test("review refuses unsupported entries before opening a diff", function()
  local review = require("chezmoi_workbench.review")
  local session, err = review.open({
    source = "/tmp/template.tmpl",
    destination = "/tmp/live",
    eligible = false,
    reason = "template",
  })

  assert(session == nil)
  assert(err == "template")
end)

test("review refuses a file that became binary after the status scan", function()
  with_fixture(function(fixture)
    local entry = pair(fixture, { "source" }, { "live" })
    local file = assert(vim.uv.fs_open(entry.source, "w", 420))
    assert(vim.uv.fs_write(file, "binary\0content", 0))
    assert(vim.uv.fs_close(file))

    local session, err = require("chezmoi_workbench.review").open(entry)
    assert(session == nil)
    assert(err == "Source and live must both be readable text files", tostring(err))
  end)
end)

test("review detects binary content beyond the first read block", function()
  with_fixture(function(fixture)
    local entry = pair(fixture, { "source" }, { "live" })
    local file = assert(vim.uv.fs_open(entry.source, "w", 420))
    assert(vim.uv.fs_write(file, string.rep("a", 9000) .. "\0", 0))
    assert(vim.uv.fs_close(file))

    local session, err = require("chezmoi_workbench.review").open(entry)
    assert(session == nil)
    assert(err == "Source and live must both be readable text files", tostring(err))
  end)
end)

test("review loads an installed optional DiffBandit package", function()
  with_fixture(function(fixture)
    local entry = pair(fixture, { "source" }, { "live" })
    local session, err = require("chezmoi_workbench.review").open(entry)

    assert(session ~= nil, tostring(err))
    assert(require("diffbandit").has_session())
  end)
end)

test("template review diffs rendered output against live and edits only live", function()
  with_fixture(function(fixture)
    local source = fixture.source .. "/dot_alpha.tmpl"
    local destination = fixture.destination .. "/.alpha"
    local template = 'setting = {{ "rendered" }}'
    vim.fn.writefile({ template }, source)
    vim.fn.writefile({ "setting = live" }, destination)

    local cli = require("chezmoi_workbench.cli")
    cli.setup({ config = fixture.config, destination = fixture.destination, state = fixture.state })

    local session, error_message
    require("chezmoi_workbench.review").open_template(
      {
        source = source,
        destination = destination,
        eligible = true,
        kind = "template",
      },
      cli,
      function(opened, err)
        session, error_message = opened, err
      end
    )

    assert(
      vim.wait(5000, function()
        return session ~= nil or error_message ~= nil
      end),
      "template review timed out"
    )
    assert(session ~= nil, tostring(error_message))
    assert(require("diffbandit").has_session())

    local source_win = window_for(buffer_for(source))
    assert(vim.api.nvim_win_is_valid(source_win))

    local live_buf = buffer_for(destination)
    local live_win = window_for(live_buf)
    vim.api.nvim_set_current_win(live_win)
    vim.api.nvim_win_set_cursor(live_win, { 1, 0 })

    local reverse_result = require("diffbandit").apply_right_hunk()
    assert(reverse_result == false or reverse_result == nil)
    assert(vim.fn.readfile(source)[1] == template)

    assert(require("diffbandit").apply_left_hunk() ~= false)
    assert(vim.api.nvim_buf_get_lines(live_buf, 0, 1, false)[1] == "setting = rendered")
    assert(vim.fn.readfile(destination)[1] == "setting = live")
    assert(vim.fn.readfile(source)[1] == template)

    vim.api.nvim_buf_call(live_buf, function()
      vim.cmd("write")
    end)
    assert(vim.fn.readfile(destination)[1] == "setting = rendered")
    assert(vim.fn.readfile(source)[1] == template)
  end)
end)

test("Enter on a changed template opens its rendered DiffBandit review", function()
  with_fixture(function(fixture)
    local source = fixture.source .. "/dot_alpha.tmpl"
    local destination = fixture.destination .. "/.alpha"
    vim.fn.writefile({ 'setting = {{ "rendered" }}' }, source)
    vim.fn.writefile({ "setting = live" }, destination)

    vim.cmd("enew!")
    require("chezmoi_workbench").setup({
      config = fixture.config,
      destination = fixture.destination,
      state = fixture.state,
    })
    vim.cmd("ChezmoiWorkbench")

    assert(
      vim.wait(5000, function()
        local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
        return table.concat(lines, "\n"):find(".alpha", 1, true) ~= nil
      end),
      "template status row did not open"
    )

    vim.api.nvim_win_set_cursor(0, { 5, 0 })
    for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(0, "n")) do
      if mapping.lhs == "<CR>" then
        mapping.callback()
        break
      end
    end

    assert(
      vim.wait(5000, function()
        return type(package.loaded.diffbandit) == "table" and require("diffbandit").has_session()
      end),
      "template review did not open"
    )
    assert(buffer_for(destination) > 0)
  end)
end)

test("U on a template opens the source pane without replacing template expressions", function()
  with_fixture(function(fixture)
    local source = fixture.source .. "/dot_template_u.tmpl"
    local destination = fixture.destination .. "/.template_u"
    local expression = 'setting = {{ "rendered" }}'
    vim.fn.writefile({ expression }, source)
    vim.fn.writefile({ "setting = live" }, destination)
    vim.fn.writefile({ "other source" }, fixture.source .. "/dot_template_v")
    vim.fn.writefile({ "other live" }, fixture.destination .. "/.template_v")

    require("chezmoi_workbench").setup({
      config = fixture.config,
      destination = fixture.destination,
      state = fixture.state,
    })
    vim.cmd("ChezmoiWorkbench")
    assert(
      vim.wait(5000, function()
        local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
        return table.concat(lines, "\n"):find(".template_u", 1, true) ~= nil
      end),
      "template status row did not open"
    )

    vim.api.nvim_win_set_cursor(0, { 5, 0 })
    for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(0, "n")) do
      if mapping.lhs == "U" then
        mapping.callback()
        break
      end
    end

    assert(
      vim.wait(5000, function()
        return require("diffbandit").has_session()
      end),
      "template editor did not open"
    )
    assert(vim.api.nvim_buf_get_name(0) == source)
    assert(vim.fn.readfile(source)[1] == expression)
    press_buffer_key(buffer_for(source), "]f")
    assert(vim.wait(5000, function()
      return active_review()
        and vim.api.nvim_buf_get_name(active_review().right_buf)
          == fixture.destination .. "/.template_v"
    end))
  end)
end)

test("template review copies a literal live hunk into the source buffer", function()
  with_fixture(function(fixture)
    local source = fixture.source .. "/dot_alpha.tmpl"
    local destination = fixture.destination .. "/.alpha"
    local expression = 'host = {{ "machine" }}'
    vim.fn.writefile({ expression, "color = blue" }, source)
    vim.fn.writefile({ "host = machine", "color = red" }, destination)

    local cli = require("chezmoi_workbench.cli")
    cli.setup({ config = fixture.config, destination = fixture.destination, state = fixture.state })

    local session, error_message, controller
    require("chezmoi_workbench.review").open_template(
      {
        source = source,
        destination = destination,
        eligible = true,
        kind = "template",
      },
      cli,
      function(opened, err, edit)
        session, error_message, controller = opened, err, edit
      end
    )

    assert(
      vim.wait(5000, function()
        return session ~= nil or error_message ~= nil
      end),
      "template review timed out"
    )
    assert(session ~= nil, tostring(error_message))

    local live_buf = buffer_for(destination)
    local live_win = window_for(live_buf)
    vim.api.nvim_set_current_win(live_win)
    vim.api.nvim_win_set_cursor(live_win, { 2, 0 })

    local copy_mapping
    for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(live_buf, "n")) do
      if mapping.desc == "Copy a safe live hunk into the template" then
        copy_mapping = mapping.callback
      end
    end
    assert(type(copy_mapping) == "function", "template copy mapping is missing")
    copy_mapping()

    assert(vim.api.nvim_buf_get_lines(controller.source_buf, 1, 2, false)[1] == "color = red")
    assert(vim.api.nvim_get_current_win() == controller.source_win)
    assert(vim.fn.readfile(source)[2] == "color = blue")
    assert(vim.fn.readfile(source)[1] == expression)

    vim.api.nvim_buf_call(controller.source_buf, function()
      vim.cmd("write")
    end)
    vim.api.nvim_set_current_win(live_win)

    local still_mapped = false
    for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(live_buf, "n")) do
      if mapping.desc == "Copy a safe live hunk into the template" then
        still_mapped = true
      end
    end
    assert(still_mapped, "template actions disappeared while the review was open")
  end)
end)

test("template source changes mark rendered review stale until save refreshes it", function()
  with_fixture(function(fixture)
    local source = fixture.source .. "/dot_alpha.tmpl"
    local destination = fixture.destination .. "/.alpha"
    vim.fn.writefile({ 'host = {{ "old" }}', "color = blue" }, source)
    vim.fn.writefile({ "host = live", "color = red" }, destination)

    local cli = require("chezmoi_workbench.cli")
    cli.setup({ config = fixture.config, destination = fixture.destination, state = fixture.state })

    local session, controller, error_message
    require("chezmoi_workbench.review").open_template(
      {
        source = source,
        destination = destination,
        eligible = true,
        kind = "template",
      },
      cli,
      function(opened, err, edit)
        session, error_message, controller = opened, err, edit
      end
    )
    assert(
      vim.wait(5000, function()
        return session or error_message
      end),
      tostring(error_message)
    )

    local live_buf = buffer_for(destination)
    local live_win = window_for(live_buf)
    vim.api.nvim_buf_set_lines(live_buf, 1, 2, false, { "color = unsaved" })
    vim.api.nvim_buf_set_lines(controller.source_buf, 0, 1, false, { 'host = {{ "new" }}' })
    assert(controller.stale)

    vim.api.nvim_set_current_win(live_win)
    vim.api.nvim_win_set_cursor(live_win, { 1, 0 })
    assert(session:apply_left_hunk() == false)
    assert(vim.api.nvim_buf_get_lines(live_buf, 0, 1, false)[1] == "host = live")

    vim.api.nvim_buf_call(controller.source_buf, function()
      vim.cmd("write")
    end)
    assert(
      vim.wait(5000, function()
        return not controller.stale
      end),
      "rendered view did not refresh"
    )
    assert(vim.api.nvim_buf_get_lines(session.left_buf, 0, 1, false)[1] == "host = new")
    assert(vim.api.nvim_buf_get_lines(live_buf, 1, 2, false)[1] == "color = unsaved")
    assert(vim.bo[live_buf].modified)
  end)
end)

test("failed template render leaves source and live buffers intact", function()
  with_fixture(function(fixture)
    local source = fixture.source .. "/dot_alpha.tmpl"
    local destination = fixture.destination .. "/.alpha"
    vim.fn.writefile({ 'host = {{ "old" }}' }, source)
    vim.fn.writefile({ "host = live" }, destination)

    local cli = require("chezmoi_workbench.cli")
    cli.setup({ config = fixture.config, destination = fixture.destination, state = fixture.state })

    local session, controller, error_message
    require("chezmoi_workbench.review").open_template(
      {
        source = source,
        destination = destination,
        eligible = true,
        kind = "template",
      },
      cli,
      function(opened, err, edit)
        session, error_message, controller = opened, err, edit
      end
    )
    assert(
      vim.wait(5000, function()
        return session or error_message
      end),
      tostring(error_message)
    )

    vim.api.nvim_buf_set_lines(controller.source_buf, 0, 1, false, { "{{ invalid" })
    vim.api.nvim_buf_call(controller.source_buf, function()
      vim.cmd("write")
    end)
    assert(
      vim.wait(5000, function()
        return controller.render_error ~= nil
      end),
      "render failure was not reported"
    )
    assert(controller.stale)
    assert(vim.api.nvim_buf_get_lines(controller.source_buf, 0, 1, false)[1] == "{{ invalid")
    assert(vim.api.nvim_buf_get_lines(buffer_for(destination), 0, 1, false)[1] == "host = live")
  end)
end)

test("a closed template review ignores a pending render result", function()
  with_fixture(function(fixture)
    local source = fixture.source .. "/dot_alpha.tmpl"
    local destination = fixture.destination .. "/.alpha"
    vim.fn.writefile({ 'host = {{ "old" }}' }, source)
    vim.fn.writefile({ "host = live" }, destination)

    local deferred
    local calls = 0
    local cli = {
      run = function(_, _, callback)
        calls = calls + 1
        if calls == 1 then
          callback({ code = 0, stdout = "host = old\n", stderr = "" })
        else
          deferred = callback
        end
      end,
    }

    local session, controller, error_message
    require("chezmoi_workbench.review").open_template(
      {
        source = source,
        destination = destination,
        eligible = true,
        kind = "template",
      },
      cli,
      function(opened, err, edit)
        session, error_message, controller = opened, err, edit
      end
    )
    assert(session, tostring(error_message))

    assert(controller.refresh())
    assert(type(deferred) == "function")
    controller.detach()
    deferred({ code = 1, stdout = "", stderr = "old callback" })
    assert(controller.render_error == nil)
  end)
end)

test("template refresh rejects source edits made while rendering", function()
  with_fixture(function(fixture)
    local source = fixture.source .. "/dot_alpha.tmpl"
    local destination = fixture.destination .. "/.alpha"
    vim.fn.writefile({ 'host = {{ "old" }}' }, source)
    vim.fn.writefile({ "host = live" }, destination)

    local deferred
    local calls = 0
    local cli = {
      run = function(_, _, callback)
        calls = calls + 1
        if calls == 1 then
          callback({ code = 0, stdout = "host = old\n", stderr = "" })
        else
          deferred = callback
        end
      end,
    }

    local session, controller
    require("chezmoi_workbench.review").open_template(
      {
        source = source,
        destination = destination,
        eligible = true,
        kind = "template",
      },
      cli,
      function(opened, _, edit)
        session, controller = opened, edit
      end
    )
    assert(session)
    assert(controller.refresh())
    vim.api.nvim_buf_set_lines(controller.source_buf, 0, 1, false, { 'host = {{ "new" }}' })
    deferred({ code = 0, stdout = "host = old\n", stderr = "" })

    assert(controller.stale)
    assert(vim.api.nvim_buf_get_lines(session.left_buf, 0, 1, false)[1] == "host = old")
  end)
end)

test("review transfers one hunk in each direction and saves only on write", function()
  with_fixture(function(fixture)
    local source_lines, live_lines = {}, {}
    for index = 1, 20 do
      source_lines[index] = "same " .. index
      live_lines[index] = "same " .. index
    end
    source_lines[3], live_lines[3] = "source one", "live one"
    source_lines[17], live_lines[17] = "source two", "live two"

    local entry = pair(fixture, source_lines, live_lines)
    local session, err = require("chezmoi_workbench.review").open(entry)
    assert(session ~= nil, tostring(err))

    local source_buf = buffer_for(entry.source)
    local live_buf = buffer_for(entry.destination)
    local live_win = window_for(live_buf)
    vim.api.nvim_set_current_win(live_win)
    vim.api.nvim_win_set_cursor(live_win, { 3, 0 })

    local applied, apply_err = require("diffbandit").apply_left_hunk()
    assert(applied ~= false, tostring(apply_err))
    assert(vim.api.nvim_buf_get_lines(live_buf, 2, 3, false)[1] == "source one")
    assert(vim.fn.readfile(entry.destination)[3] == "live one")
    assert(vim.api.nvim_buf_get_lines(source_buf, 16, 17, false)[1] == "source two")

    vim.api.nvim_win_set_cursor(live_win, { 17, 0 })
    applied, apply_err = require("diffbandit").apply_right_hunk()
    assert(applied ~= false, tostring(apply_err))
    assert(vim.api.nvim_buf_get_lines(source_buf, 16, 17, false)[1] == "live two")
    assert(vim.fn.readfile(entry.source)[17] == "source two")

    vim.api.nvim_buf_call(live_buf, function()
      vim.cmd("write")
    end)
    assert(vim.fn.readfile(entry.destination)[3] == "source one")
    assert(vim.fn.readfile(entry.source)[17] == "source two")

    vim.api.nvim_buf_call(source_buf, function()
      vim.cmd("write")
    end)
    assert(vim.fn.readfile(entry.source)[17] == "live two")
    assert(vim.fn.readfile(entry.destination)[17] == "live two")
  end)
end)

test("Enter on a changed file opens its DiffBandit review", function()
  with_fixture(function(fixture)
    local entry = pair(fixture, { "source" }, { "live" })

    require("chezmoi_workbench").setup({
      config = fixture.config,
      destination = fixture.destination,
      state = fixture.state,
    })
    vim.cmd("ChezmoiWorkbench")

    assert(
      vim.wait(5000, function()
        if vim.api.nvim_buf_get_name(0) ~= "chezmoi-workbench://status" then
          return false
        end

        local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
        return table.concat(lines, "\n"):find(".file with spaces", 1, true) ~= nil
      end),
      "status list did not open"
    )

    vim.api.nvim_win_set_cursor(0, { 5, 0 })
    local enter_mapping
    for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(0, "n")) do
      if mapping.lhs == "<CR>" then
        enter_mapping = mapping.callback
      end
    end
    assert(type(enter_mapping) == "function", "Enter mapping is missing")
    enter_mapping()

    assert(
      vim.wait(5000, function()
        return type(package.loaded.diffbandit) == "table" and require("diffbandit").has_session()
      end),
      "DiffBandit review did not open"
    )
    assert(buffer_for(entry.source) > 0)
    assert(buffer_for(entry.destination) > 0)
    assert(require("diffbandit").close())
    assert(vim.api.nvim_buf_get_name(0) == "chezmoi-workbench://status")

    vim.fn.writefile({ "live" }, entry.source)
    local refresh_mapping
    for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(0, "n")) do
      if mapping.lhs == "r" then
        refresh_mapping = mapping.callback
      end
    end
    assert(type(refresh_mapping) == "function", "refresh mapping is missing")
    refresh_mapping()

    assert(
      vim.wait(5000, function()
        local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
        return table.concat(lines, "\n"):find("No changed managed files", 1, true) ~= nil
      end),
      "status list did not refresh"
    )
  end)
end)

test("review stops a hunk when its target changed on disk", function()
  with_fixture(function(fixture)
    local entry = pair(fixture, { "source" }, { "live" })
    local session, err = require("chezmoi_workbench.review").open(entry)
    assert(session ~= nil, tostring(err))

    local live_buf = buffer_for(entry.destination)
    local live_win = window_for(live_buf)
    vim.api.nvim_set_current_win(live_win)
    vim.api.nvim_win_set_cursor(live_win, { 1, 0 })

    vim.fn.writefile({ "external" }, entry.destination)
    local applied = require("diffbandit").apply_left_hunk()

    assert(applied == false or applied == nil)
    assert(vim.api.nvim_buf_get_lines(live_buf, 0, 1, false)[1] == "live")
    assert(vim.fn.readfile(entry.destination)[1] == "external")
  end)
end)

test("review also protects the source file from stale reverse transfers", function()
  with_fixture(function(fixture)
    local entry = pair(fixture, { "source" }, { "live" })
    local session, err = require("chezmoi_workbench.review").open(entry)
    assert(session ~= nil, tostring(err))

    local source_buf = buffer_for(entry.source)
    local live_win = window_for(buffer_for(entry.destination))
    vim.api.nvim_set_current_win(live_win)
    vim.api.nvim_win_set_cursor(live_win, { 1, 0 })

    vim.fn.writefile({ "external" }, entry.source)
    local applied = require("diffbandit").apply_right_hunk()

    assert(applied == false or applied == nil)
    assert(vim.api.nvim_buf_get_lines(source_buf, 0, 1, false)[1] == "source")
    assert(vim.fn.readfile(entry.source)[1] == "external")
  end)
end)

test("closing review preserves an unsaved hunk edit in its buffer", function()
  with_fixture(function(fixture)
    local entry = pair(fixture, { "source" }, { "live" })
    local session, err = require("chezmoi_workbench.review").open(entry)
    assert(session ~= nil, tostring(err))

    local live_buf = buffer_for(entry.destination)
    local live_win = window_for(live_buf)
    vim.api.nvim_set_current_win(live_win)
    vim.api.nvim_win_set_cursor(live_win, { 1, 0 })
    require("diffbandit").apply_left_hunk()

    assert(vim.bo[live_buf].modified)
    assert(vim.fn.readfile(entry.destination)[1] == "live")
    assert(require("diffbandit").close())
    assert(vim.api.nvim_buf_is_valid(live_buf))
    assert(vim.bo[live_buf].modified)
    assert(vim.api.nvim_buf_get_lines(live_buf, 0, 1, false)[1] == "source")
    assert(vim.fn.readfile(entry.destination)[1] == "live")
  end)
end)
