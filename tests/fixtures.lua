local M = {}

function M.create()
  local root = vim.fn.tempname() .. " chezmoi fixture"
  local source = root .. "/source files"
  local destination = root .. "/destination files"
  local config = root .. "/config.toml"
  local state = root .. "/state.db"

  vim.fn.mkdir(source, "p")
  vim.fn.mkdir(destination, "p")
  vim.fn.writefile({ 'sourceDir = "' .. source .. '"' }, config)

  return {
    root = root,
    source = source,
    destination = destination,
    config = config,
    state = state,
    cleanup = function()
      vim.fn.delete(root, "rf")
    end,
  }
end

return M
