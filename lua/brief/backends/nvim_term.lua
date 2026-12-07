-- Built-in Neovim :terminal buffer backend.

local M = {
	name = "nvim_term",
}

local function basename(s)
	return s and s:match("([^/]+)$") or s or ""
end

local function term_buffers()
	local out = {}
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "terminal" then
			local chan = vim.b[buf].terminal_job_id
			if chan and chan > 0 then
				local name = vim.api.nvim_buf_get_name(buf)
				local cmd_part = name:match(":([^:]+)$") or ""
				local cmd = basename(cmd_part:match("^%S+") or "")
				table.insert(out, {
					id = chan,
					buf = buf,
					tab_id = 0,
					cmd = cmd,
					cwd = vim.fn.getcwd(),
					title = name,
					backend = M.name,
				})
			end
		end
	end
	return out
end

function M.available()
	return #term_buffers() > 0
end

---@async
function M.find(filter)
	filter = filter or {}
	local cmd_set
	if filter.cmd_any then
		cmd_set = {}
		for _, c in ipairs(filter.cmd_any) do
			cmd_set[c] = true
		end
	end
	local out = {}
	for _, t in ipairs(term_buffers()) do
		if not cmd_set or cmd_set[t.cmd] then
			table.insert(out, t)
		end
	end
	return out
end

local function chan_id(term)
	return type(term) == "table" and term.id or term
end

---@async
function M.paste(term, text)
	vim.api.nvim_chan_send(chan_id(term), "\27[200~" .. text .. "\27[201~")
end

---@async
function M.send(term, text)
	M.paste(term, text)
	vim.api.nvim_chan_send(chan_id(term), "\r")
end

---@async
function M.focus(term)
	if type(term) == "table" and term.buf and vim.api.nvim_buf_is_valid(term.buf) then
		for _, win in ipairs(vim.api.nvim_list_wins()) do
			if vim.api.nvim_win_get_buf(win) == term.buf then
				vim.api.nvim_set_current_win(win)
				return
			end
		end
	end
end

return M
