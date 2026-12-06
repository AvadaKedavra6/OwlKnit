--!strict
--[[
				Owl - Data / ProfileStore adapter
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local Libs = script.Parent.Parent.Parent.Libs

local Promise = require(Libs.Promise)
local Signal = require(Libs.Signal)
local ProfileStore = require(Libs.ProfileStore)

local DataUtil = require(script.Parent.DataUtil)

--

local SaveTimeout = 30

--

local Adapter = {}
Adapter.__index = Adapter
Adapter.Name = "ProfileStore"

-- > // Func : New \\ < --

function Adapter.new(storeName: string, template: {[string]: any}, migrations: {[number]: any}?)
	local self = setmetatable({}, Adapter)

	self._store = ProfileStore.New(storeName, template)
	self._migrations = migrations or {}

	return self
end

-- > // Func : Load \\ < --

function Adapter:Load(plr: Player, key: string)
	return Promise.new(function(resolve, reject)
		local profile = self._store:StartSessionAsync(key, {
			Cancel = function()
				return plr.Parent == nil
			end,
		})

		if profile == nil then
			reject("[Owl - Data] ProfileStore could not start the session (player left or DataStores unavailable).")
			return
		end

		if plr.Parent == nil then
			profile:EndSession()
			reject("[Owl - Data] Player left during load.")
			return
		end

		local isNew = (profile.SessionLoadCount or 0) <= 1

		profile:AddUserId(plr.UserId)
		profile:Reconcile()

		local ok, err = DataUtil.ApplyMigrations(profile.Data, self._migrations, isNew)

		if not ok then
			profile:EndSession()
			reject(("[Owl - Data] %s"):format(tostring(err)))
			return
		end

		local lost = Signal.new()
		local releasing = false

		profile.OnSessionEnd:Connect(function()
			if not releasing then
				lost:Fire()
			end
		end)

		resolve({
			Data = profile.Data,
			IsNew = isNew,
			Lost = lost,

			Save = function()
				if not profile:IsActive() then
					return Promise.reject("[Owl - Data] The session is not active anymore.")
				end

				local saved = Promise.fromEvent(profile.OnAfterSave):timeout(SaveTimeout, "[Owl - Data] Save timed out.")
				profile:Save()

				return saved
			end,

			Release = function()
				releasing = true

				if not profile:IsActive() then
					return Promise.resolve()
				end

				local ended = Promise.fromEvent(profile.OnSessionEnd):timeout(SaveTimeout, "[Owl - Data] Release timed out.")
				profile:EndSession()

				return ended
			end,
		})
	end)
end

return Adapter