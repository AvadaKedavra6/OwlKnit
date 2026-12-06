--!strict
--[[
				OwlReplica - Client
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local Comm = require(script.Parent.Parent.Comm)
local ReplicaCore = require(script.Parent.ReplicaCore)
local Types = require(script.Parent.Types)
local OwlProfiler = require(script.Parent.Parent.Parent.Owl.OwlProfiler)

--

local Namespace = "OwlKnit_Replica"
local ClientComm = Comm.ClientComm.new(script.Parent, false, Namespace)
local PacketSignal = ClientComm:GetSignal("Packet")
local RequestSignal = ClientComm:GetSignal("RequestData")

--

local OwlReplicaClient = setmetatable({}, {__index = ReplicaCore.Base})
OwlReplicaClient.__index = OwlReplicaClient

-- > // States \\ < --

local _replicas: {[number]: any} = {}
local _tokenListeners: {[string]: {(replica: any) -> ()}} = {}
local _requested = false

-- > // Func : Create \\ < --

local function create(payload: Types.CreationPayload)
	if _replicas[payload.Id] then
		warn(("[OwlReplica] Replica %d (%s) received twice, the second copy is ignored."):format(payload.Id, tostring(payload.Token)))
		return
	end

	local parent = if payload.ParentId then _replicas[payload.ParentId] else nil

	if payload.ParentId and not parent then
		warn(("[OwlReplica] Replica %d (%s) arrived without its parent %d."):format(payload.Id, tostring(payload.Token), payload.ParentId))
	end

	local replica = setmetatable({
		Id = payload.Id,
		Token = payload.Token,
		Tags = payload.Tags or {},
		Data = payload.Data,
		Parent = parent,
		Children = {},
		_internal = ReplicaCore.NewInternal(),
	}, OwlReplicaClient)

	if parent then
		table.insert(parent.Children, replica)
	end

	_replicas[replica.Id] = replica

	local listeners = _tokenListeners[replica.Token]

	if listeners then
		for _, listener in ipairs(table.clone(listeners)) do
			task.spawn(listener, replica)
		end
	end
end

-- > // Func : Destroy \\ < --

local function destroyTree(replica: any)
	for _, child in ipairs(table.clone(replica.Children)) do
		destroyTree(child)
	end

	table.clear(replica.Children)
	_replicas[replica.Id] = nil

	ReplicaCore.Teardown(replica)
end

--

local function destroy(id: number)
	local replica = _replicas[id]

	if not replica then
		return
	end

	if replica.Parent then
		local siblings = replica.Parent.Children
		local index = table.find(siblings, replica)

		if index then
			table.remove(siblings, index)
		end
	end

	destroyTree(replica)
end

-- > // Packets \\ < --

PacketSignal:Connect(function(messages: {Types.Message})
	if OwlProfiler.IsRecording() then
		OwlProfiler.Record("OwlReplica.Packet", "Replica", "In", OwlProfiler.EstimateSize(messages))
	end
	
	for _, message in ipairs(messages) do
		local kind = message.T

		if kind == "C" then
			create(message.R)

		elseif kind == "M" then
			local replica = _replicas[message.Id]

			if replica then
				local ok, err = pcall(ReplicaCore.Apply, replica, {
					Kind = message.K,
					Path = message.P,
					Value = message.V,
					Index = message.I,
				})

				if not ok then
					warn(("[OwlReplica] Failed to apply a %s on replica %d (%s): %s"):format(tostring(message.K), replica.Id, replica.Token, tostring(err)))
				end
			end

		elseif kind == "W" then
			local replica = _replicas[message.Id]

			if replica then
				ReplicaCore.FireWrite(replica, message.A, message.Args)
			end

		elseif kind == "D" then
			destroy(message.Id)
		end
	end
end)

-- > // Public \\ < --

local OwlPublic = {}

--

function OwlPublic.ReplicaOfClassCreated(token: string, listener: (replica: any) -> ()): () -> ()
	assert(type(token) == "string", "[OwlReplica] ReplicaOfClassCreated expects a token.")
	assert(type(listener) == "function", "[OwlReplica] ReplicaOfClassCreated expects a function.")

	local list = _tokenListeners[token]

	if not list then
		list = {}
		_tokenListeners[token] = list
	end

	table.insert(list, listener)

	for _, replica in pairs(_replicas) do
		if replica.Token == token then
			task.spawn(listener, replica)
		end
	end

	return function()
		local index = table.find(list, listener)

		if index then
			table.remove(list, index)
		end
	end
end

--

function OwlPublic.RequestData()
	if _requested then
		return
	end

	_requested = true
	RequestSignal:Fire()
end

--

function OwlPublic.GetReplicaById(id: number): any?
	return _replicas[id]
end

--

function OwlPublic.GetReplicas(token: string?): {any}
	local result = {}

	for _, replica in pairs(_replicas) do
		if token == nil or replica.Token == token then
			table.insert(result, replica)
		end
	end

	return result
end

task.defer(OwlPublic.RequestData)
return OwlPublic