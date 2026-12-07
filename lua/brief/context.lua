local async = require("brief.async")
local config = require("brief.config")

local M = {}

---@class brief.Target
---@field buf integer
---@field path string
---@field rel string
---@field ft string
---@field start_line integer 1-indexed inclusive
---@field end_line integer 1-indexed inclusive
---@field text string
---@field modified boolean

---@class brief.Ctx
---@field buf integer
---@field win integer
---@field path string
---@field rel string
---@field ft string
---@field row integer
---@field col integer
---@field mode string
---@field root string
---@field sel? brief.Target

---Compute project root for a buffer.
---@param buf integer
---@return string
function M.root(buf)
	return vim.fs.root(buf, { ".git" }) or vim.fn.getcwd()
end

---Compute display path relative to project root when possible.
---@param path string
---@param root? string
---@return string
function M.relpath(path, root)
	if not path or path == "" then
		return "[No Name]"
	end
	root = root or vim.fn.getcwd()
	return vim.fs.relpath(root, path) or vim.fn.fnamemodify(path, ":~:.")
end

---Grab a 1-indexed inclusive line range from a buffer as a Target.
---@param buf integer
---@param start_line integer
---@param end_line integer
---@return brief.Target
function M.grab(buf, start_line, end_line)
	local line_count = vim.api.nvim_buf_line_count(buf)
	start_line = math.max(1, math.min(start_line, line_count))
	end_line = math.max(start_line, math.min(end_line, line_count))
	local path = vim.api.nvim_buf_get_name(buf)
	local root = M.root(buf)
	local lines = vim.api.nvim_buf_get_lines(buf, start_line - 1, end_line, false)
	return {
		buf = buf,
		path = path,
		rel = M.relpath(path, root),
		ft = vim.bo[buf].filetype or "",
		start_line = start_line,
		end_line = end_line,
		text = table.concat(lines, "\n"),
		modified = vim.bo[buf].modified or path == "",
	}
end

---Innermost treesitter node matching any pattern in `kinds`, as 1-indexed inclusive lines.
---@param buf integer
---@param row0 integer
---@param col0 integer
---@param kinds string[]
---@return integer?, integer?
local function ts_range(buf, row0, col0, kinds)
	local ok, parser = pcall(vim.treesitter.get_parser, buf)
	if not ok or not parser then
		return nil
	end
	local ok_parse, trees = pcall(parser.parse, parser)
	if not ok_parse or not trees or not trees[1] then
		return nil
	end
	local root = trees[1]:root()
	if not root then
		return nil
	end
	local node = root:named_descendant_for_range(row0, col0, row0, col0)
	while node do
		local t = node:type()
		for _, kind in ipairs(kinds) do
			if t:match(kind) then
				local s, _, e, ec = node:range()
				-- If node ends at column 0 of the next line, exclude that trailing line.
				if ec == 0 and e > s then
					e = e - 1
				end
				return s + 1, e + 1
			end
		end
		node = node:parent()
	end
	return nil
end

---Capture a synchronous snapshot of cursor/selection state at keypress time.
---@param range? { line1: integer, line2: integer }
---@return brief.Ctx
function M.capture(range)
	local buf = vim.api.nvim_get_current_buf()
	local win = vim.api.nvim_get_current_win()
	local cursor = vim.api.nvim_win_get_cursor(win)
	local path = vim.api.nvim_buf_get_name(buf)
	local root = M.root(buf)
	local mode = vim.fn.mode()

	---@type brief.Ctx
	local ctx = {
		buf = buf,
		win = win,
		path = path,
		rel = M.relpath(path, root),
		ft = vim.bo[buf].filetype or "",
		row = cursor[1],
		col = cursor[2] + 1,
		mode = mode,
		root = root,
	}

	if range and range.line1 and range.line2 then
		ctx.sel = M.grab(buf, math.min(range.line1, range.line2), math.max(range.line1, range.line2))
	elseif mode:match("[vV\22]") then
		local a, b = vim.fn.line("v"), vim.fn.line(".")
		ctx.sel = M.grab(buf, math.min(a, b), math.max(a, b))
	end

	return ctx
end

---Resolve the target for a captured context:
---visual selection / command range -> innermost treesitter node -> current line.
---@param ctx brief.Ctx
---@param kinds? string[]
---@return brief.Target
function M.resolve_target(ctx, kinds)
	if ctx.sel then
		return ctx.sel
	end
	local s, e = ts_range(ctx.buf, ctx.row - 1, math.max(0, ctx.col - 1), kinds or config.options.target_kinds)
	if not s or not e then
		s, e = ctx.row, ctx.row
	end
	return M.grab(ctx.buf, s, e)
end

---Format a Target as either a reference (`path:start-end`) or a fenced code block.
---@param target brief.Target
---@param opts? { mode?: "auto"|"snippet"|"reference", note?: string }
---@return string
function M.format_target(target, opts)
	opts = opts or {}
	local fmt = config.options.format
	local mode = opts.mode or fmt.mode
	local line_count = target.end_line - target.start_line + 1

	local use_snippet = false
	if mode == "snippet" then
		use_snippet = true
	elseif mode == "reference" then
		use_snippet = false
	else
		-- auto: always inline unsaved/modified buffers or short selections; reference large clean files
		use_snippet = target.modified or line_count <= (fmt.auto_max_lines or 25)
	end

	local header = string.format(fmt.reference_format or "%s:%d-%d", target.rel, target.start_line, target.end_line)
	local parts = {}
	if opts.note and vim.trim(opts.note) ~= "" then
		table.insert(parts, header .. " — " .. vim.trim(opts.note))
	else
		table.insert(parts, header)
	end

	if use_snippet then
		table.insert(parts, string.format("```%s\n%s\n```", target.ft or "", target.text))
	end

	return table.concat(parts, "\n")
