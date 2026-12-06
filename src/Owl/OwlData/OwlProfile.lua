--!strict
--[[
				Owl - Profile
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local Libs = script.Parent.Parent.Parent.Libs

local Promise = require(Libs.Promise)
local Signal = require(Libs.Signal)
local Trove = require(Libs.Trove)

local OwlShared = require(script.Parent.Parent.OwlShared)
local DataUtil = require(script.Parent.DataUtil)
local Log = OwlShared.Logger("Data/Profile")

--

local PathCacheLimit = 1000

--

local OwlProfile = {}
OwlProfile.__index = OwlProfile

-- > // Types \\ < --

export type Path = string | {string | number}
export type Observer = (new: any, old: any, changedPath: string) -> ()

--

export type Profile = {
	Player: Player,
	Data: {[string]: any},
	StoreName: string,
	Key: string,
	IsNew: boolean,
	LoadedAt: number,
	Changed: any,
	Saved: any,
	SaveFailed: any,
	Released: any,

	Get: (self: Profile, path: Path) -> any,
	GetAll: (self: Profile) -> {[string]: any},
	Set: (self: Profile, path: Path, value: any) -> (),
	Update: (self: Profile, path: Path, fn: (old: any) -> any) -> (),
	Increment: (self: Profile, path: Path, amount: number?) -> number,
	Decrement: (self: Profile, path: Path, amount: number?) -> number,
	Append: (self: Profile, path: Path, value: any) -> number,
	RemoveValue: (self: Profile, path: Path, value: any) -> boolean,
	RemoveAt: (self: Profile, path: Path, index: number) -> any,
	Reset: (self: Profile, path: Path?) -> (),
	Observe: (self: Profile, path: Path, fn: Observer) -> () -> (),
	Save: (self: Profile) -> any,
	Release: (self: Profile) -> any,
	GetReplica: (self: Profile) -> any?,
	IsLoaded: (self: Profile) -> boolean,
	IsReleased: (self: Profile) -> boolean,
}

-- > // Funcs : Paths \\ < --

local _pathCache: {[string]: {string | number}} = {}
local _pathCacheSize = 0

--

local function toPath(path: Path): {string | number}
	if type(path) == "table" then
		assert(#path > 0, "[Owl - Data] A path cannot be empty.")
		return path
	end

	assert(type(path) == "string" and #path > 0, "[Owl - Data] A path must be like \"Stats.Coins\" or {\"Stats\", \"Coins\"}.")

	local cached = _pathCache[path]

	if cached then
		return cached
	end

	local parts = {}

	for segment in string.gmatch(path, "[^%.]+") do
		table.insert(parts, if string.match(segment, "^%d+$") then tonumber(segment) :: any else segment)
	end

	if _pathCacheSize >= PathCacheLimit then
		table.clear(_pathCache)
		_pathCacheSize = 0
	end

	_pathCache[path] = table.freeze(parts)
	_pathCacheSize += 1

	return parts
end

--

local function pathKey(parts: {string | number}, depth: number?): string
	local count = depth or #parts
	local names = table.create(count)

	for i = 1, count do
		names[i] = tostring(parts[i])
	end

	return table.concat(names, ".")
end

--

local function getAt(root: any, parts: {string | number}, depth: number?): any
	local cursor = root

	for i = 1, depth or #parts do
		if type(cursor) ~= "table" then
			return nil
		end

		cursor = cursor[parts[i]]
	end

	return cursor
end

-- > // Func : New \\ < --

function OwlProfile.new(plr: Player, session: any, info: {[string]: any}): Profile
	local self = setmetatable({}, OwlProfile) :: any

	self.Player = plr
	self.Data = session.Data
	self.StoreName = info.StoreName
	self.Key = info.Key
	self.IsNew = session.IsNew == true
	self.LoadedAt = os.clock()
	self._plr = plr

	self._session = session
	self._template = info.Template
	self._replica = info.Replica
	self._replicatedKeys = info.ReplicatedKeys
	self._releaseFn = info.Release
	self._released = false
	self._dirty = false
	self._lastSave = self.LoadedAt
	self._observers = {}
	self._trove = Trove.new()

	self.Changed = self._trove:Add(Signal.new())
	self.Saved = self._trove:Add(Signal.new())
	self.SaveFailed = self._trove:Add(Signal.new())
	self.Released = self._trove:Add(Signal.new())

	return self
end

-- > // Funcs : Internal \\ < --

function OwlProfile:_writable(method: string, path: any): boolean
	if self._released then
		Log:Warn("%s(%s) ignored: the profile of %s is released.", method, tostring(path), self.Player.Name)
		return false
	end

	return true
end

--

function OwlProfile:_isReplicated(parts: {string | number}): boolean
	return self._replica ~= nil and (self._replicatedKeys == nil or self._replicatedKeys[parts[1]] == true)
end

--

function OwlProfile:_changed(parts: {string | number}, new: any, old: any)
	self._dirty = true

	local key = pathKey(parts)
	self.Changed:Fire(key, new, old)

	local exact = self._observers[key]

	if exact then
		exact:Fire(new, old, key)
	end

	for depth = #parts - 1, 1, -1 do
		local parent = self._observers[pathKey(parts, depth)]

		if parent then
			local value = getAt(self.Data, parts, depth)
			parent:Fire(value, value, key)
		end
	end

	local wildcard = self._observers["*"]

	if wildcard then
		wildcard:Fire(key, new, old)
	end
end

--

function OwlProfile:_shouldAutoSave(now: number, interval: number): boolean
	if self._released or not self._dirty or now - self._lastSave < interval then
		return false
	end

	self._lastSave = now
	return true
end

--

function OwlProfile:_release()
	if self._released then
		return Promise.resolve()
	end

	self._released = true

	if self._replica then
		self._replica:Destroy()
		self._replica = nil
	end

	return self._session.Release():catch(function(err)
		Log:Warn("Release failed for %s: %s", self.Player.Name, tostring(err))
	end):finally(function()
		self.Released:Fire()
		self._trove:Destroy()
		table.clear(self._observers)
	end)
end

--

function OwlProfile:_markLost()
	if self._released then
		return
	end

	self._released = true

	if self._replica then
		self._replica:Destroy()
		self._replica = nil
	end

	self.Released:Fire()
	self._trove:Destroy()
	table.clear(self._observers)
end

-- > // Funcs : State \\ < --

function OwlProfile:IsLoaded(): boolean
	return not self._released
end

--

function OwlProfile:IsReleased(): boolean
	return self._released
end

--

function OwlProfile:GetReplica(): any?
	return self._replica
end

-- > // Funcs : Read \\ < --

function OwlProfile:Get(path: Path): any
	if self._released then
		Log:Warn("Get(%s) on the released profile of %s.", tostring(path), self.Player.Name)
		return nil
	end

	return getAt(self.Data, toPath(path))
end

--

function OwlProfile:GetAll(): {[string]: any}
	if self._released then
		return {}
	end

	return DataUtil.DeepCopy(self.Data)
end

-- > // Funcs : Write \\ < --

function OwlProfile:Set(path: Path, value: any)
	if not self:_writable("Set", path) then
		return
	end

	local parts = toPath(path)
	local parent = self.Data
	local createdAt: number? = nil

	for i = 1, #parts - 1 do
		local part = parts[i]

		if type(parent[part]) ~= "table" then
			parent[part] = {}
			createdAt = createdAt or i
		end

		parent = parent[part]
	end

	local last = parts[#parts]
	local old = parent[last]

	if old == value and type(value) ~= "table" then
		return
	end

	parent[last] = value

	if self:_isReplicated(parts) then
		local depth = createdAt or #parts
		local replicaPath = table.move(parts, 1, depth, 1, {})

		self._replica:SetValue(replicaPath, getAt(self.Data, replicaPath))
	end

	self:_changed(parts, value, old)
end

--

function OwlProfile:Update(path: Path, fn: (old: any) -> any)
	if not self:_writable("Update", path) then
		return
	end

	self:Set(path, fn(self:Get(path)))
end

--

function OwlProfile:Increment(path: Path, amount: number?): number
	local current = self:Get(path)

	if type(current) ~= "number" then
		error(("[Owl - Data] Increment: %s is not a number (got %s). Add it to your Template: Reconcile fills it in for every player."):format(tostring(path), typeof(current)), 2)
	end

	local new = current + (amount or 1)
	self:Set(path, new)

	return new
end

--

function OwlProfile:Decrement(path: Path, amount: number?): number
	return self:Increment(path, -(amount or 1))
end

--

local function getArray(self: any, method: string, path: Path): ({string | number}, {any})
	local parts = toPath(path)
	local array = getAt(self.Data, parts)

	if type(array) ~= "table" then
		error(("[Owl - Data] %s: %s is not a table (got %s). Add it to your Template as {}."):format(method, tostring(path), typeof(array)), 3)
	end

	return parts, array
end

--

function OwlProfile:Append(path: Path, value: any): number
	if not self:_writable("Append", path) then
		return 0
	end

	local parts, array = getArray(self, "Append", path)

	if self:_isReplicated(parts) then
		self._replica:ArrayInsert(parts, value)
	else
		table.insert(array, value)
	end

	self:_changed(parts, array, array)
	return #array
end

--

function OwlProfile:RemoveAt(path: Path, index: number): any
	if not self:_writable("RemoveAt", path) then
		return nil
	end

	local parts, array = getArray(self, "RemoveAt", path)

	if array[index] == nil then
		return nil
	end

	local removed

	if self:_isReplicated(parts) then
		removed = self._replica:ArrayRemove(parts, index)
	else
		removed = table.remove(array, index)
	end

	self:_changed(parts, array, array)
	return removed
end

--

function OwlProfile:RemoveValue(path: Path, value: any): boolean
	if not self:_writable("RemoveValue", path) then
		return false
	end

	local _, array = getArray(self, "RemoveValue", path)
	local index = table.find(array, value)

	if not index then
		return false
	end

	self:RemoveAt(path, index)
	return true
end

OwlProfile.Remove = OwlProfile.RemoveValue

--

function OwlProfile:Reset(path: Path?)
	if not self:_writable("Reset", path) then
		return
	end

	assert(type(self._template) == "table", "[Owl - Data] Reset: this profile has no Template.")

	if path == nil then
		for key, value in pairs(self._template) do
			self:Set(key, DataUtil.DeepCopy(value))
		end

		return
	end

	self:Set(path, DataUtil.DeepCopy(getAt(self._template, toPath(path))))
end

-- > // Func : Observe \\ < --

function OwlProfile:Observe(path: Path, fn: Observer): () -> ()
	local key = if path == "*" then "*" else pathKey(toPath(path))
	local signal = self._observers[key]

	if not signal then
		signal = self._trove:Add(Signal.new())
		self._observers[key] = signal
	end

	local connection = signal:Connect(fn)
	local alive = true

	if key ~= "*" then
		task.defer(function()
			if alive and not self._released then
				fn(self:Get(path), nil, key)
			end
		end)
	end

	return function()
		alive = false
		connection:Disconnect()
	end
end

-- > // Func : Save \\ < --

function OwlProfile:Save()
	if self._released then
		return Promise.reject("[Owl - Data] Profile already released.")
	end

	self._dirty = false
	self._lastSave = os.clock()

	return self._session.Save():andThen(function()
		self.Saved:Fire()
	end):catch(function(err)
		self._dirty = true
		self.SaveFailed:Fire(err)

		return Promise.reject(err)
	end)
end

-- > // Func : Release \\ < --

function OwlProfile:Release()
	return self._releaseFn(self.Player)
end

return OwlProfile