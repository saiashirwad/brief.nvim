-- tmux terminal backend.

local async = require("brief.async")

local M = {
	name = "tmux",
}

function M.available()
	return vim.env.TMUX ~= nil and vim.env.TMUX ~= "" and vim.fn.executable("tmux") == 1
end

local function basename(s)
	return s and s:match("([^/]+)$") or s or ""
end

---@async
function M.find(filter)
	filter = filter or {}
	local scope = filter.tab == "here" and {} or { "-a" }
	local args = { "tmux", "list-panes" }
	vim.list_extend(args, scope)
	vim.list_extend(args, {
		"-F",
		"#{pane_id}\t#{window_id}\t#{pane_current_command}\t#{pane_current_path}\t#{pane_title}",
	})

	local res = async.system(args, { check = false })
	if res.code ~= 0 then
		return {}
	end

	local cmd_set
	if filter.cmd_any then
		cmd_set = {}
		for _, c in ipairs(filter.cmd_any) do
			cmd_set[c] = true
		end
	end

	local self_pane = vim.env.TMUX_PANE
	local out = {}
	for _, line in ipairs(vim.split(res.stdout or "", "\n", { trimempty = true })) do
		local id, win_id, cmd, cwd, title = line:match("^([^\t]+)\t([^\t]+)\t([^\t]*)\t([^\t]*)\t(.*)$")
		if id and id ~= self_pane then
			local base = basename(cmd)
			if not cmd_set or cmd_set[base] then
				table.insert(out, {
					id = id,
					tab_id = win_id,
					cmd = base,
					cwd = cwd or "",
					title = title or "",
					backend = M.name,
				})
			end
		end
	end
	return out
end

local function pane_id(term)
	return type(term) == "table" and term.id or term
end

---@async
function M.paste(term, text)
	local buf_name = "brief_nvim_" .. tostring(vim.fn.getpid())
	async.system({ "tmux", "load-buffer", "-b", buf_name, "-" }, { stdin = text })
	async.system({ "tmux", "paste-buffer", "-p", "-d", "-b", buf_name, "-t", pane_id(term) })
end

---@async
function M.send(term, text)
	M.paste(term, text)
	async.system({ "tmux", "send-keys", "-t", pane_id(term), "Enter" })
end

---@async
function M.focus(term)
	async.system({ "tmux", "select-pane", "-t", pane_id(term) }, { check = false })
end

return M
