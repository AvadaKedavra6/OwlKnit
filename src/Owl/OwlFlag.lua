--!strict
--[[
				Owl - Flags
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

--

local Libs = script.Parent.Parent.Libs

local Promise = require(Libs.Promise)
local Signal = require(Libs.Signal)
local Trove = require(Libs.Trove)
local OwlReplica = require(Libs.OwlReplica)

local OwlShared = require(script.Parent.OwlShared)
local Log = OwlShared.Logger("Flags")

--

local IsServer = RunService:IsServer()
local DataStoreService = if IsServer then game:GetService("DataStoreService") else nil
local MessagingService = if IsServer then game:GetService("MessagingService") else nil

--

local Topic = "OwlFlags_Sync"
local StoreName = "OwlFlags_v2"
local LegacyStoreName = "OwlFlags_v1"
local RegistryKey = "Registry"

local PlayerToken = "OwlFlags"
local SharedToken = "OwlFlagsShared"

local FlushInterval = 1
local PublishCooldown = 3
local PollInterval = 30
local RefreshCooldown = 5
local MaxRetries = 3
local RetryDelay = 2
local TombstoneLifetime = 7 * 24 * 3600
local MaxMessageBytes = 900
local NameMaxLength = 50
local PersistWarnCooldown = 60

local ServerId = if game.JobId ~= "" then game.JobId else ("Studio-" .. HttpService:GenerateGUID(false))

--

local OwlFlag = {}
OwlFlag.Changed = Signal.new()

-- > // Types \\ < --

export type FlagScope = "Private" | "Public" | "Shared"

--

export type FlagState = {
	Name: string,
	Scope: FlagScope,
	Enabled: boolean,
	RolloutPercent: number,
	Whitelist: {[string]: boolean},
	Blacklist: {[string]: boolean},
	UpdatedAt: number,
	Version: number,
	Author: string,
	Deleted: boolean?,
}

--

export type FlagConfig = {
	Scope: FlagScope?,
	Enabled: boolean?,
	RolloutPercent: number?,
	Whitelist: {number | string}?,
	Blacklist: {number | string}?,
}

-- > // States \\ < --

local _flags: {[string]: FlagState} = {}
local _tombstones: {[string]: FlagState} = {}
local _persistDirty: {[string]: boolean} = {}
local _publishDirty: {[string]: boolean} = {}
local _lastPublish: {[string]: number} = {}
local _warnedUnknown: {[string]: boolean} = {}

local _store: DataStore? = nil
local _state: "Idle" | "Loading" | "Ready" = "Idle"
local _readySignal = Signal.new()
local _trove: any = nil

local _playerReplicas: {[Player]: any} = {}
local _sharedReplica: any = nil

local _refreshQueued = false
local _lastRefresh = -math.huge
local _lastPersistWarn = -math.huge

-- > // Client state \\ < --

local _ownReplica: any = nil
local _sharedClientReplica: any = nil
local _clientReady = Signal.new()

-- > // Funcs : Helpers \\ < --

local function nowMs(): number
	return DateTime.now().UnixTimestampMillis
end

--

local function toSet(list: any): {[string]: boolean}
	local set = {}

	if type(list) ~= "table" then
		return set
	end

	for key, value in pairs(list) do
		if value == true then
			set[tostring(key)] = true
		elseif type(value) == "number" or type(value) == "string" then
			set[tostring(value)] = true
		end
	end

	return set
end

--

local function sanitize(entry: any): FlagState?
	if type(entry) ~= "table" or type(entry.Name) ~= "string" or type(entry.Version) ~= "number" then
		return nil
	end

	return {
		Name = entry.Name,
		Scope = if entry.Scope == "Public" or entry.Scope == "Shared" then entry.Scope else "Private",
		Enabled = entry.Enabled == true,
		RolloutPercent = math.clamp(tonumber(entry.RolloutPercent) or 100, 0, 100),
		Whitelist = toSet(entry.Whitelist),
		Blacklist = toSet(entry.Blacklist),
		UpdatedAt = tonumber(entry.UpdatedAt) or 0,
		Version = entry.Version,
		Author = tostring(entry.Author or "?"),
		Deleted = if entry.Deleted == true then true else nil,
	}
end

--

local function isNewer(a: FlagState, b: FlagState?): boolean
	if b == nil then
		return true
	end

	if a.Version ~= b.Version then
		return a.Version > b.Version
	end

	if a.UpdatedAt ~= b.UpdatedAt then
		return a.UpdatedAt > b.UpdatedAt
	end

	return a.Author > b.Author
end

--

local function current(name: string): FlagState?
	return _flags[name] or _tombstones[name]
end

--

local function bucket(name: string, userKey: string): number
	local text = name .. ":" .. userKey
	local hash = 5381

	for i = 1, #text do
		hash = (hash * 33 + string.byte(text, i)) % 4294967296
	end

	return hash % 10000
end

--

local function evaluate(state: FlagState, userId: number | string): boolean
	local key = tostring(userId)

	if state.Blacklist[key] then
		return false
	end

	if state.Whitelist[key] then
		return true
	end

	if not state.Enabled then
		return false
	end

	if state.RolloutPercent >= 100 then
		return true
	elseif state.RolloutPercent <= 0 then
		return false
	end

	return bucket(state.Name, key) < state.RolloutPercent * 100
end

--

local function validateName(name: any)
	assert(type(name) == "string" and #name > 0 and #name <= NameMaxLength, ("[Owl - Flags] Flag names must be 1 to %d characters long."):format(NameMaxLength))
	assert(string.match(name, "^[%w_%-%.]+$"), ("[Owl - Flags] Invalid flag name %q: use letters, digits, _ - and ."):format(name))
end

--

local ConfigKeys = {Scope = true, Enabled = true, RolloutPercent = true, Whitelist = true, Blacklist = true}

local function validateConfig(config: any)
	if config == nil then
		return
	end

	assert(type(config) == "table", "[Owl - Flags] The flag config must be a table.")
	OwlShared.WarnUnknownKeys(config, ConfigKeys, "Flags config", Log)

	assert(config.Scope == nil or config.Scope == "Private" or config.Scope == "Public" or config.Scope == "Shared", "[Owl - Flags] Scope must be \"Private\", \"Public\" or \"Shared\".")
	assert(config.Enabled == nil or type(config.Enabled) == "boolean", "[Owl - Flags] Enabled must be a boolean.")
	assert(config.RolloutPercent == nil or (type(config.RolloutPercent) == "number" and config.RolloutPercent == config.RolloutPercent), "[Owl - Flags] RolloutPercent must be a number between 0 and 100.")
	assert(config.Whitelist == nil or type(config.Whitelist) == "table", "[Owl - Flags] Whitelist must be a list of UserIds.")
	assert(config.Blacklist == nil or type(config.Blacklist) == "table", "[Owl - Flags] Blacklist must be a list of UserIds.")
end

-- > // Funcs : Replication \\ < --

local function syncName(name: string)
	if not IsServer or _state == "Idle" then
		return
	end

	local state = _flags[name]

	-- > // Public
	for plr, replica in pairs(_playerReplicas) do
		local desired = if state and state.Scope == "Public" then evaluate(state, plr.UserId) else nil

		if replica.Data[name] ~= desired then
			replica:SetValue({name}, desired)
		end
	end

	-- > // Shared
	if _sharedReplica then
		local desired = if state and state.Scope == "Shared" then state.Enabled else nil

		if _sharedReplica.Data[name] ~= desired then
			_sharedReplica:SetValue({name}, desired)
		end
	end
end

--

local function createPlayerReplica(plr: Player)
	if _playerReplicas[plr] then
		return
	end

	local data = {}

	for name, state in pairs(_flags) do
		if state.Scope == "Public" then
			data[name] = evaluate(state, plr.UserId)
		end
	end

	local replica = OwlReplica.New({Token = PlayerToken, Data = data, Tags = {UserId = plr.UserId}})
	replica:ReplicateFor(plr)

	_playerReplicas[plr] = replica
end

--

local function destroyPlayerReplica(plr: Player)
	local replica = _playerReplicas[plr]

	if replica then
		_playerReplicas[plr] = nil
		replica:Destroy()
	end
end

-- > // Funcs : Local state \\ < --

local function store(state: FlagState)
	if state.Deleted then
		_flags[state.Name] = nil
		_tombstones[state.Name] = state
	else
		_flags[state.Name] = state
		_tombstones[state.Name] = nil
	end

	syncName(state.Name)
	OwlFlag.Changed:Fire(state.Name, if state.Deleted then nil else OwlShared.DeepClone(state))
end

--

local function adopt(entry: any): boolean
	local state = sanitize(entry)

	if not state or not isNewer(state, current(state.Name)) then
		return false
	end

	store(state)
	Log:Info("Flag %q synced (v%d%s).", state.Name, state.Version, if state.Deleted then ", deleted" else "")

	return true
end

--

local function commit(state: FlagState)
	store(state)

	_publishDirty[state.Name] = true

	if _store then
		_persistDirty[state.Name] = true
	end
end

-- > // Func : Persist \\ < --

local function persist()
	if not _store or next(_persistDirty) == nil then
		return
	end

	local written: {[string]: FlagState} = {}

	for name in pairs(_persistDirty) do
		written[name] = current(name) :: FlagState
	end

	local merged: {[string]: any}? = nil

	local ok, err = pcall(function()
		(_store :: DataStore):UpdateAsync(RegistryKey, function(existing)
			local registry = if type(existing) == "table" then existing else {}
			local cutoff = nowMs() - TombstoneLifetime * 1000

			for name, state in pairs(written) do
				if isNewer(state, sanitize(registry[name])) then
					registry[name] = state
				end
			end

			for name, entry in pairs(registry) do
				if type(entry) == "table" and entry.Deleted and (tonumber(entry.UpdatedAt) or 0) < cutoff then
					registry[name] = nil
				end
			end

			merged = registry
			return registry
		end)
	end)

	if not ok then
		if os.clock() - _lastPersistWarn > PersistWarnCooldown then
			_lastPersistWarn = os.clock()
			Log:Warn("Could not save the flag registry (it will retry): %s", tostring(err))
		end

		return
	end

	for name, state in pairs(written) do
		if current(name) == state then
			_persistDirty[name] = nil
		end
	end

	if merged then
		for _, entry in pairs(merged) do
			adopt(entry)
		end
	end
end

-- > // Func : Publish \\ < --

local function publish(name: string)
	local state = current(name)

	if not state then
		_publishDirty[name] = nil
		return
	end

	local now = os.clock()

	if now - (_lastPublish[name] or -math.huge) < PublishCooldown then
		return
	end

	local message: {[string]: any} = {Name = name, State = state, From = ServerId}
	local encodedOk, encoded = pcall(HttpService.JSONEncode, HttpService, message)

	if not encodedOk or #encoded > MaxMessageBytes then
		message = {Name = name, Invalidate = true, Version = state.Version, From = ServerId}
	end

	_lastPublish[name] = now

	local ok, err = pcall(function()
		(MessagingService :: MessagingService):PublishAsync(Topic, message)
	end)

	if ok then
		_publishDirty[name] = nil
	else
		Log:Info("PublishAsync failed for %q (retrying, polling covers it anyway): %s", name, tostring(err))
	end
end

-- > // Funcs : Refresh \\ < --

local function refresh()
	if not _store then
		return
	end

	_lastRefresh = os.clock()

	local ok, data = pcall(function()
		return (_store :: DataStore):GetAsync(RegistryKey)
	end)

	if ok and type(data) == "table" then
		for _, entry in pairs(data) do
			adopt(entry)
		end
	elseif not ok then
		Log:Info("Flag registry refresh failed: %s", tostring(data))
	end
end

--

local function requestRefresh()
	if _refreshQueued then
		return
	end

	_refreshQueued = true

	task.delay(math.max(0, RefreshCooldown - (os.clock() - _lastRefresh)), function()
		_refreshQueued = false
		refresh()
	end)
end

-- > // Func : On Message \\ < --

local function onMessage(payload: {Data: any})
	local message = payload.Data

	if type(message) ~= "table" or message.From == ServerId then
		return
	end

	if message.State ~= nil then
		adopt(message.State)
	elseif message.Invalidate then
		requestRefresh()
	end
end

-- > // Func : Import Legacy \\ < --

local function importLegacy()
	local ok, data = pcall(function()
		return (DataStoreService :: DataStoreService):GetDataStore(LegacyStoreName):GetAsync(RegistryKey)
	end)

	if not ok or type(data) ~= "table" then
		return
	end

	local count = 0

	for name, old in pairs(data) do
		if type(name) == "string" and type(old) == "table" and _flags[name] == nil then
			commit({
				Name = name,
				Scope = if old.Scope == "Public" or old.Scope == "Shared" then old.Scope else "Private",
				Enabled = old.Enabled == true,
				RolloutPercent = math.clamp(tonumber(old.RolloutPercent) or 0, 0, 100),
				Whitelist = toSet(old.Whitelist),
				Blacklist = toSet(old.Blacklist),
				UpdatedAt = (tonumber(old.UpdatedAt) or os.time()) * 1000,
				Version = tonumber(old.Version) or 1,
				Author = "legacy",
			})

			count += 1
		end
	end

	if count > 0 then
		Log:Info("Imported %d flag(s) from %s.", count, LegacyStoreName)
	end
end

-- > // Func : Bootstrap \\ < --

function OwlFlag.Bootstrap()
	assert(IsServer, "[Owl - Flags] Bootstrap can only be called on the server.")

	if _state == "Ready" then
		return
	elseif _state == "Loading" then
		_readySignal:Wait()
		return
	end

	_state = "Loading"
	_trove = Trove.new()

	local storeOk, dataStore = pcall(function()
		return (DataStoreService :: DataStoreService):GetDataStore(StoreName)
	end)

	_store = if storeOk then dataStore else nil
	local loaded = false

	if _store then
		for attempt = 1, MaxRetries do
			local ok, data = pcall(function()
				return (_store :: DataStore):GetAsync(RegistryKey)
			end)

			if ok then
				loaded = true

				if type(data) == "table" then
					for _, entry in pairs(data) do
						adopt(entry)
					end
				else
					importLegacy()
				end

				break
			end

			Log:Info("Flag registry load %d/%d failed: %s", attempt, MaxRetries, tostring(data))

			if attempt < MaxRetries then
				task.wait(RetryDelay)
			end
		end
	end

	if not loaded then
		_store = nil
		Log:Warn("DataStores unavailable: flags run in memory only on this server (no persistence, no sync).")
	end

	_lastRefresh = os.clock()

	if _store then
		local subscribed, connection = pcall(function()
			return (MessagingService :: MessagingService):SubscribeAsync(Topic, onMessage)
		end)

		if subscribed then
			_trove:Add(connection)
		else
			Log:Info("MessagingService unavailable, flags sync by polling only: %s", tostring(connection))
		end
	end

	_trove:Add(task.spawn(function()
		while true do
			task.wait(FlushInterval)
			persist()

			for name in pairs(table.clone(_publishDirty)) do
				if not _persistDirty[name] then
					publish(name)
				end
			end
		end
	end))

	if _store then
		_trove:Add(task.spawn(function()
			while true do
				task.wait(PollInterval)
				refresh()
			end
		end))
	end

	local sharedData = {}

	for name, state in pairs(_flags) do
		if state.Scope == "Shared" then
			sharedData[name] = state.Enabled
		end
	end

	_sharedReplica = OwlReplica.New({Token = SharedToken, Data = sharedData})
	_sharedReplica:Replicate()

	for _, plr in ipairs(Players:GetPlayers()) do
		createPlayerReplica(plr)
	end

	_trove:Connect(Players.PlayerAdded, createPlayerReplica)
	_trove:Connect(Players.PlayerRemoving, destroyPlayerReplica)

	_state = "Ready"
	_readySignal:Fire()

	local count = 0

	for _ in pairs(_flags) do
		count += 1
	end

	Log:Info("Flags ready: %d flag(s) (%s).", count, if _store then "persisted" else "memory only")
end

--

local function ensureReady()
	assert(IsServer, "[Owl - Flags] This function can only be called on the server.")

	if _state ~= "Ready" then
		OwlFlag.Bootstrap()
	end
end

-- > // Funcs : Edit \\ < --

function OwlFlag.CreateFlag(name: string, config: FlagConfig?): FlagState
	ensureReady()
	validateName(name)
	validateConfig(config)
	assert(_flags[name] == nil, ("[Owl - Flags] Flag %q already exists, use SetFlag() to edit it."):format(name))

	local c = config or {}
	local tombstone = _tombstones[name]

	local state: FlagState = {
		Name = name,
		Scope = c.Scope or "Private",
		Enabled = c.Enabled == true,
		RolloutPercent = math.clamp(c.RolloutPercent or 100, 0, 100),
		Whitelist = toSet(c.Whitelist),
		Blacklist = toSet(c.Blacklist),
		UpdatedAt = nowMs(),
		Version = (if tombstone then tombstone.Version else 0) + 1,
		Author = ServerId,
	}

	commit(state)
	Log:Info("Flag %q created (%s, %s%%).", name, state.Scope, tostring(state.RolloutPercent))

	return OwlShared.DeepClone(state)
end

--

function OwlFlag.SetFlag(name: string, config: FlagConfig): FlagState
	ensureReady()
	validateConfig(config)

	local existing = _flags[name]

	if not existing then
		return OwlFlag.CreateFlag(name, config)
	end

	local state: FlagState = {
		Name = name,
		Scope = config.Scope or existing.Scope,
		Enabled = if config.Enabled ~= nil then config.Enabled else existing.Enabled,
		RolloutPercent = math.clamp(config.RolloutPercent or existing.RolloutPercent, 0, 100),
		Whitelist = if config.Whitelist then toSet(config.Whitelist) else table.clone(existing.Whitelist),
		Blacklist = if config.Blacklist then toSet(config.Blacklist) else table.clone(existing.Blacklist),
		UpdatedAt = nowMs(),
		Version = existing.Version + 1,
		Author = ServerId,
	}

	commit(state)
	Log:Info("Flag %q updated (v%d).", name, state.Version)

	return OwlShared.DeepClone(state)
end

--

function OwlFlag.SetUser(name: string, userId: number | string, value: boolean?)
	ensureReady()

	local existing = _flags[name]
	assert(existing, ("[Owl - Flags] Flag %q does not exist."):format(tostring(name)))

	local key = tostring(userId)
	local whitelist = table.clone(existing.Whitelist)
	local blacklist = table.clone(existing.Blacklist)

	whitelist[key] = if value == true then true else nil
	blacklist[key] = if value == false then true else nil

	commit({
		Name = name,
		Scope = existing.Scope,
		Enabled = existing.Enabled,
		RolloutPercent = existing.RolloutPercent,
		Whitelist = whitelist,
		Blacklist = blacklist,
		UpdatedAt = nowMs(),
		Version = existing.Version + 1,
		Author = ServerId,
	})
end

--

function OwlFlag.DeleteFlag(name: string)
	ensureReady()

	local existing = _flags[name]

	if not existing then
		return
	end

	commit({
		Name = name,
		Scope = existing.Scope,
		Enabled = false,
		RolloutPercent = 0,
		Whitelist = {},
		Blacklist = {},
		UpdatedAt = nowMs(),
		Version = existing.Version + 1,
		Author = ServerId,
		Deleted = true,
	})

	Log:Info("Flag %q deleted.", name)
end

-- > // Funcs : Read \\ < --

function OwlFlag.GetFlag(name: string): FlagState?
	local state = _flags[name]
	return if state then OwlShared.DeepClone(state) else nil
end

--

function OwlFlag.GetAll(): {[string]: FlagState}
	local copy = {}

	for name, state in pairs(_flags) do
		copy[name] = OwlShared.DeepClone(state)
	end

	return copy
end

--

function OwlFlag.GetBucket(name: string, userId: number | string): number
	return bucket(name, tostring(userId))
end

--

function OwlFlag.IsEnabled(name: string, plrOrUserId: (Player | number)?, default: boolean?): boolean
	if not IsServer then
		local own = _ownReplica and _ownReplica.Data[name]

		if own ~= nil then
			return own == true
		end

		local shared = _sharedClientReplica and _sharedClientReplica.Data[name]

		if shared ~= nil then
			return shared == true
		end

		return default == true
	end

	if _state ~= "Ready" and not _warnedUnknown["__boot"] then
		_warnedUnknown["__boot"] = true
		Log:Warn("IsEnabled called before the flags were loaded: start Owl with Owl.Start({ Flags = true }).")
	end

	local state = _flags[name]

	if not state then
		if not _warnedUnknown[name] then
			_warnedUnknown[name] = true
			Log:Warn("IsEnabled: unknown flag %q, returning %s.", tostring(name), tostring(default == true))
		end

		return default == true
	end

	if plrOrUserId == nil then
		return state.Enabled and state.RolloutPercent >= 100
	end

	local userId = if typeof(plrOrUserId) == "Instance" then (plrOrUserId :: Player).UserId else plrOrUserId
	return evaluate(state, userId :: number)
end

-- > // Func : Wait For Ready \\ < --

function OwlFlag.WaitForReady()
	if IsServer then
		if _state == "Ready" then
			return Promise.resolve()
		end

		return Promise.fromEvent(_readySignal)
	end

	if _ownReplica then
		return Promise.resolve()
	end

	return Promise.fromEvent(_clientReady)
end

-- > // Client: listen to the flag replicas \\ < --

if not IsServer then
	local function watch(replica: any)
		replica:ListenToChange({}, function(_value: any, _old: any, changedPath: {any})
			local name = changedPath[1]

			if type(name) == "string" then
				OwlFlag.Changed:Fire(name, OwlFlag.IsEnabled(name))
			end
		end)
	end

	OwlReplica.ReplicaOfClassCreated(PlayerToken, function(replica: any)
		_ownReplica = replica
		watch(replica)
		_clientReady:Fire()
	end)

	OwlReplica.ReplicaOfClassCreated(SharedToken, function(replica: any)
		_sharedClientReplica = replica
		watch(replica)
	end)
end

-- > // Func : Destroy \\ < --

function OwlFlag._Destroy()
	if not IsServer then
		return
	end

	if _trove then
		_trove:Destroy()
		_trove = nil
	end

	for plr in pairs(table.clone(_playerReplicas)) do
		destroyPlayerReplica(plr)
	end

	if _sharedReplica then
		_sharedReplica:Destroy()
		_sharedReplica = nil
	end

	table.clear(_flags)
	table.clear(_tombstones)
	table.clear(_persistDirty)
	table.clear(_publishDirty)
	table.clear(_lastPublish)
	table.clear(_warnedUnknown)

	_store = nil
	_state = "Idle"
end

OwlFlag.Destroy = OwlFlag._Destroy
return OwlFlag