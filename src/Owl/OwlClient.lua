--!strict
--[[
				Owl - Client
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

assert(not RunService:IsServer(), "[Owl] OwlClient can only be used on the client.")

--

local Libs = script.Parent.Parent.Libs

local Comm = require(Libs.Comm)
local Promise = require(Libs.Promise)
local Signal = require(Libs.Signal)
local Trove = require(Libs.Trove)

local OwlShared = require(script.Parent.OwlShared)
local OwlError = require(script.Parent.OwlError)
local OwlProfiler = require(script.Parent.OwlProfiler)

local Log = OwlShared.Logger("Client")
local ClientComm = Comm.ClientComm

--

local CommParent = script.Parent.Parent
local CommFolderName = "Comm"
local InternalNamespace = "__OwlInternal"
local ServerWaitWarn = 15
local CharacterPartTimeout = 30

local ControllerHooks = {
	"OwlOnCharacterAdded", "OwlOnCharacterRemoving", "OwlOnPlayerCharacterReady",
	"OwlOnLocalPlayerReady", "OwlOnPlayerLeft",
}

--

local OwlClient = {}

-- > // Types \\ < --

export type SessionInfo = {
	Token: string,
	JoinedAt: number,
	JobId: string,
}

-- > // States \\ < --

local _owl: any = nil
local _commFolder: Instance? = nil
local _internalComm: any = nil
local _lifecycleTrove: any = nil
local _ordered: {any} = {}
local _usedHooks: {[string]: boolean} = {}
local _remoteObjects: {any} = {}

-- > // Func : Dispatch Hook \\ < --

local function runHook(item: any, hookName: string, fn: (...any) -> (), ...: any)
	local ok, err = xpcall(fn, debug.traceback, item, ...)

	if not ok then
		Log:Error("Error in %s of %q:\n%s", hookName, tostring(item.Name), OwlShared.Hint(tostring(err), "Hook"))
	end
end

--

local function dispatch(hookName: string, ...: any)
	for _, item in ipairs(_ordered) do
		local fn = item[hookName]

		if type(fn) == "function" then
			task.spawn(runHook, item, hookName, fn, ...)
		end
	end
end

-- > // Func : Wait For Server \\ < --

local function waitForServer()
	return Promise.new(function(resolve)
		local done = false

		task.delay(ServerWaitWarn, function()
			if not done then
				Log:Warn("Still waiting for the server to start after %ds. Is Owl.Start() called on the server ? Is an OwlInit slow ?", ServerWaitWarn)
			end
		end)

		local folder = CommParent:FindFirstChild(CommFolderName) or CommParent:WaitForChild(CommFolderName, math.huge)

		while folder:GetAttribute("OwlStarted") ~= true do
			folder:GetAttributeChangedSignal("OwlStarted"):Wait()
		end

		done = true
		resolve(folder)
	end)
end

-- > // Func : Create Service Proxy \\ < --

local function createServiceProxy(serviceFolder: Instance)
	local serviceName = serviceFolder.Name
	local clientComm = ClientComm.new(_commFolder :: Instance, true, serviceName)

	local rfFolder = serviceFolder:FindFirstChild("Owl_RF")
	local reFolder = serviceFolder:FindFirstChild("Owl_RE")
	local rpFolder = serviceFolder:FindFirstChild("Owl_RP")

	local resolved: {[string]: any} = {}
	local missing: {[string]: boolean} = {}
	local proxy = {}

	local function findName(folder: Instance?, hashed: string, key: string): string?
		if not folder then
			return nil
		elseif folder:FindFirstChild(hashed) then
			return hashed
		elseif folder:FindFirstChild(key) then
			return key
		end

		return nil
	end

	local function resolveRemote(key: string): any
		local hashed = OwlShared.HashName(key)
		local functionName = findName(rfFolder, hashed, key)

		if functionName then
			local rawFn = OwlProfiler.WrapClientFunction(serviceName, key, clientComm:GetFunction(functionName))
			local remoteName = serviceName .. "." .. key

			local function unwrap(ok: any, ...: any)
				if ok == true then
					return ...
				end

				return Promise.reject(OwlError.FromPayload((...), remoteName))
			end

			return function(first: any, ...: any)
				local promise = if first == proxy then rawFn(...) else rawFn(first, ...)
				return promise:andThen(unwrap)
			end
		end

		local signalName = findName(reFolder, hashed, key)

		if signalName then
			local remoteSignal = OwlProfiler.WrapClientSignal(serviceName, key, clientComm:GetSignal(signalName))
			table.insert(_remoteObjects, remoteSignal)
			return remoteSignal
		end

		local propertyName = findName(rpFolder, hashed, key)

		if propertyName then
			local remoteProperty = clientComm:GetProperty(propertyName)
			table.insert(_remoteObjects, remoteProperty)
			return remoteProperty
		end

		return nil
	end

	setmetatable(proxy, {
		__index = function(_, key: any)
			if type(key) ~= "string" then
				return nil
			end

			local cached = resolved[key]

			if cached ~= nil then
				return cached
			end

			if missing[key] then
				return nil
			end

			local remote = resolveRemote(key)

			if remote == nil then
				missing[key] = true
				Log:Warn("Service %q has no client remote named %q.", serviceName, key)
				return nil
			end

			resolved[key] = remote
			return remote
		end,

		__newindex = function()
			error("[Owl] Service proxies are read-only.", 2)
		end,
	})

	return proxy
end

-- > // Func : Bootstrap Controller \\ < --

local function bootstrapController(controller: any)
	local controllerName = controller.Name :: string
	local trove = Trove.new()

	controller._trove = trove
	controller.Trove = trove

	local function installHelper(name: string, fn: (...any) -> ...any)
		if controller[name] ~= nil then
			Log:Warn("Controller %q defines its own %q: the framework helper with that name is not installed.", controllerName, name)
			return
		end

		controller[name] = fn
	end

	installHelper("GetController", function(_self: any, name: string)
		return _owl.GetController(name)
	end)

	installHelper("GetService", function(_self: any, name: string)
		return _owl.GetService(name)
	end)

	installHelper("CreateLocalSignal", function(_self: any)
		return trove:Add(Signal.new())
	end)

	controller._OwlCleanup = function(self: any)
		if type(self.OwlDestroy) == "function" then
			pcall(self.OwlDestroy, self)
		end

		self._trove:Destroy()
	end

	if controller.Destroy == nil then
		controller.Destroy = controller._OwlCleanup
	end
end

-- > // Func : Bootstrap \\ < --

function OwlClient.Bootstrap(owl: any)
	_owl = owl

	local registry = owl._GetControllerRegistry()

	for _, name in ipairs(owl._GetInitOrder()) do
		bootstrapController(registry[name])
	end

	return waitForServer():andThen(function(folder: Instance)
		_commFolder = folder
		local count = 0

		for _, child in ipairs(folder:GetChildren()) do
			if child:IsA("Folder") and string.sub(child.Name, 1, 2) ~= "__" then
				owl._InjectClientServiceProxy(child.Name, createServiceProxy(child))
				count += 1
			end
		end

		_internalComm = ClientComm.new(CommParent, false, InternalNamespace)

		OwlProfiler._SetReportSender(function(payload: any)
			_internalComm:GetSignal("ProfilerReport"):Fire(payload)
		end)

		Log:Info("%d service proxy(ies) ready.", count)
	end)
end

-- > // Func : Character Ready \\ < --

local function setupCharacterReady()
	local playerTroves: {[Player]: any} = {}

	local function trackPlayer(other: Player)
		if playerTroves[other] then
			return
		end

		local trove = Trove.new()
		local charTrove: any = nil
		playerTroves[other] = trove
		_lifecycleTrove:Add(trove)

		local function onCharacter(char: Model)
			if charTrove then
				trove:Remove(charTrove)
			end

			charTrove = trove:Extend()

			charTrove:Add(task.spawn(function()
				local humanoid = char:WaitForChild("Humanoid", CharacterPartTimeout)
				local root = humanoid and char:WaitForChild("HumanoidRootPart", CharacterPartTimeout)

				if root and char.Parent then
					dispatch("OwlOnPlayerCharacterReady", other, char)
				end
			end))
		end

		if other.Character then
			onCharacter(other.Character)
		end

		trove:Connect(other.CharacterAdded, onCharacter)
	end

	for _, other in ipairs(Players:GetPlayers()) do
		trackPlayer(other)
	end

	_lifecycleTrove:Connect(Players.PlayerAdded, trackPlayer)
	_lifecycleTrove:Connect(Players.PlayerRemoving, function(other: Player)
		local trove = playerTroves[other]

		if trove then
			playerTroves[other] = nil
			_lifecycleTrove:Remove(trove)
		end
	end)
end

-- > // Func : Start Lifecycle \\ < --

function OwlClient.StartLifecycle(owl: any)
	_lifecycleTrove = Trove.new()

	local registry = owl._GetControllerRegistry()
	local plr = Players.LocalPlayer

	_ordered = {}
	_usedHooks = {}

	for _, name in ipairs(owl._GetInitOrder()) do
		local controller = registry[name]
		table.insert(_ordered, controller)

		for _, hookName in ipairs(ControllerHooks) do
			if type(controller[hookName]) == "function" then
				_usedHooks[hookName] = true
			end
		end
	end

	if _usedHooks.OwlOnCharacterAdded then
		if plr.Character then
			dispatch("OwlOnCharacterAdded", plr.Character)
		end

		_lifecycleTrove:Connect(plr.CharacterAdded, function(char: Model)
			dispatch("OwlOnCharacterAdded", char)
		end)
	end

	if _usedHooks.OwlOnCharacterRemoving then
		_lifecycleTrove:Connect(plr.CharacterRemoving, function(char: Model)
			dispatch("OwlOnCharacterRemoving", char)
		end)
	end

	if _usedHooks.OwlOnPlayerCharacterReady then
		setupCharacterReady()
	end

	if _usedHooks.OwlOnLocalPlayerReady then
		task.spawn(function()
			plr:WaitForChild("PlayerGui", math.huge)
			dispatch("OwlOnLocalPlayerReady", plr)
		end)
	end

	if _usedHooks.OwlOnPlayerLeft then
		_lifecycleTrove:Connect(Players.PlayerRemoving, function(other: Player)
			dispatch("OwlOnPlayerLeft", other)
		end)
	end

	_internalComm:GetSignal("ClientReady"):Fire()
end

-- > // Funcs : Sessions API \\ < --

function OwlClient.GetSessionInfo(plr: Player): SessionInfo?
	local token = plr:GetAttribute("OwlSession")

	if type(token) ~= "string" then
		return nil
	end

	return table.freeze({
		Token = token,
		JoinedAt = plr:GetAttribute("OwlJoinedAt") or 0,
		JobId = if game.JobId ~= "" then game.JobId else "Studio",
	})
end

--

function OwlClient.GetPlrByToken(token: string): Player?
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr:GetAttribute("OwlSession") == token then
			return plr
		end
	end

	return nil
end

--

function OwlClient.WaitForPlayerReady(plr: Player)
	return Promise.new(function(resolve, _reject, onCancel)
		if plr:GetAttribute("OwlReady") == true then
			resolve()
			return
		end

		local connection: RBXScriptConnection
		connection = plr:GetAttributeChangedSignal("OwlReady"):Connect(function()
			if plr:GetAttribute("OwlReady") == true then
				connection:Disconnect()
				resolve()
			end
		end)

		onCancel(function()
			connection:Disconnect()
		end)
	end)
end

-- > // Func : Destroy \\ < --

function OwlClient.Destroy()
	if _lifecycleTrove then
		_lifecycleTrove:Destroy()
		_lifecycleTrove = nil
	end

	for _, object in ipairs(_remoteObjects) do
		pcall(object.Destroy, object)
	end

	table.clear(_remoteObjects)
	table.clear(_ordered)
	table.clear(_usedHooks)

	_internalComm = nil
	_commFolder = nil
	_owl = nil
end

return OwlClient