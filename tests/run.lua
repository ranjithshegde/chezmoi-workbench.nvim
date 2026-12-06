local tests = {}

function _G.test(name, callback)
  tests[#tests + 1] = { name = name, callback = callback }
end

dofile("tests/cli_spec.lua")
dofile("tests/entries_spec.lua")
dofile("tests/view_spec.lua")
dofile("tests/review_spec.lua")
dofile("tests/folder_spec.lua")
dofile("tests/template_edit_spec.lua")
dofile("tests/source_git_spec.lua")
dofile("tests/management_spec.lua")
dofile("tests/unmanaged_spec.lua")

local failed = 0

for _, case in ipairs(tests) do
  local ok, err = xpcall(case.callback, debug.traceback)

  if ok then
    print("PASS " .. case.name)
  else
    failed = failed + 1
    print("FAIL " .. case.name .. "\n" .. err)
  end
end

print(string.format("%d passed, %d failed", #tests - failed, failed))

if failed > 0 then
  vim.cmd("cquit")
else
  vim.cmd("qa!")
end
