--!strict
--[[
				Owl - Data utilities
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local DataUtil = {}
DataUtil.VersionKey = "_version"

-- > // Func : Deep Copy \\ < --

function DataUtil.DeepCopy<T>(value: T): T
	if type(value) ~= "table" then
		return value
	end

	local copy = {}

	for key, item in pairs(value :: any) do
		copy[DataUtil.DeepCopy(key)] = DataUtil.DeepCopy(item)
	end

	return copy :: any
end

-- > // Func : Reconcile \\ < --

function DataUtil.Reconcile(target: {[any]: any}, template: {[any]: any})
	for key, value in pairs(template) do
		if type(key) == "string" then
			if target[key] == nil then
				target[key] = DataUtil.DeepCopy(value)
			elseif type(target[key]) == "table" and type(value) == "table" then
				DataUtil.Reconcile(target[key], value)
			end
		end
	end
end

-- > // Func : Latest Version \\ < --

function DataUtil.LatestVersion(migrations: {[number]: any}?): number
	local latest = 0

	for version in pairs(migrations or {}) do
		assert(type(version) == "number" and version % 1 == 0 and version > 0, "[Owl - Data] Migration keys must be positive integers (1, 2, 3...).")

		if version > latest then
			latest = version
		end
	end

	return latest
end

-- > // Func : Apply Migrations \\ < --

function DataUtil.ApplyMigrations(data: {[any]: any}, migrations: {[number]: (data: {[any]: any}) -> ()}?, isNew: boolean): (boolean, string?)
	local latest = DataUtil.LatestVersion(migrations)

	if latest == 0 then
		return true, nil
	end

	local current = data[DataUtil.VersionKey]

	if current == nil then
		if isNew then
			data[DataUtil.VersionKey] = latest
			return true, nil
		end

		current = 0
	end

	if current >= latest then
		return true, nil
	end

	local copy = DataUtil.DeepCopy(data)

	for version = current + 1, latest do
		local migration = (migrations :: any)[version]

		if migration ~= nil then
			if type(migration) ~= "function" then
				return false, ("migration v%d is not a function"):format(version)
			end

			local ok, err = xpcall(migration, debug.traceback, copy)

			if not ok then
				return false, ("migration v%d failed, the profile was left untouched:\n%s"):format(version, tostring(err))
			end
		end

		copy[DataUtil.VersionKey] = version
	end

	table.clear(data)

	for key, value in pairs(copy) do
		data[key] = value
	end

	return true, nil
end

return DataUtil