local M = {}

local settings = {}

function M.setup(opts)
  settings = opts or {}
end

local function command_args(args)
  local argv = { "chezmoi" }

  local flags = {
    { "--config", settings.config },
    { "--destination", settings.destination },
    { "--persistent-state", settings.state },
  }

  for _, flag in ipairs(flags) do
    if flag[2] then
      vim.list_extend(argv, flag)
    end
  end

  vim.list_extend(argv, args)
  return argv
end

function M.run(args, opts, callback)
  local system = settings.system or vim.system
  local system_opts = vim.tbl_extend("force", { text = true }, opts or {})

  local function deliver(result)
    vim.schedule(function()
      callback(result)
    end)
  end

  local ok, err = pcall(system, command_args(args), system_opts, function(result)
    deliver({
      code = result.code,
      stdout = result.stdout or "",
      stderr = result.stderr or "",
    })
  end)

  if not ok then
    deliver({ code = -1, stdout = "", stderr = tostring(err) })
  end
end

function M.source_path(callback)
  M.run({ "source-path" }, {}, function(result)
    if result.code ~= 0 then
      local error_message = result.stderr:gsub("%s+$", "")
      callback(nil, error_message ~= "" and error_message or "chezmoi source-path failed")
      return
    end

    local path = result.stdout:gsub("\r?\n$", "")

    if path == "" then
      callback(nil, "chezmoi source-path returned an empty path")
      return
    end

    callback(path, nil)
  end)
end

return M
