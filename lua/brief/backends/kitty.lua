-- Kitty terminal backend (`kitten @` remote control).

local async = require("brief.async")

local M = {
	name = "kitty",
}

function M.available()
	return vim.env.KITTY_WINDOW_ID ~= nil and vim.env.KITTY_WINDOW_ID ~= "" and vim.fn.executable("kitten") == 1
end

local function cmd_of(win)
	if win.foreground_processes and #win.foreground_processes > 0 then
		local c = win.foreground_processes[1].cmdline
		if c and c[1] then
			return c[1]:match("([^/]+)$") or c[1]
		end
	end
	local out = async.system({ "ps", "-p", tostring(win.pid), "-o", "args=" }, { check = false })
	local cmd = vim.trim(out.stdout or ""):match("^%S+") or ""
	return cmd:match("([^/]+)$") or cmd
end

local function all_terms()
	local res = async.system({ "kitten", "@", "ls" }, { check = false })
	local ok, raw = pcall(vim.json.decode, res.stdout or "")
	if not ok or type(raw) ~= "table" then
		return {}
	end
	local out = {}
	for _, os_win in ipairs(raw) do
		for _, tab in ipairs(os_win.tabs or {}) do
			for _, win in ipairs(tab.windows or {}) do
				table.insert(out, {
					id = win.id,
					tab_id = tab.id,
					pid = win.pid,
					cwd = win.cwd or "",
					title = win.title or "",
					cmd = cmd_of(win),
					backend = M.name,
				})
			end
		end
	end
	return out
end

local function here_tab_id(terms)
	local self_id = tonumber(vim.env.KITTY_WINDOW_ID)
	if self_id then
		for _, t in ipairs(terms) do
			if t.id == self_id then
				return t.tab_id
			end
		end
	end
	return nil
end

---@async
---@param filter? { tab?: "here"|integer, cmd_any?: string[] }
---@return table[]
function M.find(filter)
	filter = filter or {}
	local terms = all_terms()
	local self_id = tonumber(vim.env.KITTY_WINDOW_ID)
	local tab_id = filter.tab == "here" and here_tab_id(terms) or filter.tab

	local cmd_set
	if filter.cmd_any then
		cmd_set = {}
		for _, c in ipairs(filter.cmd_any) do
			cmd_set[c] = true
		end
	end

	local out = {}
	for _, t in ipairs(terms) do
		if t.id ~= self_id and (not tab_id or t.tab_id == tab_id) and (not cmd_set or cmd_set[t.cmd]) then
			table.insert(out, t)
		end
	end
	return out
end

local function term_id(term)
	return type(term) == "table" and term.id or term
end

---@async
function M.paste(term, text)
	async.system(
		{ "kitten", "@", "send-text", "--match=id:" .. term_id(term), "--stdin", "--bracketed-paste=auto" },
		{ stdin = text, check = false }
	)
end

---@async
function M.send(term, text)
	M.paste(term, text)
	async.system({ "kitten", "@", "send-key", "--match=id:" .. term_id(term), "enter" }, { check = false })
end

---@async
function M.focus(term)
	async.system({ "kitten", "@", "focus-window", "--match=id:" .. term_id(term) }, { check = false })
end

return M
