--!strict
--[[
				Owl - Action
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local CAS = game:GetService("ContextActionService")
local UIS = game:GetService("UserInputService")

--

local Trove = require(script.Parent.Parent.Libs.Trove)
local Signal = require(script.Parent.Parent.Libs.Signal)

local OwlShared = require(script.Parent.OwlShared)
local Log = OwlShared.Logger("Action")

--

local OwlAction = {}

local ActionMap = {}
ActionMap.__index = ActionMap

local _registry: {[string]: any} = {}
local _activeStack: {any} = {}
local _bindCounter = 0

-- > // Types \\ < --

export type ActionState = "Begin" | "Change" | "End"
export type ActionCallback = (state: ActionState, inputObject: InputObject?, cancelled: boolean?) -> ()
export type ActionInput = Enum.KeyCode | Enum.UserInputType | Enum.PlayerActions

--

export type TouchButtonOptions = {
	Title: string?,
	Image: string?,
	Position: UDim2?,
	Description: string?,
}

--

export type ExtensionHooks = {
	Enabling: ((map: any) -> ())?,
	Enabled: ((map: any) -> ())?,
	Disabling: ((map: any) -> ())?,
	Disabled: ((map: any) -> ())?,
}

--

export type ActionMapConfig = {
	Name: string,
	Actions: {[string]: ActionInput | {ActionInput}},
	Priority: number?,
	CreateTouchButtons: boolean?,
	TouchButtons: {[string]: TouchButtonOptions}?,
	Extensions: {any}?,
}

-- > // Func : State \\ < --

local function stateOf(inputState: Enum.UserInputState): (ActionState, boolean)
	if inputState == Enum.UserInputState.Begin then
		return "Begin", false
	elseif inputState == Enum.UserInputState.End then
		return "End", false
	elseif inputState == Enum.UserInputState.Cancel then
		return "End", true
	end

	return "Change", false
end

-- > // Func : Normalize Inputs \\ < --

local function normalizeInputs(mapName: string, actionName: string, inputs: any): {ActionInput}
	if typeof(inputs) == "EnumItem" then
		return {inputs :: ActionInput}
	end

	assert(type(inputs) == "table" and #inputs > 0, ("[Owl - Action] %s.%s needs at least one input (Enum.KeyCode, Enum.UserInputType or Enum.PlayerActions)."):format(mapName, actionName))

	for i, input in ipairs(inputs) do
		assert(typeof(input) == "EnumItem", ("[Owl - Action] %s.%s: input #%d is not an Enum."):format(mapName, actionName, i))
	end

	return inputs
end

-- > // Func : Gamepad Keys \\ < --

local function isGamepadKey(keyCode: Enum.KeyCode): boolean
	local name = keyCode.Name
	return string.find(name, "^Button") ~= nil or string.find(name, "^DPad") ~= nil or string.find(name, "^Thumbstick") ~= nil
end

-- > // Func : Extensions \\ < --

local function runExtensionHook(map: any, hookName: string)
	for _, ext in ipairs(map._extensions) do
		local hook = ext.Hooks and ext.Hooks[hookName]

		if type(hook) == "function" then
			local ok, err = xpcall(hook, debug.traceback, map)

			if not ok then
				Log:Warn("Extension %q failed in %s for ActionMap %q: %s", tostring(ext.Name), hookName, map.Name, tostring(err))
			end
		end
	end
end

-- > // Func : Create Action Map \\ < --

local ConfigKeys = {Name = true, Actions = true, Priority = true, CreateTouchButtons = true, TouchButtons = true, Extensions = true}

--

function OwlAction.CreateActionMap(config: ActionMapConfig, priority: number?, createTouchButtons: boolean?, extensions: {any}?)
	assert(type(config) == "table", "[Owl - Action] CreateActionMap expects a config table.")
	OwlShared.WarnUnknownKeys(config, ConfigKeys, "CreateActionMap", Log)

	assert(type(config.Name) == "string" and #config.Name > 0, "[Owl - Action] ActionMap requires a non empty Name.")
	assert(type(config.Actions) == "table", "[Owl - Action] ActionMap requires an Actions table.")
	assert(not _registry[config.Name], ("[Owl - Action] ActionMap %q already exists."):format(config.Name))

	local self = setmetatable({}, ActionMap)

	self.Name = config.Name
	self.StateChanged = Signal.new()

	self._actions = {}

	for actionName, inputs in pairs(config.Actions) do
		self._actions[actionName] = normalizeInputs(config.Name, actionName, inputs)
	end

	self._priority = config.Priority or priority or Enum.ContextActionPriority.Default.Value

	if config.CreateTouchButtons ~= nil then
		self._createTouchButtons = config.CreateTouchButtons == true
	else
		self._createTouchButtons = createTouchButtons == true
	end

	self._touchButtons = table.clone(config.TouchButtons or {})
	self._extensions = config.Extensions or extensions or {}
	self._callbacks = {}
	self._casNames = {}
	self._held = {}
	self._enabled = false
	self._trove = Trove.new()
	self._trove:Add(self.StateChanged)

	_registry[self.Name] = self
	return self
end

-- > // Func : Create Extension \\ < --

function OwlAction.CreateExtension(ext: {Name: string, Hooks: ExtensionHooks})
	assert(type(ext) == "table", "[Owl - Action] CreateExtension expects a table.")
	assert(type(ext.Name) == "string" and #ext.Name > 0, "[Owl - Action] Extension requires a Name.")
	assert(type(ext.Hooks) == "table", "[Owl - Action] Extension requires a Hooks table.")
	return ext
end

-- > // Funcs : Callbacks \\ < --

function ActionMap:Bind(actionName: string, fn: ActionCallback): () -> ()
	assert(self._actions[actionName], ("[Owl - Action] ActionMap %q has no action %q."):format(self.Name, actionName))
	assert(type(fn) == "function", "[Owl - Action] Bind expects a function.")

	local list = self._callbacks[actionName]

	if not list then
		list = {}
		self._callbacks[actionName] = list
	end

	table.insert(list, fn)

	return function()
		local index = table.find(list, fn)

		if index then
			table.remove(list, index)
		end
	end
end

--

function ActionMap:Unbind(actionName: string, fn: ActionCallback?)
	assert(self._actions[actionName], ("[Owl - Action] ActionMap %q has no action %q."):format(self.Name, actionName))

	local list = self._callbacks[actionName]

	if not list then
		return
	end

	if fn then
		local index = table.find(list, fn)

		if index then
			table.remove(list, index)
		end
	else
		table.clear(list)
	end
end

-- > // Func : Dispatch \\ < --

local function runCallback(map: any, actionName: string, fn: ActionCallback, state: ActionState, inputObject: InputObject?, cancelled: boolean)
	local ok, err = (xpcall :: any)(fn, debug.traceback, state, inputObject, cancelled)

	if not ok then
		Log:Error("Error in ActionMap %q, action %q:\n%s", map.Name, actionName, OwlShared.Hint(tostring(err)))
	end
end

--

function ActionMap:_fire(actionName: string, state: ActionState, inputObject: InputObject?, cancelled: boolean): boolean
	if state == "Begin" then
		self._held[actionName] = true
	elseif state == "End" then
		self._held[actionName] = nil
	end

	self.StateChanged:Fire(actionName, state, inputObject, cancelled)

	local list = self._callbacks[actionName]

	if not list or #list == 0 then
		return false
	end

	for _, fn in ipairs(table.clone(list)) do
		task.spawn(runCallback, self, actionName, fn, state, inputObject, cancelled)
	end

	return true
end

--

function ActionMap:_dispatch(actionName: string, inputState: Enum.UserInputState, inputObject: InputObject)
	local state, cancelled = stateOf(inputState)
	local handled = self:_fire(actionName, state, inputObject, cancelled)
	return if handled then Enum.ContextActionResult.Sink else Enum.ContextActionResult.Pass
end

-- > // Funcs : Touch buttons \\ < --

function ActionMap:_applyTouchButton(actionName: string)
	local casName = self._casNames[actionName]
	local options = self._touchButtons[actionName]

	if not casName or not options then
		return
	end

	pcall(function()
		if options.Title then CAS:SetTitle(casName, options.Title) end
		if options.Image then CAS:SetImage(casName, options.Image) end
		if options.Position then CAS:SetPosition(casName, options.Position) end
		if options.Description then CAS:SetDescription(casName, options.Description) end
	end)
end

--

function ActionMap:SetTouchButton(actionName: string, options: TouchButtonOptions?)
	assert(self._actions[actionName], ("[Owl - Action] ActionMap %q has no action %q."):format(self.Name, actionName))
	self._touchButtons[actionName] = options

	if self._enabled then
		self:_unbindAction(actionName)
		self:_bindAction(actionName)
	end
end

-- > // Funcs : Bind / Unbind with CAS \\ < --

function ActionMap:_bindAction(actionName: string)
	_bindCounter += 1

	local casName = ("OwlAction_%s_%s_%d"):format(self.Name, actionName, _bindCounter)
	self._casNames[actionName] = casName

	local wantsButton = self._createTouchButtons or self._touchButtons[actionName] ~= nil

	CAS:BindActionAtPriority(
		casName,
		function(_casName: string, inputState: Enum.UserInputState, inputObject: InputObject)
			return self:_dispatch(actionName, inputState, inputObject)
		end,
		wantsButton,
		self._priority,
		table.unpack(self._actions[actionName])
	)

	self:_applyTouchButton(actionName)
end

--

function ActionMap:_unbindAction(actionName: string)
	local casName = self._casNames[actionName]

	if casName then
		CAS:UnbindAction(casName)
		self._casNames[actionName] = nil
	end

	if self._held[actionName] then
		self:_fire(actionName, "End", nil, true)
	end
end

-- > // Func : Rebind \\ < --

function ActionMap:Rebind(actionName: string, ...: ActionInput)
	assert(self._actions[actionName], ("[Owl - Action] ActionMap %q has no action %q."):format(self.Name, actionName))

	local inputs = {...}
	assert(#inputs > 0, ("[Owl - Action] Rebind(%q) needs at least one input."):format(actionName))

	self._actions[actionName] = normalizeInputs(self.Name, actionName, inputs)

	if self._enabled then
		self:_unbindAction(actionName)
		self:_bindAction(actionName)
	end

	Log:Info("ActionMap %q: action %q rebound.", self.Name, actionName)
end

--

function ActionMap:GetBindings(actionName: string): {ActionInput}
	local inputs = self._actions[actionName]
	return if inputs then table.clone(inputs) else {}
end

-- > // Funcs : Enable / Disable \\ < --

function ActionMap:Enable()
	if self._enabled then
		return
	end

	runExtensionHook(self, "Enabling")

	for actionName in pairs(self._actions) do
		self:_bindAction(actionName)
	end

	self._enabled = true
	table.insert(_activeStack, self)

	runExtensionHook(self, "Enabled")
	Log:Info("ActionMap %q enabled (priority %d).", self.Name, self._priority)
end

--

function ActionMap:Disable()
	if not self._enabled then
		return
	end

	runExtensionHook(self, "Disabling")

	for actionName in pairs(table.clone(self._casNames)) do
		self:_unbindAction(actionName)
	end

	self._enabled = false

	local index = table.find(_activeStack, self)

	if index then
		table.remove(_activeStack, index)
	end

	runExtensionHook(self, "Disabled")
	Log:Info("ActionMap %q disabled.", self.Name)
end

-- > // Funcs : State \\ < --

function ActionMap:GetState(actionName: string): boolean
	local inputs = self._actions[actionName]

	if not inputs then
		Log:Warn("GetState: unknown action %q on ActionMap %q.", actionName, self.Name)
		return false
	end

	if self._enabled then
		return self._held[actionName] == true
	end

	for _, input in ipairs(inputs) do
		if input.EnumType == Enum.KeyCode then
			if isGamepadKey(input :: Enum.KeyCode) then
				for _, gamepad in ipairs(UIS:GetConnectedGamepads()) do
					if UIS:IsGamepadButtonDown(gamepad, input :: Enum.KeyCode) then
						return true
					end
				end
			elseif UIS:IsKeyDown(input :: Enum.KeyCode) then
				return true
			end
		elseif input.EnumType == Enum.UserInputType and string.find(input.Name, "^MouseButton") then
			if UIS:IsMouseButtonPressed(input :: Enum.UserInputType) then
				return true
			end
		end
	end

	return false
end

--

ActionMap.IsHeld = ActionMap.GetState

--

function ActionMap:IsEnabled(): boolean
	return self._enabled
end

-- > // Func : Destroy \\ < --

function ActionMap:Destroy()
	self:Disable()
	self._trove:Destroy()
	_registry[self.Name] = nil
end

-- > // Funcs : Registry \\ < --

function OwlAction.GetActionMap(name: string)
	return _registry[name]
end

--

function OwlAction.GetActive(): {any}
	return table.clone(_activeStack)
end

--

function OwlAction.DisableAll()
	for _, map in ipairs(table.clone(_activeStack)) do
		map:Disable()
	end
end

--

function OwlAction._DestroyAll()
	for _, map in pairs(table.clone(_registry)) do
		map:Destroy()
	end

	table.clear(_registry)
	table.clear(_activeStack)
end

--

function OwlAction._GetRegistry(): {[string]: any}
	return _registry
end

return OwlAction