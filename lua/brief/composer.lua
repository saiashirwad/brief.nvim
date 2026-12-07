-- Persistent markdown composer buffer, staging extmarks, templates, and history.

local async = require("brief.async")
local config = require("brief.config")
local context = require("brief.context")
local transport = require("brief.transport")

local M = {}

local ns = vim.api.nvim_create_namespace("brief.staged")

local state = {
	buf = nil, ---@type integer?
	win = nil, ---@type integer?
	prev_win = nil, ---@type integer?
	items = {}, ---@type table[]
	next_id = 1,
	history = {}, ---@type { text: string, time: string, items: integer }[]
}

local function setup_highlights()
	vim.api.nvim_set_hl(0, "BriefStagedSign", { default = true, link = "DiagnosticInfo" })
	vim.api.nvim_set_hl(0, "BriefStagedVirt", { default = true, link = "Comment" })
end

---Number of staged items in the current draft.
---@return integer
function M.count()
	return #state.items
end

---Whether the composer buffer has non-whitespace content.
---@return boolean
function M.has_content()
	if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
		return false
	end
	local lines = vim.api.nvim_buf_get_lines(state.buf, 0, -1, false)
	return vim.trim(table.concat(lines, "\n")) ~= ""
end

---Get the raw trimmed text currently in the composer buffer.
---@return string
function M.get_text()
	if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
		return ""
	end
	local lines = vim.api.nvim_buf_get_lines(state.buf, 0, -1, false)
	return vim.trim(table.concat(lines, "\n"))
end

---Get prompt history entries (newest first).
---@return table[]
function M.get_history()
	return state.history
end

---Clear all staged extmarks across source buffers.
local function clear_extmarks()
	local cleared_bufs = {}
	for _, item in ipairs(state.items) do
		if item.buf and vim.api.nvim_buf_is_valid(item.buf) and not cleared_bufs[item.buf] then
			vim.api.nvim_buf_clear_namespace(item.buf, ns, 0, -1)
			cleared_bufs[item.buf] = true
		end
	end
end

---Place gutter signs & virtual text on a staged target range.
---@param item table
local function mark_item(item)
	if not item.buf or not vim.api.nvim_buf_is_valid(item.buf) then
		return
	end
	setup_highlights()
	local opts = config.options.composer
	local line_count = vim.api.nvim_buf_line_count(item.buf)
	local s = math.max(1, math.min(item.start_line, line_count))
	local e = math.max(s, math.min(item.end_line, line_count))

	if opts.signs then
		for lnum = s, e do
			pcall(vim.api.nvim_buf_set_extmark, item.buf, ns, lnum - 1, 0, {
				sign_text = opts.sign_text or "┃",
				sign_hl_group = "BriefStagedSign",
				priority = 10,
			})
		end
	end

	if opts.virtual_text then
		local label = " [brief #" .. item.id
		if item.note and vim.trim(item.note) ~= "" then
			local preview = vim.trim(item.note)
			if #preview > 40 then
				preview = preview:sub(1, 37) .. "..."
			end
			label = label .. ": " .. preview
		end
		label = label .. "]"
		pcall(vim.api.nvim_buf_set_extmark, item.buf, ns, s - 1, 0, {
			virt_text = { { label, "BriefStagedVirt" } },
			virt_text_pos = "eol",
			priority = 10,
		})
	end
end

---Parse a reference header line like `path/to/file.lua:10-25` or `@path/to/file.lua#L10-25 — note`.
---@param line string
---@return string?, integer?, integer?
local function parse_ref_line(line)
	local path, s, e = line:match("^@?(%S+):(%d+)%-(%d+)")
	if path then
		return path, tonumber(s), tonumber(e)
	end
	path, s, e = line:match("^@?(%S+)#L(%d+)%-(%d+)")
	if path then
		return path, tonumber(s), tonumber(e)
	end
	path, s = line:match("^@?(%S+):(%d+)")
	if path then
		return path, tonumber(s), tonumber(s)
	end
	return nil
end

