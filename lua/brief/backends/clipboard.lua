-- Clipboard fallback backend (copies prompt to system '+' register).

local M = {
	name = "clipboard",
}

function M.available()
	return true
end

---@async
function M.find(_)
	return {
		{
			id = "clipboard",
			tab_id = 0,
			cmd = "clipboard",
			cwd = "",
			title = "System clipboard (+)",
			backend = M.name,
		},
	}
end

---@async
function M.paste(_, text)
	vim.fn.setreg("+", text)
	vim.notify("brief.nvim: copied prompt to clipboard (+)", vim.log.levels.INFO)
end

---@async
function M.send(term, text)
	M.paste(term, text)
end

---@async
function M.focus(_) end

return M
