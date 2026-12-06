--!strict
--[[
				Owl - Component
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

--

local Libs = script.Parent.Parent.Libs

local Promise = require(Libs.Promise)
local Signal = require(Libs.Signal)
local Trove = require(Libs.Trove)

local OwlShared = require(script.Parent.OwlShared)
local Log = OwlShared.Logger("Component")

--

local IsServer = RunService:IsServer()
local DefaultRequireTimeout = 10

--

local OwlComponent = {}

-- > // Types \\ < --

export type ComponentType = "Server" | "Client" | "Shared"
export type ComponentClass = {[any]: any}

--

export type ComponentInstance = {
	Instance: Instance,
	Trove: any,
	[any]: any,
}

--

export type ExtensionHooks = {
	ShouldConstruct: ((component: ComponentInstance) -> boolean)?,
	Constructing: ((component: ComponentInstance) -> ())?,
	Constructed: ((component: ComponentInstance) -> ())?,
	Starting: ((component: ComponentInstance) -> ())?,
	Started: ((component: ComponentInstance) -> ())?,
	Stopping: ((component: ComponentInstance) -> ())?,
	Stopped: ((component: ComponentInstance) -> ())?,
}

--

export type Extension = {
	Name: string,
	Hooks: ExtensionHooks,
	[string]: any,
}

--

export type ComponentConfig = {
	Tag: string,
	Type: ComponentType,
	Ancestors: {Instance}?,
	Extensions: {Extension}?,
	Requires: {string | {string}}?,
	RequireTimeout: number?,
	AutoWatch: boolean?,
}

--

type ClassState = {
	Tag: string,
	Type: ComponentType,
	Allowed: boolean,
	Ancestors: {Instance},
	Extensions: {Extension},
	Requires: {string | {string}},
	RequireTimeout: number,
	AutoWatch: boolean,
	Instances: {[Instance]: ComponentInstance},
	Pending: {[Instance]: ComponentInstance},
	Tracked: {[Instance]: RBXScriptConnection},
	Watching: boolean,
	Destroyed: boolean,
	ShadowChecked: boolean,
	Trove: any,
	Added: any,
	Removed: any,
	InstanceMeta: {[string]: any},
}

--

type ObjState = {
	Class: ComponentClass,
	Active: boolean,
	Cancelled: boolean,
	AbortWait: (() -> ())?,
}

-- > // State \\ < --

local ClassStates: {[ComponentClass]: ClassState} = {}
local ClassesByTag: {[string]: {ComponentClass}} = {}
local ObjStates: {[ComponentInstance]: ObjState} = setmetatable({}, {__mode = "k"}) :: any
local _autoWatch = false

-- > // Forward declarations \\ < --

local destroyInstance: (class: ComponentClass, instance: Instance, expected: ComponentInstance?) -> ()
local watch: (class: ComponentClass) -> ()

-- > // Func : Context \\ < --

local function isContextAllowed(componentType: ComponentType): boolean
	if componentType == "Shared" then
		return true
	elseif componentType == "Server" then
		return IsServer
	end

	return not IsServer
end

-- > // Func : Report Error \\ < --

local function report(state: ClassState, phase: string, instance: Instance, err: any)
	Log:Error("%s failed (tag %q on %s):\n%s", phase, state.Tag, instance:GetFullName(), OwlShared.Hint(tostring(err), "Component"))
end

-- > // Func : Lifecycle Hooks \\ < --

local HookNames = {
	Construct = {"OwlConstruct", "Construct"},
	Start = {"OwlStart", "Start"},
	Destroy = {"OwlDestroy", "Destroy", "Stop"},
}

--

local function hookFor(class: ComponentClass, kind: "Construct" | "Start" | "Destroy"): ((ComponentInstance) -> ())?
	for _, name in ipairs(HookNames[kind]) do
		local fn = rawget(class, name)

		if type(fn) == "function" then
			return fn
		end
	end

	return nil
end

-- > // Func : Extensions \\ < --

local function fireExtensions(state: ClassState, hookName: string, obj: ComponentInstance): boolean
	for _, ext in ipairs(state.Extensions) do
		local fn = ext.Hooks and (ext.Hooks :: any)[hookName]

		if type(fn) == "function" then
			local ok, result = xpcall(fn, debug.traceback, obj)

			if not ok then
				Log:Warn("Extension %q failed in %s (tag %q): %s", tostring(ext.Name), hookName, state.Tag, tostring(result))
			elseif hookName == "ShouldConstruct" and result == false then
				return false
			end
		end
	end

	return true
end

-- > // Func : Valid Ancestor \\ < --

local function isValidAncestor(instance: Instance, ancestors: {Instance}): boolean
	if #ancestors == 0 then
		return true
	end

	for _, ancestor in ipairs(ancestors) do
		if instance:IsDescendantOf(ancestor) then
			return true
		end
	end

	return false
end

-- > // Funcs : Requires \\ < --

local function waitForChild(parent: Instance, name: string, deadline: number, meta: ObjState): Instance?
	local existing = parent:FindFirstChild(name)

	if existing then
		return existing
	end

	local remaining = deadline - os.clock()

	if remaining <= 0 then
		return nil
	end

	local thread = coroutine.running()
	local done = false
	local connection: RBXScriptConnection? = nil
	local timer: thread? = nil

	local function finish(result: Instance?)
		if done then
			return
		end

		done = true

		if connection then
			connection:Disconnect()
		end

		if timer and coroutine.running() ~= timer then
			task.cancel(timer)
		end

		meta.AbortWait = nil
		task.spawn(thread, result)
	end

	connection = parent.ChildAdded:Connect(function(child: Instance)
		if child.Name == name then
			finish(child)
		end
	end)

	timer = task.delay(remaining, finish, nil)

	meta.AbortWait = function()
		finish(nil)
	end

	return coroutine.yield()
end

--

local function waitForRequires(instance: Instance, requires: {string | {string}}, timeout: number, meta: ObjState): (boolean, string?)
	local deadline = os.clock() + timeout

	for _, requirement in ipairs(requires) do
		local path: {string} = if type(requirement) == "table" then requirement else {requirement :: string}
		local current: Instance? = instance

		for _, segment in ipairs(path) do
			current = waitForChild(current :: Instance, segment, deadline, meta)

			if meta.Cancelled then
				return false, nil
			end

			if not current then
				return false, table.concat(path, " > ")
			end
		end
	end

	return true, nil
end

-- > // Instance methods \\ < --

local InstanceMethods = {}

--

function InstanceMethods:GetComponent(classOrTag: ComponentClass | string): ComponentInstance?
	return OwlComponent.Get(self.Instance, classOrTag)
end

--

function InstanceMethods:IsActive(): boolean
	local meta = ObjStates[self]
	return meta ~= nil and meta.Active
end

--

function InstanceMethods:GetTag(): string?
	return OwlComponent.TagOf(self)
end

--

function InstanceMethods:Destroy()
	local meta = ObjStates[self]

	if meta then
		destroyInstance(meta.Class, self.Instance, self)
	end
end

--

local function makeInstanceMeta(class: ComponentClass)
	return {
		__index = function(_, key: any)
			local value = rawget(class, key)

			if value ~= nil then
				return value
			end

			return InstanceMethods[key]
		end,

		__tostring = function(obj: any)
			return ("%s on %s"):format(tostring(class), obj.Instance:GetFullName())
		end,
	}
end

-- > // Func : Construct \\ < --

local function construct(class: ComponentClass, instance: Instance)
	local state = ClassStates[class]

	if not state or not state.Watching then
		return
	end

	if state.Instances[instance] or state.Pending[instance] then
		return
	end

	if not isValidAncestor(instance, state.Ancestors) then
		return
	end

	local obj = setmetatable({
		Instance = instance,
		Trove = Trove.new(),
	}, state.InstanceMeta) :: any

	obj._trove = obj.Trove

	local meta: ObjState = {Class = class, Active = false, Cancelled = false, AbortWait = nil}
	ObjStates[obj] = meta
	state.Pending[instance] = obj

	local function abort(constructed: boolean)
		if state.Pending[instance] == obj then
			state.Pending[instance] = nil
		end

		meta.Cancelled = true

		if constructed then
			local destroyFn = hookFor(class, "Destroy")

			if destroyFn then
				local ok, err = xpcall(destroyFn, debug.traceback, obj)

				if not ok then
					report(state, "OwlDestroy", instance, err)
				end
			end
		end

		obj.Trove:Destroy()
	end

	if #state.Requires > 0 then
		local ok, missing = waitForRequires(instance, state.Requires, state.RequireTimeout, meta)

		if meta.Cancelled then
			abort(false)
			return
		end

		if not ok then
			Log:Warn("Tag %q on %s: required child %q never appeared within %gs. Component skipped.", state.Tag, instance:GetFullName(), tostring(missing), state.RequireTimeout)
			abort(false)
			return
		end
	end

	if not fireExtensions(state, "ShouldConstruct", obj) then
		abort(false)
		return
	end

	fireExtensions(state, "Constructing", obj)

	local constructFn = hookFor(class, "Construct")

	if constructFn then
		local ok, err = xpcall(constructFn, debug.traceback, obj)

		if not ok then
			report(state, "OwlConstruct", instance, err)
			abort(false)
			return
		end
	end

	if meta.Cancelled or state.Pending[instance] ~= obj then
		abort(true)
		return
	end

	state.Pending[instance] = nil
	state.Instances[instance] = obj

	fireExtensions(state, "Constructed", obj)
	fireExtensions(state, "Starting", obj)

	local startFn = hookFor(class, "Start")

	if startFn then
		local failed = false

		task.spawn(function()
			local ok, err = xpcall(startFn, debug.traceback, obj)

			if not ok then
				failed = true
				report(state, "OwlStart", instance, err)
				destroyInstance(class, instance, obj)
			end
		end)

		if failed then
			return
		end
	end

	if state.Instances[instance] ~= obj then
		return
	end

	meta.Active = true
	fireExtensions(state, "Started", obj)
	state.Added:Fire(instance, obj)
end

-- > // Func : Destroy Instance \\ < --

destroyInstance = function(class: ComponentClass, instance: Instance, expected: ComponentInstance?)
	local state = ClassStates[class]

	if not state then
		return
	end

	local pending = state.Pending[instance]

	if pending and (expected == nil or expected == pending) then
		state.Pending[instance] = nil

		local meta = ObjStates[pending]

		if meta then
			meta.Cancelled = true

			if meta.AbortWait then
				meta.AbortWait()
			end
		end

		return
	end

	local obj = state.Instances[instance]

	if not obj or (expected ~= nil and obj ~= expected) then
		return
	end

	state.Instances[instance] = nil

	local meta = ObjStates[obj]

	if meta then
		meta.Active = false
	end

	fireExtensions(state, "Stopping", obj)

	local destroyFn = hookFor(class, "Destroy")

	if destroyFn then
		local ok, err = xpcall(destroyFn, debug.traceback, obj)

		if not ok then
			report(state, "OwlDestroy", instance, err)
		end
	end

	fireExtensions(state, "Stopped", obj)
	obj.Trove:Destroy()

	state.Removed:Fire(instance, obj)
end

-- > // Funcs : Tag tracking \\ < --

local function onTagged(class: ComponentClass, instance: Instance)
	local state = ClassStates[class]

	if #state.Ancestors > 0 and not state.Tracked[instance] then
		state.Tracked[instance] = instance.AncestryChanged:Connect(function()
			if isValidAncestor(instance, state.Ancestors) then
				if not state.Instances[instance] and not state.Pending[instance] then
					task.spawn(construct, class, instance)
				end
			else
				destroyInstance(class, instance)
			end
		end)
	end

	task.spawn(construct, class, instance)
end

--

local function onUntagged(class: ComponentClass, instance: Instance)
	local state = ClassStates[class]
	local connection = state.Tracked[instance]

	if connection then
		connection:Disconnect()
		state.Tracked[instance] = nil
	end

	destroyInstance(class, instance)
end

-- > // Func : Shadowing warnings \\ < --

local ShadowAdvice = {
	Get = "Owl.Util.Component.Get(instance, %s)",
	GetAll = "Owl.Util.Component.GetAllOfType(%s)",
	WaitFor = "%s.Added",
	Watch = "Owl.Util.Component.Watch(%s)",
	IsWatching = "Owl.Util.Component.IsWatching(%s)",
	GetTag = "Owl.Util.Component.TagOf(component)",
	Destroy = "Owl.Util.Component.Destroy(%s)",
	Stop = "Owl.Util.Component.Stop(%s)",
}

--

local function checkShadowing(class: ComponentClass, state: ClassState)
	if state.ShadowChecked then
		return
	end

	state.ShadowChecked = true

	for name, advice in pairs(ShadowAdvice) do
		if rawget(class, name) ~= nil then
			local alternative = advice:format(state.Tag)

			if name == "Destroy" or name == "Stop" then
				Log:Info("Component %q: %s() is used as the instance destroy hook. To act on the class, use %s.", state.Tag, name, alternative)
			else
				Log:Warn("Component %q defines its own %s(): calling it on the class now runs yours. The framework one stays available with %s.", state.Tag, name, alternative)
			end
		end
	end
end

-- > // Funcs : Watch / Stop / Destroy \\ < --

watch = function(class: ComponentClass)
	local state = ClassStates[class]
	assert(state, "[Owl - Component] Unknown component class.")
	assert(not state.Destroyed, ("[Owl - Component] Component %q was destroyed and cannot watch again."):format(state.Tag))

	if not state.Allowed then
		Log:Warn("Component %q is Type=%q: it cannot run on the %s.", state.Tag, state.Type, if IsServer then "server" else "client")
		return
	end

	if state.Watching then
		return
	end

	checkShadowing(class, state)
	state.Watching = true

	state.Trove:Connect(CollectionService:GetInstanceAddedSignal(state.Tag), function(instance: Instance)
		onTagged(class, instance)
	end)

	state.Trove:Connect(CollectionService:GetInstanceRemovedSignal(state.Tag), function(instance: Instance)
		onUntagged(class, instance)
	end)

	for _, instance in ipairs(CollectionService:GetTagged(state.Tag)) do
		onTagged(class, instance)
	end

	Log:Info("Watching %s component %q.", state.Type, state.Tag)
end

--

local function stop(class: ComponentClass)
	local state = ClassStates[class]

	if not state or not state.Watching then
		return
	end

	state.Watching = false
	state.Trove:Clean()

	for _, connection in pairs(state.Tracked) do
		connection:Disconnect()
	end

	table.clear(state.Tracked)

	for instance in pairs(table.clone(state.Pending)) do
		destroyInstance(class, instance)
	end

	for instance in pairs(table.clone(state.Instances)) do
		destroyInstance(class, instance)
	end
end

--

local function destroyClass(class: ComponentClass)
	local state = ClassStates[class]

	if not state or state.Destroyed then
		return
	end

	stop(class)
	state.Destroyed = true

	state.Trove:Destroy()
	state.Added:Destroy()
	state.Removed:Destroy()

	local classes = ClassesByTag[state.Tag]

	if classes then
		local index = table.find(classes, class)

		if index then
			table.remove(classes, index)
		end

		if #classes == 0 then
			ClassesByTag[state.Tag] = nil
		end
	end
end

-- > // Class methods \\ < --

local ClassMethods = {}

--

function ClassMethods:Get(instance: Instance): ComponentInstance?
	local state = ClassStates[self]

	if not state or not state.Allowed then
		return nil
	end

	return state.Instances[instance]
end

--

function ClassMethods:GetAll(): {ComponentInstance}
	return OwlComponent.GetAllOfType(self)
end

--

function ClassMethods:WaitFor(instance: Instance, timeout: number?)
	local state = ClassStates[self]

	if not state or not state.Allowed then
		return Promise.reject(("[Owl - Component] WaitFor: this component cannot run on the %s."):format(if IsServer then "server" else "client"))
	end

	local existing = state.Instances[instance]

	if existing then
		return Promise.resolve(existing)
	end

	local promise = Promise.new(function(resolve, _reject, onCancel)
		local connection
		connection = state.Added:Connect(function(addedInstance: Instance, component: ComponentInstance)
			if addedInstance == instance then
				connection:Disconnect()
				resolve(component)
			end
		end)

		onCancel(function()
			connection:Disconnect()
		end)
	end)

	if timeout then
		return promise:timeout(timeout, ("[Owl - Component] WaitFor timed out after %gs (tag %q on %s)."):format(timeout, state.Tag, instance:GetFullName()))
	end

	return promise
end

--

function ClassMethods:Watch()
	watch(self)
end

--

function ClassMethods:Stop()
	stop(self)
end

--

function ClassMethods:Destroy()
	destroyClass(self)
end

--

function ClassMethods:IsWatching(): boolean
	local state = ClassStates[self]
	return state ~= nil and state.Watching
end

--

function ClassMethods:GetTag(): string
	return ClassStates[self].Tag
end

-- > // Class metatable \\ < --

local ClassMeta = {}

ClassMeta.__index = function(class: ComponentClass, key: any)
	local method = ClassMethods[key]

	if method ~= nil then
		return method
	end

	local state = ClassStates[class]

	if not state then
		return nil
	end

	if key == "Added" then
		return state.Added
	elseif key == "Removed" then
		return state.Removed
	elseif key == "Tag" or key == "_tag" then
		return state.Tag
	elseif key == "Type" or key == "_type" then
		return state.Type
	elseif key == "_allowed" then
		return state.Allowed
	end

	return nil
end

ClassMeta.__tostring = function(class: ComponentClass)
	local state = ClassStates[class]
	return ("Component(%s)"):format(if state then state.Tag else "?")
end

-- > // Func : New \\ < --

local ConfigKeys = {Tag = true, Type = true, Ancestors = true, Extensions = true, Requires = true, RequireTimeout = true, AutoWatch = true}

--

function OwlComponent.new(config: ComponentConfig): ComponentClass
	assert(type(config) == "table", "[Owl - Component] Component.new expects a config table.")
	OwlShared.WarnUnknownKeys(config, ConfigKeys, "Component.new", Log)

	assert(type(config.Tag) == "string" and #config.Tag > 0, "[Owl - Component] 'Tag' must be a non empty string.")
	assert(config.Type == "Server" or config.Type == "Client" or config.Type == "Shared", ("[Owl - Component] 'Type' must be \"Server\", \"Client\" or \"Shared\". Got: %q"):format(tostring(config.Type)))
	assert(config.Ancestors == nil or type(config.Ancestors) == "table", "[Owl - Component] 'Ancestors' must be a table of Instances.")
	assert(config.Requires == nil or type(config.Requires) == "table", "[Owl - Component] 'Requires' must be a table.")
	assert(config.RequireTimeout == nil or (type(config.RequireTimeout) == "number" and config.RequireTimeout > 0), "[Owl - Component] 'RequireTimeout' must be a positive number.")

	local class = setmetatable({}, ClassMeta)

	local state: ClassState = {
		Tag = config.Tag,
		Type = config.Type,
		Allowed = isContextAllowed(config.Type),
		Ancestors = config.Ancestors or {},
		Extensions = config.Extensions or {},
		Requires = config.Requires or {},
		RequireTimeout = config.RequireTimeout or DefaultRequireTimeout,
		AutoWatch = config.AutoWatch ~= false,
		Instances = {},
		Pending = {},
		Tracked = {},
		Watching = false,
		Destroyed = false,
		ShadowChecked = false,
		Trove = Trove.new(),
		Added = Signal.new(),
		Removed = Signal.new(),
		InstanceMeta = makeInstanceMeta(class),
	}

	ClassStates[class] = state
	ClassesByTag[state.Tag] = ClassesByTag[state.Tag] or {}
	table.insert(ClassesByTag[state.Tag], class)

	if _autoWatch and state.AutoWatch and state.Allowed then
		task.defer(function()
			if not state.Destroyed and not state.Watching then
				watch(class)
			end
		end)
	end

	return class
end

-- > // Func : Create Extension \\ < --

function OwlComponent.CreateExtension(ext: Extension): Extension
	assert(type(ext) == "table", "[Owl - Component] CreateExtension expects a table.")
	assert(type(ext.Name) == "string" and #ext.Name > 0, "[Owl - Component] Extension must have a non empty 'Name'.")
	assert(type(ext.Hooks) == "table", "[Owl - Component] Extension must have a 'Hooks' table.")

	return ext
end

-- > // Funcs : Static class API  \\ < --

function OwlComponent.Watch(class: ComponentClass)
	watch(class)
end

--

function OwlComponent.Stop(class: ComponentClass)
	stop(class)
end

--

function OwlComponent.Destroy(class: ComponentClass)
	destroyClass(class)
end

--

function OwlComponent.IsWatching(class: ComponentClass): boolean
	local state = ClassStates[class]
	return state ~= nil and state.Watching
end

-- > // Funcs : Queries \\ < --

function OwlComponent.Get(instance: Instance, classOrTag: ComponentClass | string): ComponentInstance?
	if type(classOrTag) == "string" then
		for _, class in ipairs(ClassesByTag[classOrTag] or {}) do
			local state = ClassStates[class]

			if state.Allowed and state.Instances[instance] then
				return state.Instances[instance]
			end
		end

		return nil
	end

	local state = ClassStates[classOrTag]
	return if state and state.Allowed then state.Instances[instance] else nil
end

--

function OwlComponent.GetAllOfType(class: ComponentClass): {ComponentInstance}
	local state = ClassStates[class]
	local result = {}

	if state and state.Allowed then
		for _, obj in pairs(state.Instances) do
			table.insert(result, obj)
		end
	end

	return result
end

--

function OwlComponent.GetAllByTag(tag: string): {ComponentInstance}
	local result = {}

	for _, class in ipairs(ClassesByTag[tag] or {}) do
		for _, obj in ipairs(OwlComponent.GetAllOfType(class)) do
			table.insert(result, obj)
		end
	end

	return result
end

--

function OwlComponent.GetClassesByTag(tag: string): {ComponentClass}
	return table.clone(ClassesByTag[tag] or {})
end

--

function OwlComponent.GetFromInstance(instance: Instance): {ComponentInstance}
	local result = {}

	for _, state in pairs(ClassStates) do
		if state.Allowed and state.Instances[instance] then
			table.insert(result, state.Instances[instance])
		end
	end

	return result
end

--

function OwlComponent.TagOf(obj: ComponentInstance): string?
	local meta = ObjStates[obj]

	if not meta then
		return nil
	end

	local state = ClassStates[meta.Class]
	return if state then state.Tag else nil
end

-- > // Func : Watch All \\ < --

function OwlComponent.WatchAll(log: any?): number
	local classes = {}

	for class, state in pairs(ClassStates) do
		if state.Allowed and state.AutoWatch and not state.Watching and not state.Destroyed then
			table.insert(classes, class)
		end
	end

	table.sort(classes, function(a, b)
		return ClassStates[a].Tag < ClassStates[b].Tag
	end)

	local count = 0

	for _, class in ipairs(classes) do
		local ok, err = pcall(watch, class)

		if ok then
			count += 1
		elseif log then
			log:Warn("Failed to watch component %q: %s", ClassStates[class].Tag, tostring(err))
		end
	end

	return count
end

-- > // Funcs : Internal  \\ < --

function OwlComponent._ForEachLive(fn: (ComponentInstance) -> ())
	local live = {}

	for _, state in pairs(ClassStates) do
		if state.Allowed then
			for _, obj in pairs(state.Instances) do
				local meta = ObjStates[obj]

				if meta and meta.Active then
					table.insert(live, obj)
				end
			end
		end
	end

	for _, obj in ipairs(live) do
		fn(obj)
	end
end

--

function OwlComponent._SetAutoWatch(value: boolean)
	_autoWatch = value
end

--

function OwlComponent._IsAutoWatch(): boolean
	return _autoWatch
end

--

function OwlComponent._GetRegistry(): {[ComponentClass]: {[Instance]: ComponentInstance}}
	local registry = {}

	for class, state in pairs(ClassStates) do
		if not state.Destroyed then
			registry[class] = state.Instances
		end
	end

	return registry
end

--

function OwlComponent._StopAll()
	for class, state in pairs(ClassStates) do
		if state.Watching then
			stop(class)
		end
	end
end

return OwlComponent