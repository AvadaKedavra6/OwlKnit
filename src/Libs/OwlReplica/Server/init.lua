--!strict
--[[
				OwlReplica - Server
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

--

local Comm = require(script.Parent.Parent.Comm)
local PathUtils = require(script.Parent.PathUtils)
local ReplicaCore = require(script.Parent.ReplicaCore)
local Types = require(script.Parent.Types)
local OwlProfiler = require(script.Parent.Parent.Parent.Owl.OwlProfiler)

type Path = Types.Path
type MutationEntry = Types.MutationEntry

--

local Namespace = "OwlKnit_Replica"
local ServerComm = Comm.ServerComm.new(script.Parent, Namespace)
local PacketSignal = ServerComm:CreateSignal("Packet")
local RequestSignal = ServerComm:CreateSignal("RequestData")

--

local OwlReplicaServer = setmetatable({}, {__index = ReplicaCore.Base})
OwlReplicaServer.__index = OwlReplicaServer

-- > // States \\ < --

local _nextId = 0
local _replicas: {[number]: any} = {}
local _roots: {[number]: any} = {}
local _ready: {[Player]: boolean} = {}
local _outbox: {[Player]: {Types.Message}} = {}
local _flushConnection: RBXScriptConnection? = nil

-- > // Func : Deep Copy \\ < --

local function deepCopy(value: any): any
	if type(value) ~= "table" then
		return value
	end

	local copy = {}

	for key, item in pairs(value) do
		copy[deepCopy(key)] = deepCopy(item)
	end

	return copy
end

-- > // Funcs : Outbox \\ < --

local function flush()
	for plr, messages in pairs(_outbox) do
		if plr.Parent then
			if OwlProfiler.IsRecording() then
				OwlProfiler.Record("OwlReplica.Packet", "Replica", "Out", OwlProfiler.EstimateSize(messages))
			end

			PacketSignal:Fire(plr, messages)
		end
	end

	table.clear(_outbox)

	if _flushConnection then
		_flushConnection:Disconnect()
		_flushConnection = nil
	end
end

--

local function send(plr: Player, message: Types.Message)
	local box = _outbox[plr]

	if not box then
		box = {}
		_outbox[plr] = box
	end

	table.insert(box, message)

	if not _flushConnection then
		_flushConnection = RunService.Heartbeat:Connect(flush)
	end
end

-- > // Funcs : Creation \\ < --

local function snapshot(replica: any): any
	local internal = replica._internal

	if internal.SnapshotVersion ~= internal.Version then
		internal.Snapshot = deepCopy(replica.Data)
		internal.SnapshotVersion = internal.Version
	end

	return internal.Snapshot
end

--

local function sendCreation(plr: Player, replica: any)
	send(plr, {
		T = "C",
		R = {
			Id = replica.Id,
			Token = replica.Token,
			Tags = deepCopy(replica.Tags),
			Data = snapshot(replica),
			ParentId = if replica.Parent then replica.Parent.Id else nil,
		},
	})

	for _, child in ipairs(replica.Children) do
		sendCreation(plr, child)
	end
end

-- > // Funcs : Audience \\ < --

local function inAudience(root: any, plr: Player): boolean
	local internal = root._internal

	if not _ready[plr] or internal.Excluded[plr] then
		return false
	end

	if internal.Scope == "Everyone" then
		return true
	end

	return internal.Scope == "Selective" and internal.Selected[plr] == true
end

--

local function sync(root: any, plr: Player)
	local internal = root._internal
	local wanted = inAudience(root, plr)
	local known = internal.Known[plr] == true

	if wanted and not known then
		internal.Known[plr] = true
		sendCreation(plr, root)
	elseif known and not wanted then
		internal.Known[plr] = nil
		send(plr, {T = "D", Id = root.Id})
	end
end

--

local function broadcast(replica: any, message: Types.Message)
	for plr in pairs(replica._internal.Root._internal.Known) do
		send(plr, message)
	end
end

--

local function sortedRoots(): {any}
	local roots = {}

	for _, root in pairs(_roots) do
		table.insert(roots, root)
	end

	table.sort(roots, function(a, b)
		return a.Id < b.Id
	end)

	return roots
end

-- > // Players \\ < --

RequestSignal:Connect(function(plr: Player)
	if _ready[plr] then
		return
	end

	_ready[plr] = true

	for _, root in ipairs(sortedRoots()) do
		sync(root, plr)
	end
end)

Players.PlayerRemoving:Connect(function(plr: Player)
	_ready[plr] = nil
	_outbox[plr] = nil

	for _, root in pairs(_roots) do
		local internal = root._internal
		internal.Known[plr] = nil
		internal.Selected[plr] = nil
		internal.Excluded[plr] = nil
	end
end)

-- > // Func : New \\ < --

function OwlReplicaServer.New<T>(params: Types.OwlReplicaParams<T>): any
	assert(type(params) == "table", "[OwlReplica] New expects a params table.")
	assert(type(params.Token) == "string" and #params.Token > 0, "[OwlReplica] Token must be a non empty string.")
	assert(type(params.Data) == "table", "[OwlReplica] Data must be a table.")
	assert(params.Tags == nil or type(params.Tags) == "table", "[OwlReplica] Tags must be a table.")
	assert(params.Actions == nil or type(params.Actions) == "table", "[OwlReplica] Actions must be a table of functions.")

	local parent = params.Parent

	if parent ~= nil then
		assert(getmetatable(parent :: any) == OwlReplicaServer, "[OwlReplica] Parent must be a server replica.")
		assert(not (parent :: any)._internal.Destroyed, "[OwlReplica] Parent is destroyed.")
	end

	_nextId += 1

	local internal = ReplicaCore.NewInternal()
	internal.Scope = "None" :: Types.ReplicationScope
	internal.Selected = {} :: {[Player]: boolean}
	internal.Excluded = {} :: {[Player]: boolean}
	internal.Known = {} :: {[Player]: boolean}
	internal.Version = 0
	internal.SnapshotVersion = -1
	internal.Snapshot = nil
	internal.ActionImpls = params.Actions or {}

	local self = setmetatable({
		Id = _nextId,
		Token = params.Token,
		Tags = params.Tags or {},
		Data = params.Data,
		Parent = parent,
		Children = {},
		Actions = {},
		_internal = internal,
	}, OwlReplicaServer)

	internal.Root = if parent then (parent :: any)._internal.Root else self

	for actionName in pairs(internal.ActionImpls) do
		self.Actions[actionName] = function(...: any)
			self:Write(actionName, ...)
		end
	end

	_replicas[self.Id] = self

	if parent then
		table.insert(parent.Children, self)

		for plr in pairs(internal.Root._internal.Known) do
			sendCreation(plr, self)
		end
	else
		_roots[self.Id] = self
	end

	return self
end

-- > // Funcs : Replication \\ < --

local function assertRoot(self: any, method: string)
	assert(not self._internal.Destroyed, ("[OwlReplica] %s: the replica is destroyed."):format(method))

	if self.Parent ~= nil then
		error(("[OwlReplica] %s: a child replica follows its parent's replication."):format(method), 3)
	end
end

--

function OwlReplicaServer:Replicate()
	assertRoot(self, "Replicate")

	local internal = self._internal
	internal.Scope = "Everyone"
	table.clear(internal.Excluded)

	for plr in pairs(_ready) do
		sync(self, plr)
	end
end

--

function OwlReplicaServer:ReplicateFor(plr: Player)
	assertRoot(self, "ReplicateFor")

	local internal = self._internal

	if internal.Scope == "Everyone" then
		internal.Excluded[plr] = nil
	else
		internal.Scope = "Selective"
		internal.Selected[plr] = true
	end

	sync(self, plr)
end

--

function OwlReplicaServer:ReplicateForList(players: {Player})
	for _, plr in ipairs(players) do
		self:ReplicateFor(plr)
	end
end

--

function OwlReplicaServer:DestroyFor(plr: Player)
	assertRoot(self, "DestroyFor")

	local internal = self._internal

	if internal.Scope == "Everyone" then
		internal.Excluded[plr] = true
	else
		internal.Selected[plr] = nil
	end

	sync(self, plr)
end

--

function OwlReplicaServer:IsReplicatedFor(plr: Player): boolean
	return self._internal.Root._internal.Known[plr] == true
end

-- > // Funcs : Mutations \\ < --

local function mutate(self: any, entry: MutationEntry): any
	local internal = self._internal
	assert(not internal.Destroyed, "[OwlReplica] This replica is destroyed.")

	local result = ReplicaCore.Apply(self, entry)
	internal.Version += 1

	if next(internal.Root._internal.Known) then
		broadcast(self, {
			T = "M",
			Id = self.Id,
			K = entry.Kind,
			P = entry.Path,
			V = deepCopy(entry.Value),
			I = entry.Index,
		})
	end

	return result
end

--

function OwlReplicaServer:SetValue(path: Path, value: any)
	mutate(self, {Kind = "Set", Path = PathUtils.Normalize(path), Value = value})
end

--

function OwlReplicaServer:SetValues(path: Path, values: {[string]: any})
	assert(type(values) == "table", "[OwlReplica] SetValues expects a table of values.")
	mutate(self, {Kind = "SetValues", Path = PathUtils.Normalize(path), Value = values})
end

--

function OwlReplicaServer:ArrayInsert(path: Path, value: any, index: number?): number
	local parts = PathUtils.Normalize(path)
	local array = PathUtils.GetTable(self.Data, parts, "ArrayInsert")
	local finalIndex = math.clamp(index or (#array + 1), 1, #array + 1)

	return mutate(self, {Kind = "ArrayInsert", Path = parts, Value = value, Index = finalIndex})
end

--

function OwlReplicaServer:ArraySet(path: Path, index: number, value: any)
	mutate(self, {Kind = "ArraySet", Path = PathUtils.Normalize(path), Value = value, Index = index})
end

--

function OwlReplicaServer:ArrayRemove(path: Path, index: number): any
	return mutate(self, {Kind = "ArrayRemove", Path = PathUtils.Normalize(path), Index = index})
end

-- > // Func : Write \\ < --

function OwlReplicaServer:Write(action: string, ...: any)
	local impl = self._internal.ActionImpls[action]
	assert(type(impl) == "function", ("[OwlReplica] Unknown action %q on replica %q."):format(tostring(action), self.Token))

	local args = table.pack(...)

	impl(self, ...)
	ReplicaCore.FireWrite(self, action, args)

	if next(self._internal.Root._internal.Known) then
		broadcast(self, {T = "W", Id = self.Id, A = action, Args = deepCopy(args)})
	end
end

-- > // Func : Destroy \\ < --

local function destroyTree(replica: any)
	for _, child in ipairs(table.clone(replica.Children)) do
		destroyTree(child)
	end

	table.clear(replica.Children)
	_replicas[replica.Id] = nil
	_roots[replica.Id] = nil

	ReplicaCore.Teardown(replica)
end

--

function OwlReplicaServer:Destroy()
	local internal = self._internal

	if internal.Destroyed then
		return
	end

	local root = internal.Root
	broadcast(self, {T = "D", Id = self.Id})

	if self == root then
		table.clear(internal.Known)
	end

	if self.Parent then
		local siblings = self.Parent.Children
		local index = table.find(siblings, self)

		if index then
			table.remove(siblings, index)
		end
	end

	destroyTree(self)
end

-- > // Funcs : Queries \\ < --

local function getReplicaById(id: number): any?
	return _replicas[id]
end

--

local function getReplicas(token: string?): {any}
	local result = {}

	for _, replica in pairs(_replicas) do
		if token == nil or replica.Token == token then
			table.insert(result, replica)
		end
	end

	return result
end

return {
	New = OwlReplicaServer.New,
	GetReplicaById = getReplicaById,
	GetReplicas = getReplicas,
}