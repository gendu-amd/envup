-- Convert a Docker-view compile_commands.json into the host's path namespace.
-- Usage: nvim --clean --headless -l clangd-cdb.lua INPUT OUTPUT MAPPINGS
-- MAPPINGS is tab-separated: container path<TAB>host path, most specific first.

local input, output, mapping_file
if type(arg) == "table" then
  input, output, mapping_file = arg[1], arg[2], arg[3]
else
  input, output, mapping_file = ...
end
if not input or not output or not mapping_file then
  error "usage: clangd-cdb.lua INPUT OUTPUT MAPPINGS"
end

local function read(path)
  local file = assert(io.open(path, "rb"))
  local value = file:read "*a"
  file:close()
  return value
end

local mappings = {}
for line in read(mapping_file):gmatch "[^\r\n]+" do
  local container, host = line:match "^([^\t]+)\t(.+)$"
  if container and host then
    mappings[#mappings + 1] = { container = container, host = host }
  end
end
assert(#mappings > 0, "no Docker mount mappings supplied")

local function replace_plain(value, from, to)
  local out, at = {}, 1
  while true do
    local first, last = value:find(from, at, true)
    if not first then
      out[#out + 1] = value:sub(at)
      return table.concat(out)
    end
    out[#out + 1] = value:sub(at, first - 1)
    out[#out + 1] = to
    at = last + 1
  end
end

-- The mount list is sorted longest first. A mount matches a complete path
-- component only. In particular /work must never rewrite /workspace.
local changed = 0
local function map_path(path)
  if path:sub(1, 1) ~= "/" then return path end
  for _, mapping in ipairs(mappings) do
    local prefix = mapping.container
    if path == prefix or path:sub(1, #prefix + 1) == prefix .. "/" then
      changed = changed + 1
      return mapping.host .. path:sub(#prefix + 1)
    end
  end
  return path
end

local options = { "-I", "-L", "-F", "-B", "-o", "-isystem", "-iquote", "-idirafter", "-include",
  "-imacros", "-isysroot", "-iframework", "--sysroot=", "--gcc-toolchain=", "-resource-dir=", "@" }
local function map_argument(arg)
  if arg:sub(1, 1) == "/" then return map_path(arg) end
  for _, option in ipairs(options) do
    if arg:sub(1, #option + 1) == option .. "/" then
      return option .. map_path(arg:sub(#option + 1))
    end
  end
  return arg
end

-- CMake's command form quotes spaces and backslashes. Read one word at a
-- time without executing it. Keep untouched words (including defines) verbatim.
local function map_command(command)
  local out, at = {}, 1
  while at <= #command do
    local start = command:find("%S", at)
    if not start then out[#out + 1] = command:sub(at); break end
    out[#out + 1] = command:sub(at, start - 1)
    at = start
    local word, quote = {}, nil
    while at <= #command do
      local c = command:sub(at, at)
      if not quote and c:match("%s") then break end
      if c == quote then
        quote = nil
      elseif not quote and (c == '"' or c == "'") then
        quote = c
      elseif c == "\\" and quote ~= "'" and at < #command then
        at = at + 1
        word[#word + 1] = command:sub(at, at)
      else
        word[#word + 1] = c
      end
      at = at + 1
    end
    local arg = table.concat(word)
    local mapped = map_argument(arg)
    if mapped == arg then
      out[#out + 1] = command:sub(start, at - 1)
    elseif mapped:find("[^%w_./+=:@,-]") then
      out[#out + 1] = '"' .. mapped:gsub('([\\$"])', '\\%1'):gsub(string.char(96), '\\%0') .. '"'
    else
      out[#out + 1] = mapped
    end
  end
  return table.concat(out)
end

local database = vim.json.decode(read(input))
assert(vim.islist(database), "compile database is not a JSON array")
for _, entry in ipairs(database) do
  for _, field in ipairs({ "directory", "file", "output" }) do
    if entry[field] then entry[field] = map_path(entry[field]) end
  end
  for index, arg in ipairs(entry.arguments or {}) do
    entry.arguments[index] = map_argument(arg)
  end
  if entry.command then entry.command = map_command(entry.command) end
end

vim.fn.mkdir(vim.fs.dirname(output), "p")
local temporary = output .. ".tmp." .. tostring(vim.uv.os_getpid())
local file = assert(io.open(temporary, "wb"))
file:write(replace_plain(vim.json.encode(database), "\\/", "/"), "\n")
file:close()
assert(vim.uv.fs_rename(temporary, output))
print(("translated %d entries (%d path-bearing strings changed)"):format(#database, changed))