end

---Collect and format diagnostics for a scope: "line" | "buf" | "workspace".
---@param ctx brief.Ctx
---@param scope "line"|"buf"|"workspace"
---@return string?, integer
function M.format_diagnostics(ctx, scope)
	local list
	if scope == "workspace" then
		list = vim.diagnostic.get(nil)
	elseif scope == "line" then
		list = vim.diagnostic.get(ctx.buf, { lnum = ctx.row - 1 })
	else
		list = vim.diagnostic.get(ctx.buf)
	end

	if #list == 0 then
		return nil, 0
	end

	local sorted = vim.list_extend({}, list)
	table.sort(sorted, function(a, b)
		if a.bufnr ~= b.bufnr then
			return (a.bufnr or 0) < (b.bufnr or 0)
		end
		return a.lnum < b.lnum
	end)

	local lines = {}
	for _, d in ipairs(sorted) do
		local b = d.bufnr or ctx.buf
		local path = vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b) or ctx.path
		local rel = M.relpath(path, ctx.root)
		local sev = vim.diagnostic.severity[d.severity] or "INFO"
		table.insert(lines, string.format("%s:%d: [%s] %s", rel, d.lnum + 1, sev, d.message))
	end

	return table.concat(lines, "\n"), #lines
end

---Format current quickfix list.
---@param root? string
---@return string?, integer
function M.format_quickfix(root)
	local qf = vim.fn.getqflist()
	if #qf == 0 then
		return nil, 0
	end
	local lines = {}
	for _, item in ipairs(qf) do
		local path = item.bufnr and item.bufnr > 0 and vim.api.nvim_buf_get_name(item.bufnr) or ""
		local rel = path ~= "" and M.relpath(path, root) or ""
		local loc = rel ~= "" and string.format("%s:%d", rel, item.lnum or 0) or ""
		local text = vim.trim(item.text or "")
		if loc ~= "" and text ~= "" then
			table.insert(lines, loc .. ": " .. text)
		elseif text ~= "" then
			table.insert(lines, text)
		elseif loc ~= "" then
			table.insert(lines, loc)
		end
	end
	if #lines == 0 then
		return nil, 0
	end
	return table.concat(lines, "\n"), #lines
end

---Format open listed buffers as relative paths.
---@param root? string
---@return string?, integer
function M.format_buffers(root)
	local paths = {}
	local seen = {}
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buflisted then
			local name = vim.api.nvim_buf_get_name(buf)
			if name ~= "" then
				local rel = M.relpath(name, root)
				if not seen[rel] then
					seen[rel] = true
					table.insert(paths, "- " .. rel)
				end
			end
		end
	end
	if #paths == 0 then
		return nil, 0
	end
	table.sort(paths)
	return "Open files:\n" .. table.concat(paths, "\n"), #paths
end

---Extract the git hunk containing `row` from unified diff text.
---@param diff string
---@param row integer
---@return string?
function M.extract_hunk_at_line(diff, row)
	if not diff or diff == "" then
		return nil
	end
	local lines = vim.split(diff, "\n", { plain = true })
	local header = {}
	local hunks = {}
	local current

	for _, line in ipairs(lines) do
		if vim.startswith(line, "@@ ") then
			local new_start, new_count = line:match("%+(%d+),?(%d*)")
			local s = tonumber(new_start) or 1
			local c = new_count == "" and 1 or (tonumber(new_count) or 0)
			current = {
				start_line = s,
				end_line = math.max(s, s + math.max(c, 1) - 1),
				lines = { line },
			}
			table.insert(hunks, current)
		elseif current then
			table.insert(current.lines, line)
		else
			table.insert(header, line)
		end
	end

	for _, h in ipairs(hunks) do
		if row >= h.start_line and row <= h.end_line then
			local out = vim.list_extend(vim.list_extend({}, header), h.lines)
			return table.concat(out, "\n")
		end
	end
	return nil
end

---Collect git diff for "hunk" | "diff" | "staged".
---@async
---@param ctx brief.Ctx
---@param mode "hunk"|"diff"|"staged"
---@return string?
function M.format_git(ctx, mode)
	local args
	if mode == "staged" then
		args = { "git", "diff", "--cached" }
	elseif mode == "hunk" then
		if ctx.path == "" then
			return nil
		end
		args = { "git", "diff", "--", ctx.path }
	else
		args = { "git", "diff" }
	end

	local res = async.system(args, { cwd = ctx.root, check = false })
	if res.code ~= 0 then
		return nil
	end
	local diff = vim.trim(res.stdout or "")
	if diff == "" then
		return nil
	end

	if mode == "hunk" then
		local hunk = M.extract_hunk_at_line(diff, ctx.row)
		if not hunk then
			return nil
		end
		return string.format("git hunk (%s:%d)\n```diff\n%s\n```", ctx.rel, ctx.row, hunk)
	end

	local label = mode == "staged" and "git diff --cached" or "git diff"
	return string.format("%s\n```diff\n%s\n```", label, diff)
end

return M
