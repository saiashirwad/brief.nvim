-- brief.nvim — Code-first prompt composer for CLI coding agents.

local async = require("brief.async")
local composer = require("brief.composer")
local config = require("brief.config")
local context = require("brief.context")
local transport = require("brief.transport")

local M = {}

local function exit_visual()
	if vim.fn.mode():match("[vV\22]") then
		vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
	end
end

---Quick-send: stage current target (selection / treesitter node / line) and open composer ready to type.
---@param opts? { range?: { line1: integer, line2: integer }, mode?: "auto"|"snippet"|"reference" }
function M.send(opts)
	opts = opts or {}
	local ctx = context.capture(opts.range)
	exit_visual()
	local target = context.resolve_target(ctx)
	composer.stage_target(target, { mode = opts.mode })
	composer.open({ insert = true })
end

---Stage current target into the composer without leaving the current buffer.
---@param opts? { range?: { line1: integer, line2: integer }, mode?: "auto"|"snippet"|"reference", note?: string }
function M.add(opts)
	opts = opts or {}
	local ctx = context.capture(opts.range)
	exit_visual()
	local target = context.resolve_target(ctx)
	composer.stage_target(target, { mode = opts.mode, note = opts.note })
	vim.notify(
		string.format("brief.nvim: staged %s:%d-%d (%d total)", target.rel, target.start_line, target.end_line, composer.count()),
		vim.log.levels.INFO
	)
end

---Attach an inline review note to the current target and stage it without opening the composer.
---@param opts? { range?: { line1: integer, line2: integer }, note?: string, mode?: "auto"|"snippet"|"reference" }
function M.note(opts)
	opts = opts or {}
	local ctx = context.capture(opts.range)
	exit_visual()
	local target = context.resolve_target(ctx)

	if opts.note and vim.trim(opts.note) ~= "" then
		composer.stage_target(target, { mode = opts.mode, note = opts.note })
		vim.notify(
			string.format("brief.nvim: noted %s:%d-%d (%d total)", target.rel, target.start_line, target.end_line, composer.count()),
			vim.log.levels.INFO
		)
		return
	end

	async.run(function()
		local note_text = async.input({
			prompt = string.format("Brief note (%s:%d-%d): ", target.rel, target.start_line, target.end_line),
		})
		if not note_text or vim.trim(note_text) == "" then
			return
		end
		composer.stage_target(target, { mode = opts.mode, note = note_text })
		vim.notify(
			string.format("brief.nvim: noted %s:%d-%d (%d total)", target.rel, target.start_line, target.end_line, composer.count()),
			vim.log.levels.INFO
		)
	end)
end

---Stage diagnostics ("line" | "buf" | "workspace") and optionally open the composer.
---@param scope? "line"|"buf"|"workspace"
---@param opts? { open?: boolean }
function M.diagnostics(scope, opts)
	scope = scope or "line"
	opts = opts or {}
	local ctx = context.capture()
	local text, count = context.format_diagnostics(ctx, scope)
	if not text or count == 0 then
		vim.notify("brief.nvim: no diagnostics (" .. scope .. ")", vim.log.levels.INFO)
		return
	end
	composer.append_block(text)
	if opts.open ~= false then
		composer.open({ insert = true })
	else
		vim.notify(string.format("brief.nvim: staged %d diagnostic(s)", count), vim.log.levels.INFO)
	end
end

---Stage git context ("hunk" | "diff" | "staged") and optionally open the composer.
---@param mode? "hunk"|"diff"|"staged"
---@param opts? { open?: boolean }
function M.git(mode, opts)
	mode = mode or "hunk"
	opts = opts or {}
	local ctx = context.capture()
	async.run(function()
		local text = context.format_git(ctx, mode)
		if not text then
			vim.notify("brief.nvim: no git " .. mode .. " found", vim.log.levels.INFO)
			return
		end
		composer.append_block(text)
		if opts.open ~= false then
			composer.open({ insert = true })
		else
			vim.notify("brief.nvim: staged git " .. mode, vim.log.levels.INFO)
		end
	end)
end

---Stage the current quickfix list.
---@param opts? { open?: boolean }
function M.quickfix(opts)
	opts = opts or {}
	local ctx = context.capture()
	local text, count = context.format_quickfix(ctx.root)
	if not text or count == 0 then
		vim.notify("brief.nvim: quickfix list is empty", vim.log.levels.INFO)
		return
	end
	composer.append_block(text)
	if opts.open ~= false then
		composer.open({ insert = true })
	else
		vim.notify(string.format("brief.nvim: staged %d quickfix item(s)", count), vim.log.levels.INFO)
	end
end

---Stage the list of open buffer paths.
---@param opts? { open?: boolean }
function M.buffers(opts)
	opts = opts or {}
	local ctx = context.capture()
	local text, count = context.format_buffers(ctx.root)
	if not text or count == 0 then
		vim.notify("brief.nvim: no listed file buffers", vim.log.levels.INFO)
		return
	end
	composer.append_block(text)
	if opts.open ~= false then
		composer.open({ insert = true })
	else
		vim.notify(string.format("brief.nvim: staged %d open buffer(s)", count), vim.log.levels.INFO)
	end
end

---Open the composer window.
function M.open()
	composer.open({ insert = false })
end

---Toggle the composer window.
function M.toggle()
	composer.toggle()
end

---Clear the composer draft and all staged marks.
function M.clear()
	composer.clear()
	vim.notify("brief.nvim: cleared draft", vim.log.levels.INFO)
end

