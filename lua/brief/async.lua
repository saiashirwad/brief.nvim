-- Minimal coroutine-based async primitives with zero external dependencies.

local M = {}

local unpack = unpack or table.unpack

---@param co thread
local function resume(co, ...)
	local ok, err = coroutine.resume(co, ...)
	if not ok then
		vim.schedule(function()
			vim.notify("brief.nvim: " .. tostring(err), vim.log.levels.ERROR)
		end)
	end
end

---Start an async function in a coroutine.
---@param fn async fun(...: any)
---@param ... any
function M.run(fn, ...)
	local args = { n = select("#", ...), ... }
	resume(coroutine.create(function()
		fn(unpack(args, 1, args.n))
	end))
end

---Await a callback-based operation.
---@async
---@param register fun(resolve: fun(...: any))
---@return any ...
function M.await(register)
	local co = assert(coroutine.running(), "brief.async.await: must be called inside brief.async.run")
	local settled, result
	register(function(...)
		if settled then
			return
		end
		settled = true
		result = { n = select("#", ...), ... }
		if coroutine.status(co) == "suspended" then
			vim.schedule(function()
				resume(co, unpack(result, 1, result.n))
			end)
		end
	end)
	if settled then
		return unpack(result, 1, result.n)
	end
	return coroutine.yield()
end

---@class brief.SystemOpts: vim.SystemOpts
---@field check? boolean throw on nonzero exit (default true)
---@field json? boolean decode stdout as JSON

---Awaitable vim.system wrapper.
---@async
---@param cmd string[]
---@param opts? brief.SystemOpts
---@return vim.SystemCompleted|any
function M.system(cmd, opts)
	opts = opts or {}
	local sysopts = { text = true } ---@type vim.SystemOpts
	for k, v in pairs(opts) do
		if k ~= "check" and k ~= "json" then
			sysopts[k] = v
		end
	end
	---@type vim.SystemCompleted
	local res = M.await(function(resolve)
		local ok, err = pcall(vim.system, cmd, sysopts, resolve)
		if not ok then
			resolve({ code = 127, signal = 0, stdout = "", stderr = tostring(err) })
		end
	end)
	if res.code ~= 0 and opts.check ~= false then
		error(("`%s` failed (%d): %s"):format(table.concat(cmd, " "), res.code, vim.trim(res.stderr or "")), 0)
	end
	if opts.json then
		local ok, decoded = pcall(vim.json.decode, res.stdout or "")
		if not ok then
			error(("`%s` returned invalid JSON: %s"):format(table.concat(cmd, " "), tostring(decoded)), 0)
		end
		return decoded
	end
	return res
end

---Awaitable vim.ui.select.
---@async
---@generic T
---@param items T[]
---@param opts? table
---@return T?
function M.select(items, opts)
	return M.await(function(resolve)
		vim.ui.select(items, opts or {}, resolve)
	end)
end

---Awaitable vim.ui.input.
---@async
---@param opts? table
---@return string?
function M.input(opts)
	return M.await(function(resolve)
		vim.ui.input(opts or {}, resolve)
	end)
end

return M
