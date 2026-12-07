-- WezTerm terminal backend (`wezterm cli`).

local async = require("brief.async")

local M = {
	name = "wezterm",
}

function M.available()
	return vim.env.WEZTERM_PANE ~= nil and vim.env.WEZTERM_PANE ~= "" and vim.fn.executable("wezterm") == 1
end

local function basename(s)
	return s and s:match("([^/]+)$") or s or ""
end

local function normalize_cwd(cwd)
	if not cwd then
		return ""
	end
	return (cwd:gsub("^file://[^/]*", ""))
end

---@async
function M.find(filter)
	filter = filter or {}
	local res = async.system({ "wezterm", "cli", "list", "--format", "json" }, { check = false })
	local ok, raw = pcall(vim.json.decode, res.stdout or "")
	if not ok or type(raw) ~= "table" then
		return {}
	end

	local self_pane = tonumber(vim.env.WEZTERM_PANE)
	local here_tab
	for _, p in ipairs(raw) do
		if p.pane_id == self_pane then
			here_tab = p.tab_id
			break
		end
	end

	local tab_id = filter.tab == "here" and here_tab or filter.tab
	local cmd_set
	if filter.cmd_any then
		cmd_set = {}
		for _, c in ipairs(filter.cmd_any) do
			cmd_set[c] = true
		end
	end

	local out = {}
	for _, p in ipairs(raw) do
		if p.pane_id ~= self_pane and (not tab_id or p.tab_id == tab_id) then
			local title = p.title or ""
			local cmd = basename(title:match("^%S+") or "")
			if not cmd_set or cmd_set[cmd] then
				table.insert(out, {
					id = p.pane_id,
					tab_id = p.tab_id,
					cmd = cmd,
					cwd = normalize_cwd(p.cwd),
					title = title,
					backend = M.name,
				})
			end
		end
	end
	return out
end

local function pane_id(term)
	return tostring(type(term) == "table" and term.id or term)
end

---@async
function M.paste(term, text)
	async.system({ "wezterm", "cli", "send-text", "--pane-id", pane_id(term) }, { stdin = text })
end

---@async
function M.send(term, text)
	M.paste(term, text)
	async.system({ "wezterm", "cli", "send-text", "--pane-id", pane_id(term), "--no-paste", "\r" })
end

---@async
function M.focus(term)
	async.system({ "wezterm", "cli", "activate-pane", "--pane-id", pane_id(term) }, { check = false })
end

return M
