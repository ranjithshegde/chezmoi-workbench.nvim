local file_safety = require("chezmoi_workbench.file_safety")

local M = {}

local MANAGED = { "managed", "--format=json", "--path-style=all" }
local STATUS = { "status", "--path-style=absolute" }

local function command_error(result, name)
  local message = (result.stderr or ""):gsub("%s+$", "")
  return message ~= "" and message or ("chezmoi " .. name .. " failed")
end

local function decode_inventory(result)
  local ok, inventory = pcall(vim.json.decode, result.stdout)
  if not ok or type(inventory) ~= "table" then
    return nil, "chezmoi managed returned invalid JSON"
  end
  return inventory
end

local function parse_status(output)
  local statuses = {}

  for line in (output .. "\n"):gmatch("(.-)\n") do
    if line ~= "" and line:sub(3, 3) == " " then
      statuses[line:sub(4)] = line:sub(1, 2)
    end
  end

  return statuses
end

local function text_file_reason(source, destination)
  local source_text = file_safety.text_state(source)
  local live_text = file_safety.text_state(destination)

  if source_text == nil or live_text == nil then
    return "source or live file is unreadable"
  end

  if not source_text or not live_text then
    return "binary file"
  end
end

local function classify(relative, mapping, groups)
  local source = mapping.sourceAbsolute
  local destination = mapping.absolute
  local source_stat = source and vim.uv.fs_lstat(source)
  local live_stat = destination and vim.uv.fs_lstat(destination)
  local kind, reason

  if groups.encrypted[relative] then
    kind, reason = "encrypted", "encrypted"
  elseif groups.symlinks[relative] then
    kind, reason = "symlink", "symlink"
  elseif groups.dirs[relative] then
    kind = "directory"
    if not source_stat or not live_stat then
      reason = "source or live directory is missing"
    elseif source_stat.type ~= "directory" or live_stat.type ~= "directory" then
      reason = "source and live must both be directories"
    end
  elseif not groups.files[relative] then
    kind, reason = "other", "unsupported target type"
  elseif not source_stat then
    kind, reason = "file", "source file is missing"
  elseif not live_stat then
    kind, reason = "file", "live file is missing"
  elseif source_stat.type ~= "file" or live_stat.type ~= "file" then
    kind, reason = "other", "source and live must be regular files"
  else
    local is_template = mapping.sourceRelative and mapping.sourceRelative:sub(-5) == ".tmpl"
    kind = is_template and "template" or "file"
    reason = text_file_reason(source, destination)
  end

  return kind, reason
end

function M.load(cli, callback)
  local function fail(message)
    callback({ items = {}, error = message })
  end

  cli.run(MANAGED, {}, function(result)
    if result.code ~= 0 then
      fail(command_error(result, "managed"))
      return
    end

    local inventory, decode_error = decode_inventory(result)
    if not inventory then
      fail(decode_error)
      return
    end

    cli.run(STATUS, {}, function(status_result)
      if status_result.code ~= 0 then
        fail(command_error(status_result, "status"))
        return
      end

      local statuses = parse_status(status_result.stdout)
      local groups = {}
      local names = { "files", "encrypted", "symlinks", "dirs" }

      local function load_group(index)
        if index > #names then
          local items = {}

          for relative, mapping in pairs(inventory) do
            local status = statuses[mapping.absolute]

            if not status and groups.dirs[relative] then
              local prefix = mapping.absolute .. "/"
              for changed_path in pairs(statuses) do
                if changed_path:sub(1, #prefix) == prefix then
                  status = " M"
                  break
                end
              end
            end

            if status then
              local kind, reason = classify(relative, mapping, groups)
              items[#items + 1] = {
                relative = relative,
                destination = mapping.absolute,
                source = mapping.sourceAbsolute,
                status = status,
                kind = kind,
                eligible = reason == nil,
                reason = reason,
              }
            end
          end

          table.sort(items, function(left, right)
            return left.relative < right.relative
          end)
          callback({ items = items })
          return
        end

        local name = names[index]
        local args = vim.list_extend(vim.deepcopy(MANAGED), { "--include=" .. name })

        cli.run(args, {}, function(group_result)
          if group_result.code ~= 0 then
            fail(command_error(group_result, "managed --include=" .. name))
            return
          end

          local group, group_error = decode_inventory(group_result)
          if not group then
            fail(group_error)
            return
          end

          groups[name] = group
          load_group(index + 1)
        end)
      end

      load_group(1)
    end)
  end)
end

return M
