-- Ghostty terminal backend (macOS AppleScript / JXA).

local async = require("brief.async")

local M = {
	name = "ghostty",
}

function M.available()
	return vim.env.TERM_PROGRAM == "ghostty" and vim.fn.executable("osascript") == 1
end

local function jxa(expr)
	local out = async.system({ "osascript", "-l", "JavaScript", "-e", "const g = Application('Ghostty');\n" .. expr })
	local s = vim.trim(out.stdout or "")
	if s == "" then
		return nil
	end
	return vim.json.decode(s)
end

local function cmd_of(pid)
	local out = async.system({ "ps", "-p", tostring(pid), "-o", "args=" }, { check = false })
	local cmd = vim.trim(out.stdout or ""):match("^%S+") or ""
	return cmd:match("([^/]+)$") or cmd
end

local function all_terms()
	local raw = jxa([[
		const out = [];
		for (const w of g.windows()) {
			for (const tab of w.tabs()) {
				for (const t of tab.terminals()) {
					out.push({
						id: t.id(),
						tab_id: tab.id(),
						window_id: w.id(),
						tty: t.tty(),
						pid: t.pid(),
						cwd: t.workingDirectory(),
						title: t.name(),
					});
				}
			}
		}
		JSON.stringify(out);
	]]) or {}
	for _, t in ipairs(raw) do
		t.cmd = cmd_of(t.pid)
		t.backend = M.name
	end
	return raw
end

local function here_term(terms)
	local by_pid = {}
	for _, t in ipairs(terms) do
		by_pid[t.pid] = t
	end
	local pid = vim.fn.getpid()
	local seen = {}
	while pid and pid > 1 and not seen[pid] do
		seen[pid] = true
		if by_pid[pid] then
			return by_pid[pid]
		end
		local out = async.system({ "ps", "-p", tostring(pid), "-o", "ppid=" }, { check = false })
		pid = tonumber(vim.trim(out.stdout or ""))
	end
	return nil
end

---@async
function M.find(filter)
	filter = filter or {}
	local terms = all_terms()
	local self_term = here_term(terms)
	local tab_id = filter.tab == "here" and (self_term and self_term.tab_id) or filter.tab

	local cmd_set
	if filter.cmd_any then
		cmd_set = {}
		for _, c in ipairs(filter.cmd_any) do
			cmd_set[c] = true
		end
	end

	local out = {}
	for _, t in ipairs(terms) do
		local is_self = self_term and t.id == self_term.id
		if not is_self and (not tab_id or t.tab_id == tab_id) and (not cmd_set or cmd_set[t.cmd]) then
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
	jxa(string.format(
		[[
			const t = g.terminals().find(x => x.id() === %s);
			if (!t) throw "ghostty terminal gone";
			g.inputText(%s, { to: t });
		]],
		vim.json.encode(term_id(term)),
		vim.json.encode(text)
	))
end

---@async
function M.send(term, text)
	M.paste(term, text)
	jxa(string.format(
		[[
			const t = g.terminals().find(x => x.id() === %s);
			if (!t) throw "ghostty terminal gone";
			g.sendKey("enter", { to: t });
		]],
		vim.json.encode(term_id(term))
	))
end

---@async
function M.focus(term)
	pcall(
		jxa,
		string.format(
			[[
				const t = g.terminals().find(x => x.id() === %s);
				if (t) g.focus(t);
			]],
			vim.json.encode(term_id(term))
		)
	)
end

return M
