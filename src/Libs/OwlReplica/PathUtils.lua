--!strict
--[[
				OwlReplica - PathUtils
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local Types = require(script.Parent.Types)

type Path = Types.Path
type PathArray = Types.PathArray

--

local CacheLimit = 1000
local PathUtils = {}

local _cache: {[string]: PathArray} = {}
local _cacheSize = 0

-- > // Func : Normalize \\ < --

function PathUtils.Normalize(path: Path): PathArray
	if type(path) == "table" then
		return path
	end

	if type(path) ~= "string" then
		error(("[OwlReplica] Invalid path %s: use {\"Stats\", \"Coins\"} or \"Stats.Coins\"."):format(tostring(path)), 3)
	end

	if path == "" then
		return {}
	end

	local cached = _cache[path]

	if cached then
		return cached
	end

	local parts = {}

	for segment in string.gmatch(path, "[^%.]+") do
		table.insert(parts, if string.match(segment, "^%d+$") then tonumber(segment) :: any else segment)
	end

	if _cacheSize >= CacheLimit then
		table.clear(_cache)
		_cacheSize = 0
	end

	_cache[path] = table.freeze(parts)
	_cacheSize += 1

	return parts
end

-- > // Func : Get \\ < --

function PathUtils.Get(root: {[any]: any}, path: PathArray, depth: number?): any
	local cursor: any = root

	for i = 1, depth or #path do
		if type(cursor) ~= "table" then
			return nil
		end

		cursor = cursor[path[i]]
	end

	return cursor
end

-- > // Func : Set \\ < --

function PathUtils.Set(root: {[any]: any}, path: PathArray, value: any): any
	assert(#path > 0, "[OwlReplica] Cannot replace the root of a replica: set its keys instead.")

	local parent = root

	for i = 1, #path - 1 do
		local key = path[i]
		local nextValue = parent[key]

		if nextValue == nil then
			nextValue = {}
			parent[key] = nextValue
		elseif type(nextValue) ~= "table" then
			error(("[OwlReplica] Invalid path %s: %q is not a table."):format(PathUtils.ToString(path), tostring(key)), 0)
		end

		parent = nextValue
	end

	local last = path[#path]
	local old = parent[last]
	parent[last] = value

	return old
end

-- > // Func : Get Table \\ < --

function PathUtils.GetTable(root: {[any]: any}, path: PathArray, method: string): {[any]: any}
	if #path == 0 then
		return root
	end

	local value = PathUtils.Get(root, path)

	if value == nil then
		value = {}
		PathUtils.Set(root, path, value)
	end

	if type(value) ~= "table" then
		error(("[OwlReplica] %s: %s is not a table."):format(method, PathUtils.ToString(path)), 0)
	end

	return value
end

-- > // Func : Append \\ < --

function PathUtils.Append(path: PathArray, key: string | number): PathArray
	local copy = table.clone(path)
	table.insert(copy, key)

	return copy
end

-- > // Funcs : Keys \\ < --

function PathUtils.ToKey(path: PathArray, depth: number?): string
	local count = depth or #path
	local parts = table.create(count)

	for i = 1, count do
		parts[i] = tostring(path[i])
	end

	return table.concat(parts, "\0")
end

--

function PathUtils.ToString(path: PathArray): string
	local parts = table.create(#path)

	for i, key in ipairs(path) do
		parts[i] = tostring(key)
	end

	return table.concat(parts, ".")
end

--

function PathUtils.PrefixKeys(path: PathArray): {string}
	local keys = table.create(#path)

	for i = 1, #path do
		keys[i] = PathUtils.ToKey(path, i)
	end

	return keys
end

-- > // Funcs : Compare \\ < --

function PathUtils.Equals(a: PathArray, b: PathArray): boolean
	if #a ~= #b then
		return false
	end

	for i = 1, #a do
		if a[i] ~= b[i] then
			return false
		end
	end

	return true
end

--

function PathUtils.StartsWith(path: PathArray, prefix: PathArray): boolean
	if #prefix > #path then
		return false
	end

	for i = 1, #prefix do
		if path[i] ~= prefix[i] then
			return false
		end
	end

	return true
end

return PathUtils