---Send the current composer contents immediately (without opening).
---@param opts? { submit?: boolean }
function M.submit(opts)
	composer.submit(opts)
end

---Apply a template (by name or interactive picker).
---@param name? string
function M.template(name)
	composer.apply_template(name)
end

---Open prompt history picker.
function M.history()
	composer.pick_history()
end

---Pin a target coding agent pane for this session.
function M.pin()
	async.run(function()
		transport.pin()
	end)
end

---Unpin the current target coding agent pane.
function M.unpin()
	transport.unpin()
end

---Statusline component string (empty when idle).
---@return string
function M.status()
	local count = composer.count()
	local pinned = transport.get_pinned()
	if count == 0 and not pinned then
		return ""
	end
	local parts = {}
	if count > 0 then
		table.insert(parts, "brief:" .. count)
	end
	if pinned then
		table.insert(parts, "@" .. (pinned.cmd or pinned.id))
	end
	return table.concat(parts, " ")
end

---Operator-pending helper: bind e.g. `vim.keymap.set("n", "gp", brief.operator("send"), { expr = true })`.
---@param action "send"|"add"|"note"
---@return fun(): string
function M.operator(action)
	return function()
		_G._brief_operator_cb = function()
			local s = vim.fn.line("'[")
			local e = vim.fn.line("']")
			local fn = M[action]
			if fn then
				fn({ range = { line1 = s, line2 = e } })
			end
		end
		vim.o.operatorfunc = "v:lua._brief_operator_cb"
		return "g@"
	end
end

local SUBCOMMANDS = {
	"open",
	"toggle",
	"send",
	"add",
	"note",
	"clear",
	"paste",
	"diag",
	"git",
	"qf",
	"buffers",
	"template",
	"history",
	"pin",
	"unpin",
}

---Dispatch `:Brief <subcommand> [arg]`.
---@param args table
function M._command(args)
	local fargs = args.fargs or {}
	local sub = fargs[1] or "toggle"
	local rest = table.concat(vim.list_slice(fargs, 2), " ")
	local range = (args.range and args.range > 0) and { line1 = args.line1, line2 = args.line2 } or nil

	if sub == "open" then
		M.open()
	elseif sub == "toggle" then
		M.toggle()
	elseif sub == "send" then
		M.send({ range = range })
	elseif sub == "add" then
		M.add({ range = range })
	elseif sub == "note" then
		M.note({ range = range, note = rest ~= "" and rest or nil })
	elseif sub == "clear" then
		M.clear()
	elseif sub == "paste" then
		M.submit({ submit = false })
	elseif sub == "diag" then
		M.diagnostics(fargs[2] or "line")
	elseif sub == "git" then
		M.git(fargs[2] or "hunk")
	elseif sub == "qf" then
		M.quickfix()
	elseif sub == "buffers" then
		M.buffers()
	elseif sub == "template" then
		M.template(fargs[2])
	elseif sub == "history" then
		M.history()
	elseif sub == "pin" then
		M.pin()
	elseif sub == "unpin" then
		M.unpin()
	else
		vim.notify("brief.nvim: unknown subcommand '" .. sub .. "'", vim.log.levels.WARN)
	end
end

---Tab-completion for `:Brief`.
function M._complete(arg_lead, cmd_line)
	local parts = vim.split(cmd_line, "%s+", { trimempty = true })
	if #parts <= 1 or (#parts == 2 and not cmd_line:match("%s$")) then
		return vim.tbl_filter(function(s)
			return vim.startswith(s, arg_lead)
		end, SUBCOMMANDS)
	end
	local sub = parts[2]
	local sub_opts = {
		diag = { "line", "buf", "workspace" },
		git = { "hunk", "diff", "staged" },
		template = vim.tbl_keys(config.options.templates or {}),
	}
	local list = sub_opts[sub]
	if list then
		table.sort(list)
		return vim.tbl_filter(function(s)
			return vim.startswith(s, arg_lead)
		end, list)
	end
	return {}
end

local function register_keymaps()
	local km = config.options.keymaps
	if km == false or type(km) ~= "table" then
		return
	end

	local function bind(mode, lhs, fn, desc)
		if lhs and lhs ~= false then
			vim.keymap.set(mode, lhs, fn, { silent = true, desc = "Brief: " .. desc })
		end
	end

	bind({ "n", "x" }, km.send, function()
		M.send()
	end, "Send code to agent")

	bind({ "n", "x" }, km.add, function()
		M.add()
	end, "Stage code into composer")

	bind({ "n", "x" }, km.note, function()
		M.note()
	end, "Stage code with inline note")

	bind("n", km.toggle, function()
		M.toggle()
	end, "Toggle composer")

	bind("n", km.clear, function()
		M.clear()
	end, "Clear staged draft")

	bind("n", km.diag_line, function()
		M.diagnostics("line")
	end, "Send line diagnostics")

	bind("n", km.diag_buf, function()
		M.diagnostics("buf")
	end, "Send buffer diagnostics")

	bind("n", km.git_hunk, function()
		M.git("hunk")
	end, "Stage git hunk")

	bind("n", km.quickfix, function()
		M.quickfix()
	end, "Stage quickfix list")

	bind("n", km.template, function()
		M.template()
	end, "Apply prompt template")

	bind("n", km.history, function()
		M.history()
	end, "Prompt history")

	bind("n", km.pin, function()
		M.pin()
	end, "Pin target agent")
end

---Configure brief.nvim.
---@param opts? table
function M.setup(opts)
	config.setup(opts)
	register_keymaps()
end

return M
