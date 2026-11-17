local M = {}

function M.text_state(path)
  local file = vim.uv.fs_open(path, "r", 0)
  if not file then
    return nil
  end

  local offset = 0

  while true do
    local content = vim.uv.fs_read(file, 8192, offset)
    if not content then
      vim.uv.fs_close(file)
      return nil
    end

    if content:find("\0", 1, true) then
      vim.uv.fs_close(file)
      return false
    end

    if #content < 8192 then
      vim.uv.fs_close(file)
      return true
    end

    offset = offset + #content
  end
end

return M