---Resolve a relative or absolute path to a readable file path or loaded buffer.
---@param path string
---@return integer? buf, string? abs_path
local function resolve_path(path)
	local candidates = { path }
	if not vim.startswith(path, "/") then
		table.insert(candidates, vim.fn.getcwd() .. "/" .. path)
	end
	for _, p in ipairs(candidates) do
		local full = vim.fn.fnamemodify(p, ":p")
		local bufnr = vim.fn.bufnr(full)
		if bufnr ~= -1 and vim.api.nvim_buf_is_loaded(bufnr) then
			return bufnr, full
		end
		if vim.fn.filereadable(full) == 1 then
			return nil, full
		end
	end
	return nil, nil
end

---Toggle between a reference line and an inline fenced code block at the cursor in the composer.
function M.toggle_expand_at_cursor()
	if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
		return
	end
	local row = vim.api.nvim_win_get_cursor(0)[1]
	local line = vim.api.nvim_buf_get_lines(state.buf, row - 1, row, false)[1] or ""
	local path, s, e = parse_ref_line(line)
	if not path or not s or not e then
		vim.notify("brief.nvim: cursor is not on a file:start-end reference", vim.log.levels.INFO)
		return
	end

	local total = vim.api.nvim_buf_line_count(state.buf)
	local next_line = row < total and vim.api.nvim_buf_get_lines(state.buf, row, row + 1, false)[1] or nil

	-- If already expanded (fenced block starts on next line), collapse it.
	if next_line and vim.startswith(next_line, "```") then
		local close_row = nil
		for i = row + 2, total do
			local l = vim.api.nvim_buf_get_lines(state.buf, i - 1, i, false)[1]
			if l == "```" then
				close_row = i
				break
			end
		end
		if close_row then
			vim.api.nvim_buf_set_lines(state.buf, row, close_row, false, {})
			vim.bo[state.buf].modified = false
			return
		end
	end

	-- Otherwise expand from loaded buffer or disk.
	local src_buf, abs_path = resolve_path(path)
	local snippet_lines
	local ft = ""
	if src_buf then
		local max_l = vim.api.nvim_buf_line_count(src_buf)
		snippet_lines = vim.api.nvim_buf_get_lines(src_buf, math.max(0, s - 1), math.min(e, max_l), false)
		ft = vim.bo[src_buf].filetype or ""
	elseif abs_path then
		local all = vim.fn.readfile(abs_path)
		snippet_lines = {}
		for i = math.max(1, s), math.min(e, #all) do
			table.insert(snippet_lines, all[i])
		end
		ft = vim.filetype.match({ filename = abs_path }) or ""
	else
		vim.notify("brief.nvim: could not open " .. path, vim.log.levels.WARN)
		return
	end

	local block = { "```" .. ft }
	vim.list_extend(block, snippet_lines)
	table.insert(block, "```")
	vim.api.nvim_buf_set_lines(state.buf, row, row, false, block)
	vim.bo[state.buf].modified = false
end

---Jump from a reference line in the composer to the source file and line.
function M.jump_to_source()
	local row = vim.api.nvim_win_get_cursor(0)[1]
	local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ""
	local path, s = parse_ref_line(line)
	if not path then
		vim.notify("brief.nvim: no file reference on this line", vim.log.levels.INFO)
		return
	end
	local _, abs_path = resolve_path(path)
	if not abs_path then
		vim.notify("brief.nvim: file not found: " .. path, vim.log.levels.WARN)
		return
	end

	if state.prev_win and vim.api.nvim_win_is_valid(state.prev_win) then
		vim.api.nvim_set_current_win(state.prev_win)
	else
		vim.cmd("wincmd p")
	end
	vim.cmd.edit(vim.fn.fnameescape(abs_path))
	if s and s > 0 then
		pcall(vim.api.nvim_win_set_cursor, 0, { s, 0 })
	end
end

local function update_winbar()
	if not state.win or not vim.api.nvim_win_is_valid(state.win) then
		return
	end
	local pinned = transport.get_pinned()
	local target_label = pinned and (" -> " .. (pinned.cmd or pinned.id)) or ""
	local count_label = #state.items > 0 and string.format(" (%d staged)", #state.items) or ""
	vim.wo[state.win].winbar = string.format(
		" brief%s%s — <C-s> send | <leader>S paste | ge expand | q hide | X clear",
		count_label,
		target_label
	)
end

---Ensure the persistent composer buffer exists and return its bufnr.
---@return integer
function M.ensure_buf()
	if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
		return state.buf
	end

	local buf = vim.api.nvim_create_buf(false, true)
	state.buf = buf
	vim.bo[buf].buftype = "acwrite"
	vim.bo[buf].bufhidden = "hide"
	vim.bo[buf].swapfile = false
	vim.bo[buf].filetype = "markdown"
	pcall(vim.api.nvim_buf_set_name, buf, "brief://composer")

	vim.api.nvim_create_autocmd("BufWriteCmd", {
		buffer = buf,
		callback = function()
			vim.bo[buf].modified = false
			M.submit()
		end,
	})

	local map = function(mode, lhs, fn, desc)
		vim.keymap.set(mode, lhs, fn, { buffer = buf, silent = true, desc = "Brief: " .. desc })
	end

	map({ "n", "i" }, "<C-s>", function()
		if vim.fn.mode() == "i" then
			vim.cmd.stopinsert()
		end
		M.submit({ submit = true })
	end, "Send brief to agent")

	map("n", "<leader>S", function()
		M.submit({ submit = false })
	end, "Paste brief to agent without Enter")

	map("n", "q", function()
		M.close()
	end, "Hide composer (keep draft)")

	map("n", "X", function()
		M.clear()
		M.close()
	end, "Clear draft and close")

	map("n", "ge", function()
		M.toggle_expand_at_cursor()
	end, "Toggle expand/collapse reference")

	map("n", "gf", function()
		M.jump_to_source()
	end, "Jump to source file")

	map("n", "gd", function()
		M.jump_to_source()
	end, "Jump to source file")

	map("n", "gp", function()
		async.run(function()
			transport.pin()
			update_winbar()
		end)
	end, "Pin target agent")

	return buf
end

---Close (hide) the composer window without losing draft contents.
function M.close()
	if state.win and vim.api.nvim_win_is_valid(state.win) then
		vim.api.nvim_win_close(state.win, true)
	end
	state.win = nil
end

---Open the composer window (or focus it if already open).
---@param opts? { insert?: boolean }
function M.open(opts)
	opts = opts or {}
	local buf = M.ensure_buf()
	local cfg = config.options.composer

	if state.win and vim.api.nvim_win_is_valid(state.win) then
		vim.api.nvim_set_current_win(state.win)
		update_winbar()
		return
	end

	state.prev_win = vim.api.nvim_get_current_win()

	if cfg.position == "float" then
		local width = math.min(cfg.width or 80, math.floor(vim.o.columns * 0.85))
		local height = math.min(cfg.height or 16, math.floor(vim.o.lines * 0.65))
		state.win = vim.api.nvim_open_win(buf, true, {
			relative = "editor",
			row = math.floor((vim.o.lines - height) / 2),
			col = math.floor((vim.o.columns - width) / 2),
			width = width,
			height = height,
			style = "minimal",
			border = "rounded",
			title = " brief ",
			title_pos = "center",
		})
	elseif cfg.position == "vertical" then
		vim.cmd("botright " .. (cfg.width or 80) .. "vsplit")
		state.win = vim.api.nvim_get_current_win()
		vim.api.nvim_win_set_buf(state.win, buf)
	else
		local pos = cfg.position == "topleft" and "topleft" or "botright"
		vim.cmd(pos .. " " .. (cfg.height or 16) .. "split")
		state.win = vim.api.nvim_get_current_win()
		vim.api.nvim_win_set_buf(state.win, buf)
	end

	vim.wo[state.win].number = false
	vim.wo[state.win].relativenumber = false
	vim.wo[state.win].wrap = true
	vim.wo[state.win].linebreak = true
	update_winbar()

	vim.api.nvim_win_set_cursor(state.win, { 1, 0 })
	local should_insert = opts.insert
	if should_insert == nil then
		should_insert = cfg.insert_on_open
	end
	if should_insert then
		vim.cmd.startinsert()
	end
end

---Toggle the composer window open/closed.
function M.toggle()
	if state.win and vim.api.nvim_win_is_valid(state.win) then
		M.close()
	else
		M.open({ insert = false })
	end
end

---Append raw markdown text block to the composer buffer.
---@param block string
---@param opts? { prepend?: boolean }
function M.append_block(block, opts)
	opts = opts or {}
	local buf = M.ensure_buf()
	local existing = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
	local is_empty = vim.trim(table.concat(existing, "\n")) == ""
	local new_lines = vim.split(block, "\n", { plain = true })

	if is_empty then
		if opts.prepend then
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, new_lines)
		else
			-- Leave two blank lines at the top for the user's overarching instruction
			local out = { "", "" }
			vim.list_extend(out, new_lines)
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, out)
		end
	elseif opts.prepend then
		local out = vim.list_extend({}, new_lines)
		table.insert(out, "")
		vim.list_extend(out, existing)
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, out)
	else
		local out = vim.list_extend({}, existing)
		if out[#out] ~= "" then
			table.insert(out, "")
		end
		vim.list_extend(out, new_lines)
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, out)
	end

	vim.bo[buf].modified = false
	update_winbar()
