-- Rex terminal backend (`rex` CLI).

local async = require("brief.async")

local M = {
	name = "rex",
}

function M.available()
	return vim.env.REX_BLOCK ~= nil and vim.env.REX_BLOCK ~= "" and vim.fn.executable("rex") == 1
end

local function rex(args, opts)
	local cmd = { "rex" }
	vim.list_extend(cmd, args)
	return async.system(cmd, opts)
end

local function call(block, method)
	return rex({ "block", "call", "-b", block, method }, { json = true })
end

local function basename(s)
	return s and s:match("([^/]+)$") or s or ""
end

local function blocks()
	local res = rex({ "block", "ls", "--json" }, { json = true })
	return res.blocks or {}
end

local function here_window(all_blocks)
	for _, b in ipairs(all_blocks) do
		if b.block_id == vim.env.REX_BLOCK then
			return b.window_id
		end
	end
	return nil
end

---@async
---@param filter? { tab?: "here"|string, cmd_any?: string[] }
---@return table[]
function M.find(filter)
	filter = filter or {}
	local all_blocks = blocks()
	local tab_id = filter.tab == "here" and here_window(all_blocks) or filter.tab

	local cmd_set
	if filter.cmd_any then
		cmd_set = {}
		for _, c in ipairs(filter.cmd_any) do
			cmd_set[c] = true
		end
	end

	local out = {}
	for _, b in ipairs(all_blocks) do
		if b.block_id == vim.env.REX_BLOCK then
			goto continue
		end
		if tab_id and b.window_id ~= tab_id then
			goto continue
		end
		local ok, proc = pcall(call, b.block_id, "process")
		local fg = ok and proc.foreground or vim.NIL
		if fg ~= vim.NIL and fg then
			local label = fg.script ~= vim.NIL and fg.script or fg.argv0 ~= vim.NIL and fg.argv0 or fg.name
			local cmd = basename(label):gsub("^%-", "")
			if not cmd_set or cmd_set[cmd] then
				local cwd = fg.cwd ~= vim.NIL and fg.cwd or ""
				table.insert(out, {
					id = b.block_id,
					tab_id = b.window_id,
					cwd = cwd,
					cmd = cmd,
					title = cmd,
					backend = M.name,
				})
			end
		end
		::continue::
	end
	return out
end

local function block_id(term)
	return type(term) == "table" and term.id or term
end

---@async
function M.paste(term, text)
	local id = block_id(term)
	local ok, modes_res = pcall(call, id, "modes")
	local modes = ok and modes_res.modes or {}
	local bracketed = false
	for _, m in ipairs(modes) do
		if m.number == 2004 and m.set then
			bracketed = true
			break
		end
	end
	if bracketed then
		text = "\27[200~" .. text .. "\27[201~"
	end
	rex({ "send", "-b", id, text })
end

---@async
function M.send(term, text)
	M.paste(term, text)
	rex({ "send-key", "-b", block_id(term), "enter" })
end

---@async
function M.focus(term)
	rex({ "focus", block_id(term) }, { check = false })
end

return M
