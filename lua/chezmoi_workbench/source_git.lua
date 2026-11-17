local M = {}

local METHODS = {
  menu = "git_menu",
  panel = "commit_panel",
  log = "git_log",
}

local function load_diffbandit()
  local loaded, diffbandit = pcall(require, "diffbandit")

  if not loaded then
    pcall(vim.cmd, "packadd diffbandit.nvim")
    loaded, diffbandit = pcall(require, "diffbandit")
  end

  if not loaded or type(diffbandit) ~= "table" then
    return nil, "DiffBandit is not available"
  end

  return diffbandit
end

function M.open(kind, cli, callback)
  local method = METHODS[kind]
  if not method then
    callback(false, "Unknown source Git view: " .. tostring(kind))
    return
  end

  cli.source_path(function(root, source_error)
    if not root then
      callback(false, source_error)
      return
    end

    local diffbandit, load_error = load_diffbandit()
    if not diffbandit or type(diffbandit[method]) ~= "function" then
      callback(false, load_error or "DiffBandit Git view is not available")
      return
    end

    local ok, result, view_error = pcall(diffbandit[method], { root = root })
    if not ok then
      callback(false, tostring(result))
      return
    end

    callback(result ~= nil and result ~= false, view_error)
  end)
end

local function run_git(root, args, callback)
  local argv = { "git", "-C", root }
  vim.list_extend(argv, args)

  local ok, err = pcall(vim.system, argv, { text = true }, function(result)
    vim.schedule(function()
      callback(
        result.code == 0,
        (result.code == 0 and result.stdout or result.stderr or ""):gsub("%s+$", "")
      )
    end)
  end)

  if not ok then
    callback(false, tostring(err))
  end
end

function M.sync(kind, cli, callback)
  if kind ~= "pull" and kind ~= "push" then
    callback(false, "Unknown source Git operation: " .. tostring(kind))
    return
  end

  cli.source_path(function(root, source_error)
    if not root then
      callback(false, source_error)
      return
    end

    run_git(
      root,
      { "rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}" },
      function(ok, upstream)
        if not ok or upstream == "" then
          callback(false, upstream ~= "" and upstream or "The source branch has no upstream")
          return
        end

        local label = kind == "pull" and "Pull" or "Push"
        vim.ui.select({ label, "Cancel" }, {
          prompt = label .. " source Git: " .. root .. " (upstream " .. upstream .. ")",
        }, function(choice)
          if choice ~= label then
            callback(false, "Cancelled")
            return
          end

          local args = kind == "pull" and { "pull", "--ff-only" } or { "push" }
          run_git(root, args, callback)
        end)
      end
    )
  end)
end

return M