end

---Stage a code Target (optionally with an inline note) into the composer.
---@param target brief.Target
---@param opts? { mode?: "auto"|"snippet"|"reference", note?: string }
---@return table item
function M.stage_target(target, opts)
	opts = opts or {}
	local formatted = context.format_target(target, opts)
	local item = {
		id = state.next_id,
		buf = target.buf,
		path = target.path,
		rel = target.rel,
		start_line = target.start_line,
		end_line = target.end_line,
		note = opts.note,
	}
	state.next_id = state.next_id + 1
	table.insert(state.items, item)
	mark_item(item)
	M.append_block(formatted)
	return item
end

---Clear the composer buffer and remove all staged extmarks.
function M.clear()
	clear_extmarks()
	state.items = {}
	state.next_id = 1
	if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
		vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, { "" })
		vim.bo[state.buf].modified = false
	end
	update_winbar()
end

---Submit the composer contents to the coding agent.
---@param opts? { submit?: boolean }
function M.submit(opts)
	local text = M.get_text()
	if text == "" then
		vim.notify("brief.nvim: composer is empty", vim.log.levels.INFO)
		return
	end

	local item_count = #state.items
	M.close()

	async.run(function()
		local ok = transport.deliver(text, opts)
		if ok then
			table.insert(state.history, 1, {
				text = text,
				time = os.date("%H:%M:%S"),
				items = item_count,
			})
			local limit = config.options.history_limit or 50
			while #state.history > limit do
				table.remove(state.history)
			end
			if config.options.composer.clear_on_send then
				M.clear()
			end
		end
	end)
