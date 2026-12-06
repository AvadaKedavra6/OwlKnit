--!strict
--[[
				Owl - Data / DataStore2 adapter
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")

--

local Libs = script.Parent.Parent.Parent.Libs

local Promise = require(Libs.Promise)
local Signal = require(Libs.Signal)
local DataStore2 = require(Libs.DataStore2)

local OwlShared = require(script.Parent.Parent.OwlShared)
local DataUtil = require(script.Parent.DataUtil)
local Log = OwlShared.Logger("Data/DataStore2")

--

local LockExpiry = 90
local LockRefresh = 30
local LockRetries = 6
local LockRetryDelay = 5
local GetRetries = 5
local ServerId = if game.JobId ~= "" then game.JobId else ("Studio-" .. HttpService:GenerateGUID(false))

--

local Adapter = {}
Adapter.__index = Adapter
Adapter.Name = "DataStore2"

-- > // Func : New \\ < --

function Adapter.new(storeName: string, template: {[string]: any}, migrations: {[number]: any}?)
	local self = setmetatable({}, Adapter)

	self._storeName = storeName
	self._template = template
	self._migrations = migrations or {}

	local ok, lockStore = pcall(function()
		return DataStoreService:GetDataStore(storeName .. "_OwlLocks")
	end)

	self._lockStore = if ok then lockStore else nil

	if not ok then
		Log:Warn("Lock store unavailable for %q: profiles are loaded without a session lock.", storeName)
	end

	return self
end

-- > // Func : Update Lock \\ < --

function Adapter:_updateLock(key: string, mode: "Acquire" | "Refresh" | "Release"): boolean
	if not self._lockStore then
		return true
	end

	local result = false

	local ok, err = pcall(function()
		self._lockStore:UpdateAsync(key, function(existing)
			local now = os.time()
			local owned = type(existing) == "table" and existing.ServerId == ServerId
			local expired = type(existing) ~= "table" or (now - (existing.Time or 0)) > LockExpiry

			if mode == "Release" then
				if owned then
					result = true
					return {ServerId = "", Time = 0}
				end

				return nil
			end

			if owned or (mode == "Acquire" and expired) then
				result = true
				return {ServerId = ServerId, Time = now}
			end

			return nil
		end)
	end)

	if not ok then
		Log:Warn("Lock %s failed for %q: %s", string.lower(mode), key, tostring(err))
		return mode == "Refresh"
	end

	return result
end

-- > // Func : Load \\ < --

function Adapter:Load(plr: Player, key: string)
	return Promise.new(function(resolve, reject)
		local locked = false

		for _ = 1, LockRetries do
			if plr.Parent == nil then
				reject("[Owl - Data] Player left during load.")
				return
			end

			locked = self:_updateLock(key, "Acquire")

			if locked then
				break
			end

			task.wait(LockRetryDelay)
		end

		if not locked then
			reject(("[Owl - Data] The profile %q is still locked by another server."):format(key))
			return
		end

		if plr.Parent == nil then
			self:_updateLock(key, "Release")
			reject("[Owl - Data] Player left during load.")
			return
		end

		local store = DataStore2(self._storeName, plr)
		store:SetBackup(GetRetries)

		local raw = store:Get(nil)

		if store:IsBackup() then
			self:_updateLock(key, "Release")
			reject("[Owl - Data] DataStores are unavailable, the profile could not be loaded.")
			return
		end

		if raw ~= nil and type(raw) ~= "table" then
			self:_updateLock(key, "Release")
			reject(("[Owl - Data] Stored data for %q is not a table."):format(key))
			return
		end

		local isNew = raw == nil
		local data = if raw ~= nil then raw else DataUtil.DeepCopy(self._template)

		DataUtil.Reconcile(data, self._template)

		local ok, err = DataUtil.ApplyMigrations(data, self._migrations, isNew)

		if not ok then
			self:_updateLock(key, "Release")
			reject(("[Owl - Data] %s"):format(tostring(err)))
			return
		end

		store:Set(data)

		local lost = Signal.new()
		local active = true

		local refreshThread = task.spawn(function()
			while active do
				task.wait(LockRefresh)

				if not active then
					break
				end

				if not self:_updateLock(key, "Refresh") then
					active = false
					lost:Fire()
				end
			end
		end)

		local function save()
			return Promise.new(function(resolveSave, rejectSave)
				store:Set(data)

				local success, result = store:SaveAsync():await()

				if success then
					resolveSave()
				else
					rejectSave(result)
				end
			end)
		end

		resolve({
			Data = data,
			IsNew = isNew,
			Lost = lost,

			Save = function()
				if not active then
					return Promise.reject("[Owl - Data] The session is not active anymore.")
				end

				return save()
			end,

			Release = function()
				if not active then
					return Promise.resolve()
				end

				active = false
				pcall(task.cancel, refreshThread)

				return save():finally(function()
					self:_updateLock(key, "Release")
				end)
			end,
		})
	end)
end

return Adapter