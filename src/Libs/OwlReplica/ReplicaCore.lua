--!strict
--[[
				OwlReplica - Core
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local RunService = game:GetService("RunService")

--

local PathUtils = require(script.Parent.PathUtils)
local Types = require(script.Parent.Types)

type PathArray = Types.PathArray
type MutationEntry = Types.MutationEntry

--

local ReplicaCore = {}

local Base = {}
Base.__index = Base
ReplicaCore.Base = Base

-- > // Func : New Internal \\ < --

function ReplicaCore.NewInternal(): {[string]: any}
	return {
		Change = {} :: {[string]: {(...any) -> ()}},
		KeyPaths = {} :: {[string]: PathArray},
		ArrayInsert = {} :: {[string]: {(...any) -> ()}},
		ArraySet = {} :: {[string]: {(...any) -> ()}},
		ArrayRemove = {} :: {[string]: {(...any) -> ()}},
		Write = {} :: {[string]: {(...any) -> ()}},
		DestroyListeners = {} :: {() -> ()},
		Cleanup = {} :: {any},
		FullChange = {} :: {{Listener: (any, any) -> (), Comparator: (any, any) -> boolean}},
		PendingChanges = {} :: {Types.ChangeRecord},
		Heartbeat = nil :: RBXScriptConnection?,
		Destroyed = false,
	}
end

-- > // Funcs : Listener lists \\ < --

local function addListener(map: {[string]: {any}}, key: string, fn: (...any) -> ()): () -> ()
	assert(type(fn) == "function", "[OwlReplica] Listener must be a function.")

	local list = map[key]

	if not list then
		list = {}
		map[key] = list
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

local function fire(list: {any}?, ...: any)
	if not list or #list == 0 then
		return
	end
    
	for _, fn in ipairs(table.clone(list)) do
		task.spawn(fn, ...)
	end
end

-- > // Func : Record \\ < --

local function record(internal: any, path: PathArray, old: any, new: any)
	if #internal.FullChange > 0 then
		table.insert(internal.PendingChanges, {Path = path, OldValue = old, NewValue = new})
	end
end

-- > // Func : Fire Change \\ < --

function ReplicaCore.FireChange(replica: any, path: PathArray, new: any, old: any)
	local internal = replica._internal
	local listeners = internal.Change
	local key = PathUtils.ToKey(path)

	record(internal, path, old, new)
	fire(listeners[key], new, old, path)

	for depth = #path - 1, 0, -1 do
		local list = listeners[PathUtils.ToKey(path, depth)]

		if list then
			local value = PathUtils.Get(replica.Data, path, depth)
			fire(list, value, value, path)
		end
	end

	if type(new) == "table" or type(old) == "table" then
		local prefix = key .. "\0"

		for listenerKey, list in pairs(listeners) do
			if #list > 0 and string.sub(listenerKey, 1, #prefix) == prefix then
				fire(list, PathUtils.Get(replica.Data, internal.KeyPaths[listenerKey]), nil, path)
			end
		end
	end
end

-- > // Func : Apply \\ < --

function ReplicaCore.Apply(replica: any, entry: MutationEntry): any
	local internal = replica._internal
	local data = replica.Data
	local kind = entry.Kind
	local path = entry.Path

	if kind == "Set" then
		local old = PathUtils.Set(data, path, entry.Value)
		ReplicaCore.FireChange(replica, path, entry.Value, old)

		return old

	elseif kind == "SetValues" then
		local target = PathUtils.GetTable(data, path, "SetValues")

		for key, value in pairs(entry.Value :: {[any]: any}) do
			local old = target[key]
			target[key] = value
			ReplicaCore.FireChange(replica, PathUtils.Append(path, key), value, old)
		end

		return nil

	elseif kind == "ArrayInsert" then
		local array = PathUtils.GetTable(data, path, "ArrayInsert")
		local index = math.clamp(entry.Index or (#array + 1), 1, #array + 1)

		table.insert(array, index, entry.Value)
		fire(internal.ArrayInsert[PathUtils.ToKey(path)], index, entry.Value)
		ReplicaCore.FireChange(replica, path, array, array)

		return index

	elseif kind == "ArraySet" then
		local array = PathUtils.GetTable(data, path, "ArraySet")
		local index = entry.Index :: number
		local old = array[index]

		array[index] = entry.Value
		fire(internal.ArraySet[PathUtils.ToKey(path)], index, entry.Value)
		ReplicaCore.FireChange(replica, path, array, array)

		return old

	elseif kind == "ArrayRemove" then
		local array = PathUtils.GetTable(data, path, "ArrayRemove")
		local index = entry.Index :: number
		local removed = table.remove(array, index)

		fire(internal.ArrayRemove[PathUtils.ToKey(path)], index, removed)
		ReplicaCore.FireChange(replica, path, array, array)

		return removed
	end

	error(("[OwlReplica] Unknown mutation kind %q."):format(tostring(kind)), 0)
end

-- > // Func : Fire Write \\ < --

function ReplicaCore.FireWrite(replica: any, action: string, args: {n: number, [number]: any})
	fire(replica._internal.Write[action], table.unpack(args, 1, args.n))
end

-- > // Func : Teardown \\ < --

function ReplicaCore.Teardown(replica: any)
	local internal = replica._internal

	if internal.Destroyed then
		return
	end

	internal.Destroyed = true

	if internal.Heartbeat then
		internal.Heartbeat:Disconnect()
		internal.Heartbeat = nil
	end

	for _, cleanup in ipairs(internal.Cleanup) do
		local ok, err = pcall(function()
			if type(cleanup) == "function" then
				cleanup()
			elseif type(cleanup) == "table" and type(cleanup.Destroy) == "function" then
				cleanup:Destroy()
			elseif typeof(cleanup) == "Instance" then
				cleanup:Destroy()
			elseif typeof(cleanup) == "RBXScriptConnection" then
				cleanup:Disconnect()
			end
		end)

		if not ok then
			warn(("[OwlReplica] Cleanup task failed (replica %d, %s): %s"):format(replica.Id, replica.Token, tostring(err)))
		end
	end

	fire(internal.DestroyListeners)

	table.clear(internal.Cleanup)
	table.clear(internal.Change)
	table.clear(internal.ArrayInsert)
	table.clear(internal.ArraySet)
	table.clear(internal.ArrayRemove)
	table.clear(internal.Write)
	table.clear(internal.FullChange)
	table.clear(internal.PendingChanges)
end

-- > // [Base] Listeners \\ < --

function Base:ListenToChange(path: Types.Path, listener: (...any) -> ()): () -> ()
	local parts = PathUtils.Normalize(path)
	local key = PathUtils.ToKey(parts)

	self._internal.KeyPaths[key] = parts
	return addListener(self._internal.Change, key, listener)
end

--

function Base:ListenToArrayInsert(path: Types.Path, listener: (...any) -> ()): () -> ()
	return addListener(self._internal.ArrayInsert, PathUtils.ToKey(PathUtils.Normalize(path)), listener)
end

--

function Base:ListenToArraySet(path: Types.Path, listener: (...any) -> ()): () -> ()
	return addListener(self._internal.ArraySet, PathUtils.ToKey(PathUtils.Normalize(path)), listener)
end

--

function Base:ListenToArrayRemove(path: Types.Path, listener: (...any) -> ()): () -> ()
	return addListener(self._internal.ArrayRemove, PathUtils.ToKey(PathUtils.Normalize(path)), listener)
end

--

function Base:ListenToWrite(action: string, listener: (...any) -> ()): () -> ()
	assert(type(action) == "string", "[OwlReplica] ListenToWrite expects an action name.")
	return addListener(self._internal.Write, action, listener)
end

--

function Base:ListenToFullChange(listener: (data: any, changes: {Types.ChangeRecord}) -> (), comparator: ((any, any) -> boolean)?): () -> ()
	assert(type(listener) == "function", "[OwlReplica] Listener must be a function.")

	local internal = self._internal
	local changeComparator: (any, any) -> boolean = comparator or function(old: any, new: any): boolean
		return old ~= new
	end
    
	local entry = {
		Listener = listener,
		Comparator = changeComparator,
	}

	table.insert(internal.FullChange, entry)

	if not internal.Heartbeat then
		internal.Heartbeat = RunService.Heartbeat:Connect(function()
			if #internal.PendingChanges == 0 then
				return
			end

			local changes = internal.PendingChanges
			internal.PendingChanges = {}

			for _, listenerEntry in ipairs(table.clone(internal.FullChange)) do
				local filtered = {}

				for _, change in ipairs(changes) do
					if listenerEntry.Comparator(change.OldValue, change.NewValue) then
						table.insert(filtered, change)
					end
				end

				if #filtered > 0 then
					task.spawn(listenerEntry.Listener, self.Data, filtered)
				end
			end
		end)
	end

	return function()
		local index = table.find(internal.FullChange, entry)

		if index then
			table.remove(internal.FullChange, index)
		end

		if #internal.FullChange == 0 and internal.Heartbeat then
			internal.Heartbeat:Disconnect()
			internal.Heartbeat = nil
		end
	end
end

--

function Base:OnDestroy(listener: () -> ()): () -> ()
	assert(type(listener) == "function", "[OwlReplica] Listener must be a function.")

	local internal = self._internal

	if internal.Destroyed then
		task.spawn(listener)

		return function() end
	end

	table.insert(internal.DestroyListeners, listener)

	return function()
		local index = table.find(internal.DestroyListeners, listener)

		if index then
			table.remove(internal.DestroyListeners, index)
		end
	end
end

--

function Base:AddCleanupTask(cleanup: any)
	if self._internal.Destroyed then
		if type(cleanup) == "function" then
			task.spawn(cleanup)
		elseif type(cleanup) == "table" and type(cleanup.Destroy) == "function" then
			task.spawn(cleanup.Destroy, cleanup)
		end

		return
	end

	table.insert(self._internal.Cleanup, cleanup)
end

-- > // [Base] Read \\ < --

function Base:GetData(path: Types.Path?): any
	if path == nil then
		return self.Data
	end

	return PathUtils.Get(self.Data, PathUtils.Normalize(path))
end

--

function Base:IsDestroyed(): boolean
	return self._internal.Destroyed
end

return ReplicaCore