end

---Open a picker to reload a previously sent prompt from history.
function M.pick_history()
	if #state.history == 0 then
		vim.notify("brief.nvim: no prompt history yet", vim.log.levels.INFO)
		return
	end
	async.run(function()
		local choice = async.select(state.history, {
			prompt = "Brief history:",
			format_item = function(entry)
				local first = vim.trim((entry.text:match("^[^\n]+") or ""))
				if #first > 60 then
					first = first:sub(1, 57) .. "..."
				end
				return string.format("[%s] %s", entry.time, first)
			end,
		})
		if choice then
			M.clear()
			local buf = M.ensure_buf()
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(choice.text, "\n", { plain = true }))
			vim.bo[buf].modified = false
			M.open({ insert = false })
		end
	end)
end

---Insert a named template (or pick one interactively) at the top of the composer.
---@param name? string
function M.apply_template(name)
	local templates = config.options.templates or {}
	local function apply(text)
		M.append_block(text, { prepend = true })
		M.open({ insert = false })
	end

	if name and name ~= "" then
		if templates[name] then
			apply(templates[name])
		else
			vim.notify("brief.nvim: unknown template '" .. name .. "'", vim.log.levels.WARN)
		end
		return
	end

	local names = vim.tbl_keys(templates)
	table.sort(names)
	if #names == 0 then
		vim.notify("brief.nvim: no templates configured", vim.log.levels.INFO)
		return
	end

	async.run(function()
		local choice = async.select(names, {
			prompt = "Brief template:",
			format_item = function(k)
				return k .. " — " .. templates[k]
			end,
		})
		if choice then
			apply(templates[choice])
		end
	end)
end

return M
