--!strict
--[[
				Owl - Shared
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local RunService = game:GetService("RunService")
local Promise = require(script.Parent.Parent.Libs.Promise)
local OwlHints = require(script.Parent.OwlHints)

--

local IsServer = RunService:IsServer()
local ContextLabel = if IsServer then "Server" else "Client"

--

local OwlShared = {}
local _config: {[string]: any} = {Verbose = false}

-- > // Types \\ < --

export type LogLevel = "Trace" | "Debug" | "Info" | "Success" | "Warn" | "Error"

--

export type LogEntry = {
	Context: string,
	Scope: string,
	Level: LogLevel,
	Message: string,
}

--

export type LoadOptions = {
	Deep: boolean?,
	Entrypoint: string?,
	Filter: ((module: ModuleScript) -> boolean)?,
}

--

export type LoadedModule = {
	Module: ModuleScript,
	Result: any,
}

--

export type PhaseItem = {
	Name: string,
	[string]: any,
}

-- > // Logger \\ < --

local LevelOrder: {[LogLevel]: number} = {
	Trace = 1, Debug = 2, Info = 3, Success = 3, Warn = 4, Error = 5,
}

local LevelTag: {[LogLevel]: string} = {
	Trace = "TRACE", Debug = "DEBUG", Info = "INFO", Success = "SUCCESS", Warn = "WARN", Error = "ERROR",
}

--

local function defaultFormat(entry: LogEntry): string
	return string.format("[%s - %s] | [%s] %s", entry.Scope, entry.Context, LevelTag[entry.Level], entry.Message)
end

--

local Logger = {}
Logger.__index = Logger

-- > // Func : Logger new \\ < --

function Logger.new(scope: string)
	assert(type(scope) == "string" and #scope > 0, "[Owl] Logger scope must be a non empty string.")

	local self = setmetatable({}, Logger)
	self._scope = scope
	self._muted = false
	self._minLevel = nil :: number?
	self._format = defaultFormat

	self.info = function(msg: string, ...: any)
		self:_emit("Info", msg, ...)
	end

	self.warn = function(msg: string, ...: any)
		self:_emit("Warn", msg, ...)
	end

	self.error = function(msg: string, ...: any)
		self:_emit("Error", msg, ...)
	end

	return self
end

-- > // Func : Should Log \\ < --

function Logger:_shouldLog(level: LogLevel): boolean
	if self._muted and level ~= "Error" then
		return false
	end

	local minLevel = self._minLevel or (if _config.Verbose then LevelOrder.Info else LevelOrder.Warn)
	return LevelOrder[level] >= minLevel
end

-- > // Func : Format Message \\ < --

local function formatMessage(msg: string, ...: any): string
	local ok, formatted = pcall(string.format, msg, ...)
	return if ok then formatted else msg
end

-- > // Func : Emit \\ < --

function Logger:_emit(level: LogLevel, msg: string, ...: any)
	if not self:_shouldLog(level) then
		return
	end

	local line = self._format({
		Context = ContextLabel,
		Scope = self._scope,
		Level = level,
		Message = formatMessage(msg, ...),
	})

	if level == "Error" then
		task.spawn(error, line, 0)
	elseif level == "Warn" then
		warn(line)
	else
		print(line)
	end
end

-- > // Funcs : Level methods \\ < --

function Logger:Trace(msg: string, ...: any)
	self:_emit("Trace", msg, ...)
end

--

function Logger:Debug(msg: string, ...: any)
	self:_emit("Debug", msg, ...)
end

--

function Logger:Info(msg: string, ...: any)
	self:_emit("Info", msg, ...)
end

--

function Logger:Success(msg: string, ...: any)
	self:_emit("Success", msg, ...)
end

--

function Logger:Warn(msg: string, ...: any)
	self:_emit("Warn", msg, ...)
end

--

function Logger:Error(msg: string, ...: any)
	self:_emit("Error", msg, ...)
end

-- > // Func : Assert \\ < --

function Logger:Assert<T>(condition: T, msg: string, ...: any): T
	if not condition then
		error(("[%s - %s] %s"):format(self._scope, ContextLabel, formatMessage(msg, ...)), 2)
	end

	return condition
end

-- > // Func : Set Level \\ < --

function Logger:SetLevel(level: LogLevel)
	assert(LevelOrder[level], ("[Owl] Unknown log level %q."):format(tostring(level)))
	self._minLevel = LevelOrder[level]
end

-- > // Func : Set Format \\ < --

function Logger:SetFormat(fn: (entry: LogEntry) -> string)
	self._format = fn
end

-- > // Funcs : Mute / Unmute \\ < --

function Logger:Mute()
	self._muted = true
end

--

function Logger:Unmute()
	self._muted = false
end

-- > // Func : Child \\ < --

function Logger:Child(name: string)
	assert(type(name) == "string" and #name > 0, "[Owl] Logger:Child name must be a non empty string.")

	local child = Logger.new(self._scope .. "." .. name)
	child._minLevel = self._minLevel
	child._format = self._format
	child._muted = self._muted

	return child
end

--

setmetatable(Logger, {
	__call = function(_, scope: string)
		return Logger.new(scope)
	end,
})

export type LoggerInstance = typeof(Logger.new(""))

OwlShared.Logger = Logger

-- > // Funcs : Config \\ < --

function OwlShared.InjectConfig(config: {[string]: any})
	_config = config
end

--

function OwlShared.GetConfig(): {[string]: any}
	return _config
end

-- > // Func : Hint \\ < --

function OwlShared.Hint(message: string, context: string?): string
	if _config.Hints == false then
		return message
	end

	return OwlHints.Format(message, context)
end

-- > // Func : Deep Clone \\ < --

function OwlShared.DeepClone<T>(value: T): T
	if type(value) ~= "table" then
		return value
	end

	local copy = {}

	for key, item in pairs(value :: any) do
		copy[key] = OwlShared.DeepClone(item)
	end

	return copy :: any
end

-- > // Func : Warn Unknown Keys \\ < --

function OwlShared.WarnUnknownKeys(tbl: {[any]: any}, allowed: {[string]: boolean}, context: string, log: any)
	for key in pairs(tbl) do
		if not allowed[key] then
			local names = {}

			for name in pairs(allowed) do
				table.insert(names, name)
			end

			table.sort(names)

			local suggestion = if type(key) == "string" then OwlShared.ClosestMatch(key, names) else nil
			local hint = if suggestion then (" Did you mean %q ?"):format(suggestion) else ""

			log:Warn("%s: unknown option %q, ignored.%s", context, tostring(key), hint)
		end
	end
end

-- > // Funcs : Typo helpers \\ < --

function OwlShared.Distance(a: string, b: string): number
	local lb = #b
	local prev = table.create(lb + 1, 0)

	for j = 0, lb do
		prev[j] = j
	end

	for i = 1, #a do
		local cur = {[0] = i}
		local byteA = string.byte(a, i)

		for j = 1, lb do
			local cost = if byteA == string.byte(b, j) then 0 else 1
			cur[j] = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
		end

		prev = cur
	end

	return prev[lb]
end

--

function OwlShared.ClosestMatch(name: string, candidates: {string}, maxDistance: number?): string?
	local best: string? = nil
	local bestDistance = (maxDistance or 3) + 1
	local lowered = string.lower(name)

	for _, candidate in ipairs(candidates) do
		local d = OwlShared.Distance(lowered, string.lower(candidate))

		if d < bestDistance then
			best = candidate
			bestDistance = d
		end
	end

	return best
end

-- > // Func : Hash Name \\ < --

function OwlShared.HashName(name: string): string
	assert(type(name) == "string", "[Owl] HashName expects a string.")

	local hash = 5381

	for i = 1, #name do
		hash = bit32.band(bit32.lshift(hash, 5) + hash + string.byte(name, i), 0xFFFFFFFF)
	end

	return string.format("%08x", hash)
end

-- > // Func : Collect Modules \\ < --

local LoadOptionKeys = {Deep = true, Entrypoint = true, Filter = true}

--

function OwlShared.CollectModules(root: Instance, options: LoadOptions?): ({ModuleScript}, {Instance})
	assert(typeof(root) == "Instance", "[Owl] Expected an Instance (a Folder) to load modules from.")

	local opts = options or {}
	local deep = opts.Deep == true
	local entrypoint = opts.Entrypoint
	local filter = opts.Filter

	assert(entrypoint == nil or (type(entrypoint) == "string" and #entrypoint > 0), "[Owl] LoadOptions.Entrypoint must be a non empty string.")
	assert(filter == nil or type(filter) == "function", "[Owl] LoadOptions.Filter must be a function.")

	local found: {ModuleScript} = {}
	local skipped: {Instance} = {}

	local function visit(container: Instance)
		for _, child in ipairs(container:GetChildren()) do
			if child:IsA("ModuleScript") then
				table.insert(found, child)

				if deep then
					visit(child)
				end

			elseif entrypoint ~= nil then
				local main = child:FindFirstChild(entrypoint)

				if main and main:IsA("ModuleScript") then
					table.insert(found, main)
				elseif deep then
					visit(child)
				elseif child:FindFirstChildWhichIsA("ModuleScript") then
					table.insert(skipped, child)
				end

			elseif deep then
				visit(child)
			end
		end
	end

	visit(root)

	table.sort(found, function(a, b)
		return a:GetFullName() < b:GetFullName()
	end)

	if filter then
		local filtered = {}

		for _, module in ipairs(found) do
			if filter(module) then
				table.insert(filtered, module)
			end
		end

		found = filtered
	end

	return found, skipped
end

-- > // Func : Load Modules \\ < --

function OwlShared.LoadModules(root: Instance, options: LoadOptions?, log: any): {LoadedModule}
	if options ~= nil then
		assert(type(options) == "table", "[Owl] Load options must be a table.")
		OwlShared.WarnUnknownKeys(options, LoadOptionKeys, "Load options", log)
	end

	local modules, skipped = OwlShared.CollectModules(root, options)

	for _, folder in ipairs(skipped) do
		log:Warn("%q has no %q module, nothing was loaded from it.", folder:GetFullName(), tostring((options :: LoadOptions).Entrypoint))
	end

	local loaded: {LoadedModule} = {}
	local failures: {string} = {}

	for _, module in ipairs(modules) do
		local ok, result = pcall(require, module)

		if ok then
			table.insert(loaded, {Module = module, Result = result})
		else
			table.insert(failures, ("  - %s: %s"):format(module:GetFullName(), OwlShared.Hint(tostring(result), "Require")))
		end
	end

	if #failures > 0 then
		error(("[Owl] %d module(s) failed to load (the real error is printed above each one):\n%s"):format(#failures, table.concat(failures, "\n")), 0)
	end

	log:Info("Loaded %d module(s) from %q.", #loaded, root:GetFullName())
	return loaded
end

-- > // Func : Topological Sort \\ < --

function OwlShared.TopologicalSort(registry: {[string]: {Dependencies: {string}?}}): ({string}, string?)
	local names: {string} = {}

	for name in pairs(registry) do
		table.insert(names, name)
	end

	table.sort(names)

	local sorted: {string} = {}
	local state: {[string]: number} = {}
	local stack: {string} = {}

	local function visit(name: string): string?
		local current = state[name]

		if current == 2 then
			return nil
		end

		if current == 1 then
			local cycle = {}

			for i = (table.find(stack, name) :: number), #stack do
				table.insert(cycle, stack[i])
			end

			table.insert(cycle, name)
			return ("[Owl] Dependency cycle: %s"):format(table.concat(cycle, " -> "))
		end

		state[name] = 1
		table.insert(stack, name)

		for _, dep in ipairs(registry[name].Dependencies or {}) do
			if registry[dep] == nil then
				local suggestion = OwlShared.ClosestMatch(dep, names)
				local hint = if suggestion then (" Did you mean %q ?"):format(suggestion) else " Is its module loaded ? AddServices and AddControllers only load the direct children of the folder, pass { Deep = true } to also load sub folders and nested modules."

				return ("[Owl] %q depends on %q, which does not exist.%s"):format(name, dep, hint)
			end

			local err = visit(dep)

			if err then
				return err
			end
		end

		table.remove(stack)
		state[name] = 2
		table.insert(sorted, name)

		return nil
	end

	for _, name in ipairs(names) do
		local err = visit(name)

		if err then
			return {}, err
		end
	end

	return sorted, nil
end

-- > // Func : Run Sequential (OwlInit) \\ < --

function OwlShared.RunSequential(items: {PhaseItem}, fn: (item: PhaseItem) -> (), phase: string, timeout: number)
	return Promise.new(function(resolve, reject)
		local current: PhaseItem? = nil
		local finished = false
		local timer: thread? = nil

		if timeout > 0 then
			timer = task.delay(timeout, function()
				if finished then
					return
				end

				finished = true
				reject(("[Owl] %s of %q did not finish after %gs. Check for an infinite yield."):format(phase, if current then current.Name else "?", timeout))
			end)
		end

		for _, item in ipairs(items) do
			if finished then
				return
			end

			current = item

			debug.setmemorycategory(item.Name)
			local ok, err = xpcall(fn, debug.traceback, item)
			debug.resetmemorycategory()

			if finished then
				return
			end

			if not ok then
				finished = true

				if timer then
					task.cancel(timer)
				end

				reject(("[Owl] Error in %s of %q:\n%s"):format(phase, item.Name, OwlShared.Hint(tostring(err), phase)))
				return
			end
		end

		finished = true

		if timer then
			task.cancel(timer)
		end

		resolve()
	end)
end

-- > // Func : Run Spawned (OwlStart) \\ < --

function OwlShared.RunSpawned(items: {PhaseItem}, fn: (item: PhaseItem) -> (), phase: string, warnAfter: number, onError: ((item: PhaseItem, err: string) -> ())?, log: any)
	for _, item in ipairs(items) do
		local done = false

		task.spawn(function()
			debug.setmemorycategory(item.Name)
			local ok, err = xpcall(fn, debug.traceback, item)
			debug.resetmemorycategory()

			done = true

			if not ok then
				local message = OwlShared.Hint(tostring(err), phase)

				if onError then
					onError(item, message)
				end

				log:Error("Error in %s of %q:\n%s", phase, item.Name, message)
			end
		end)

		if warnAfter > 0 and not done then
			task.delay(warnAfter, function()
				if not done then
					log:Warn("%s of %q is still running after %gs (fine for a loop, otherwise check for an infinite yield).", phase, item.Name, warnAfter)
				end
			end)
		end
	end
end

-- > // Func : Draw Panel \\ < --

local function shorten(text: string, width: number): string
	if #text <= width then
		return text
	end

	return string.sub(text, 1, math.max(0, width - 3)) .. "..."
end

--

local function padCell(text: string, width: number, right: boolean?): string
	local value = shorten(text, width)
	local spaces = string.rep(" ", width - #value)
	return if right then spaces .. value else value .. spaces
end

--

function OwlShared.DrawPanel(title: string, headers: {string}, rows: {{string}}, rightAligned: {[number]: boolean}?): string
	local widths = {}

	for i, header in ipairs(headers) do
		widths[i] = #header
	end

	for _, row in ipairs(rows) do
		for i, cell in ipairs(row) do
			widths[i] = math.max(widths[i] or 0, #cell)
		end
	end

	local function separator(): string
		local parts = table.create(#widths)

		for i, width in ipairs(widths) do
			parts[i] = string.rep("-", width + 2)
		end

		return "+" .. table.concat(parts, "+") .. "+"
	end

	local sep = separator()

	if #title + 4 > #sep then
		widths[#widths] += #title + 4 - #sep
		sep = separator()
	end

	local inner = #sep - 4

	local function line(cells: {string}): string
		local parts = table.create(#widths)

		for i, width in ipairs(widths) do
			parts[i] = " " .. padCell(cells[i] or "", width, rightAligned and rightAligned[i]) .. " "
		end

		return "|" .. table.concat(parts, "|") .. "|"
	end

	local lines = {"", sep, "| " .. padCell(title, inner) .. " |", sep, line(headers), sep}

	if #rows == 0 then
		table.insert(lines, "| " .. padCell("(nothing to show)", inner) .. " |")
	end

	for _, row in ipairs(rows) do
		table.insert(lines, line(row))
	end

	table.insert(lines, sep)
	return table.concat(lines, "\n")
end

-- > // Func : Destroy \\ < --

function OwlShared.Destroy()
	_config = {Verbose = false}
end

return OwlShared