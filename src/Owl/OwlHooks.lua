--!strict
--[[
				Owl - Hooks
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local RunService = game:GetService("RunService")

--

local OwlShared = require(script.Parent.OwlShared)
local OwlComponent = require(script.Parent.OwlComponent)
local Log = OwlShared.Logger("Hooks")

--

local IsServer = RunService:IsServer()

--

local OwlHooks = {}
OwlHooks.WaitTimeout = 10

-- > // States \\ < --

local _owl: any = nil
local _defined: {[string]: string} = {}
local _listeners: {[string]: {(...any) -> ()}} = {}

-- > // Built-in hooks \\ < --

local Reserved: {[string]: boolean} = {
	OwlInit = true,
	OwlStart = true,
	OwlDestroy = true,
	OwlConstruct = true,
	OwlOnPlayerAdded = true,
	OwlOnPlayerReady = true,
	OwlOnPlayerRemoving = true,
	OwlOnPlayerLeft = true,
	OwlOnPlayerReadyTimeout = true,
	OwlOnCharacterAdded = true,
	OwlOnCharacterRemoving = true,
	OwlOnPlayerCharacterReady = true,
	OwlOnSpawnReady = true,
	OwlOnLocalPlayerReady = true,
	OwlOnProfileLoaded = true,
}

-- > // Hooks that only exist on one side \\ < --

local ServerOnly = {
	OwlOnPlayerAdded = true,
	OwlOnPlayerReady = true,
	OwlOnPlayerRemoving = true,
	OwlOnSpawnReady = true,
	OwlOnProfileLoaded = true,
	OwlOnPlayerReadyTimeout = true,
}

local ClientOnly = {
	OwlOnPlayerCharacterReady = true,
	OwlOnLocalPlayerReady = true,
	OwlOnPlayerLeft = true,
}

local ComponentHooks = {
	OwlConstruct = true,
	OwlStart = true,
	OwlDestroy = true,
}

-- > // Types \\ < --

type Target = {
	Object: any?,
	Fn: (...any) -> (),
	Label: string,
}

-- > // Func : Init \\ < --

function OwlHooks._Init(owl: any)
	_owl = owl
end

-- > // Func : Define \\ < --

function OwlHooks.Define(name: string, description: string?)
	assert(type(name) == "string", "[Owl - Hooks] Define expects the hook name as a string.")
	assert(string.match(name, "^Owl%u%w*$"), ("[Owl - Hooks] Invalid hook name %q: it must look like \"OwlOnSomething\" (\"Owl\" followed by an uppercase letter)."):format(name))
	assert(not Reserved[name], ("[Owl - Hooks] %q is a built-in Owl hook and cannot be redefined."):format(name))

	if _defined[name] == nil then
		_defined[name] = description or ""
	elseif description and _defined[name] == "" then
		_defined[name] = description
	end
end

-- > // Funcs : Introspection \\ < --

function OwlHooks.IsDefined(name: string): boolean
	return _defined[name] ~= nil
end

--

function OwlHooks.GetDefined(): {[string]: string}
	return table.clone(_defined)
end

-- > // Func : On \\ < --

function OwlHooks.On(name: string, fn: (...any) -> ()): () -> ()
	assert(type(fn) == "function", "[Owl - Hooks] On expects a function.")
	assert(_defined[name] ~= nil, ("[Owl - Hooks] Hook %q is not defined. Declare it first with Owl.Hooks.Define(%q)."):format(tostring(name), tostring(name)))

	local list = _listeners[name]

	if not list then
		list = {}
		_listeners[name] = list
	end

	table.insert(list, fn)

	return function()
		local index = table.find(list, fn)

		if index then
			table.remove(list, index)
		end
	end
end

-- > // Func : Collect Targets \\ < --

local function collectTargets(name: string): {Target}
	local targets: {Target} = {}

	if _owl then
		local registry: {[string]: any} = if IsServer then _owl._GetServiceRegistry() else _owl._GetControllerRegistry()

		for _, itemName in ipairs(_owl._GetInitOrder()) do
			local item = registry[itemName]

			if type(item) == "table" and type(item[name]) == "function" then
				table.insert(targets, {Object = item, Fn = item[name], Label = itemName})
			end
		end

		OwlComponent._ForEachLive(function(obj: any)
			local fn = obj[name]

			if type(fn) == "function" then
				table.insert(targets, {Object = obj, Fn = fn, Label = ("Component(%s)"):format(tostring(OwlComponent.TagOf(obj)))})
			end
		end)
	end

	for _, fn in ipairs(_listeners[name] or {}) do
		table.insert(targets, {Object = nil, Fn = fn, Label = "Hooks.On"})
	end

	return targets
end

-- > // Func : Run Handler \\ < --

local function runHandler(name: string, target: Target, ...: any)
	local ok, err

	if target.Object ~= nil then
		ok, err = xpcall(target.Fn, debug.traceback, target.Object, ...)
	else
		ok, err = xpcall(target.Fn, debug.traceback, ...)
	end

	if not ok then
		Log:Error("Error in hook %q for %s:\n%s", name, target.Label, OwlShared.Hint(tostring(err), "Hook"))
	end
end

-- > // Func : Check Fire \\ < --

local function checkFire(name: string): boolean
	assert(type(name) == "string", "[Owl - Hooks] Fire expects the hook name as a string.")

	if _defined[name] == nil then
		local names = {}

		for definedName in pairs(_defined) do
			table.insert(names, definedName)
		end

		table.sort(names)

		local suggestion = OwlShared.ClosestMatch(name, names)
		local hint = if suggestion then (" Did you mean %q ?"):format(suggestion) else (" Declare it first with Owl.Hooks.Define(%q)."):format(name)

		error(("[Owl - Hooks] Hook %q is not defined.%s"):format(name, hint), 3)
	end

	if not _owl and not _listeners[name] then
		Log:Warn("Hook %q fired before Owl.Start(): nothing was called.", name)
		return false
	end

	return true
end

-- > // Func : Fire \\ < --

function OwlHooks.Fire(name: string, ...: any): number
	if not checkFire(name) then
		return 0
	end

	local targets = collectTargets(name)

	for _, target in ipairs(targets) do
		task.spawn(runHandler, name, target, ...)
	end

	Log:Info("Hook %q fired (%d handler(s)).", name, #targets)
	return #targets
end

-- > // Func : Fire And Wait \\ < --

function OwlHooks.FireAndWait(name: string, ...: any): number
	if not checkFire(name) then
		return 0
	end

	local targets = collectTargets(name)
	local pending = #targets

	if pending == 0 then
		return 0
	end

	local thread = coroutine.running()
	local waiting = false
	local finished = false
	local timer: thread? = nil

	local function onHandlerDone()
		pending -= 1

		if pending == 0 and waiting and not finished then
			finished = true

			if timer then
				task.cancel(timer)
			end

			task.spawn(thread)
		end
	end

	for _, target in ipairs(targets) do
		task.spawn(function(...: any)
			runHandler(name, target, ...)
			onHandlerDone()
		end, ...)
	end

	if pending > 0 then
		waiting = true

		timer = task.delay(OwlHooks.WaitTimeout, function()
			if not finished then
				finished = true
				Log:Warn("FireAndWait(%q): %d handler(s) still running after %gs, not waiting anymore.", name, pending, OwlHooks.WaitTimeout)
				task.spawn(thread)
			end
		end)

		coroutine.yield()
	end

	return #targets
end

-- > // Func : Get Listeners \\ < --

function OwlHooks.GetListeners(name: string): {string}
	local labels = {}

	for _, target in ipairs(collectTargets(name)) do
		table.insert(labels, target.Label)
	end

	return labels
end

-- > // Func : Validate Names \\ < --

local function knownNames(): {string}
	local names = {}

	for name in pairs(_defined) do
		table.insert(names, name)
	end

	for name in pairs(Reserved) do
		table.insert(names, name)
	end

	table.sort(names)
	return names
end

--

local function checkItem(label: string, item: any, extraReserved: {[string]: boolean}?, isComponent: boolean)
	local names = knownNames()

	for key, value in pairs(item) do
		if type(key) == "string" and type(value) == "function" and string.match(key, "^Owl%u") then
			if not isComponent and IsServer and ClientOnly[key] then
				Log:Warn("%s defines %q: it is a client hook (controllers), it never runs in a service.", label, key)

			elseif not isComponent and not IsServer and ServerOnly[key] then
				Log:Warn("%s defines %q: it is a server hook (services), it never runs in a controller.", label, key)

			elseif not Reserved[key] and not (extraReserved and extraReserved[key]) and _defined[key] == nil then
				local suggestion = OwlShared.ClosestMatch(key, names, 2)

				if suggestion then
					Log:Warn("%s defines %q but no hook has this name. Did you mean %q ?", label, key, suggestion)
				else
					Log:Warn("%s defines %q but no hook has this name. If it is a custom hook, declare it with Owl.Hooks.Define(%q).", label, key, key)
				end
			end
		end
	end
end

--

function OwlHooks._ValidateNames()
	if not _owl then
		return
	end

	local registry: {[string]: any} = if IsServer then _owl._GetServiceRegistry() else _owl._GetControllerRegistry()

	for _, itemName in ipairs(_owl._GetInitOrder()) do
		local item = registry[itemName]

		if type(item) == "table" then
			checkItem(itemName, item, nil, false)
		end
	end

	for class in pairs(OwlComponent._GetRegistry()) do
		if (class :: any)._allowed then
			checkItem(("Component(%s)"):format(tostring((class :: any).Tag)), class, ComponentHooks, true)
		end
	end
end

-- > // Func : Destroy \\ < --

function OwlHooks._Destroy()
	_owl = nil
end

return OwlHooks