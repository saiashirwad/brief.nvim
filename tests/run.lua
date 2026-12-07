-- Headless test suite for brief.nvim
-- Run with: nvim --headless -u NONE -c "set rtp+=." -l tests/run.lua

local passed = 0
local failed = 0

local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed = passed + 1
		io.write("  PASS  " .. name .. "\n")
	else
		failed = failed + 1
		io.write("  FAIL  " .. name .. "\n    " .. tostring(err) .. "\n")
	end
end

local function eq(actual, expected, msg)
	if not vim.deep_equal(actual, expected) then
		error(
			string.format(
				"%s\nexpected: %s\nactual:   %s",
				msg or "assertion failed",
				vim.inspect(expected),
				vim.inspect(actual)
			),
			2
		)
	end
end

local function truthy(val, msg)
	if not val then
		error(msg or "expected truthy value", 2)
	end
end

-- Ensure plugin/brief.lua is loaded
vim.cmd("runtime plugin/brief.lua")

local brief = require("brief")
local composer = require("brief.composer")
local config = require("brief.config")
local context = require("brief.context")
local transport = require("brief.transport")

io.write("Running brief.nvim tests...\n")

test("config.setup merges defaults and allows keymaps = false", function()
	brief.setup({
		backend = "clipboard",
		format = { auto_max_lines = 10 },
		keymaps = false,
	})
	eq(config.options.backend, "clipboard")
	eq(config.options.format.auto_max_lines, 10)
	eq(config.options.format.mode, "auto")
	eq(config.options.keymaps, false)
end)

test("context.format_target respects snippet, reference, and auto modes", function()
	local tmp = vim.fn.tempname() .. ".lua"
	local lines = {}
	for i = 1, 30 do
		lines[i] = "local x" .. i .. " = " .. i
	end
	vim.fn.writefile(lines, tmp)
	vim.cmd.edit(tmp)
	local buf = vim.api.nvim_get_current_buf()
	vim.bo[buf].filetype = "lua"
	vim.bo[buf].modified = false

	-- Short range (3 lines) in auto mode -> snippet
	local short = context.grab(buf, 1, 3)
	local out_short = context.format_target(short)
	truthy(out_short:find("```lua", 1, true), "expected fenced snippet for short selection")
	truthy(out_short:find("local x1 = 1", 1, true), "expected code content")

	-- Long range (20 lines > auto_max_lines=10) on clean buffer -> reference only
	local long = context.grab(buf, 1, 20)
	local out_long = context.format_target(long)
	truthy(not out_long:find("```", 1, true), "expected reference-only for long clean selection")
	truthy(out_long:find(":1-20", 1, true), "expected line range header")

	-- Explicit note formatting
	local out_note = context.format_target(long, { mode = "reference", note = "check bounds" })
	truthy(out_note:find("— check bounds", 1, true), "expected inline note in header")

	-- Modified buffer always inlines in auto mode
	vim.bo[buf].modified = true
	local long_mod = context.grab(buf, 1, 20)
	local out_mod = context.format_target(long_mod)
	truthy(out_mod:find("```lua", 1, true), "expected snippet for modified buffer")
	vim.bo[buf].modified = false
	vim.fn.delete(tmp)
end)

test("composer stacks multiple targets, sets extmarks, and clears cleanly", function()
	composer.clear()
	local tmp = vim.fn.tempname() .. ".lua"
	vim.fn.writefile({ "local a = 1", "local b = 2", "local c = 3", "local d = 4" }, tmp)
	vim.cmd.edit(tmp)
	local buf = vim.api.nvim_get_current_buf()
	vim.bo[buf].filetype = "lua"
	vim.bo[buf].modified = false

	brief.add({ range = { line1 = 1, line2 = 2 } })
	brief.note({ range = { line1 = 3, line2 = 4 }, note = "rename d" })

	eq(composer.count(), 2, "expected 2 staged items")
	eq(brief.status(), "brief:2", "expected statusline badge")

	local text = composer.get_text()
	truthy(text:find("local a = 1", 1, true), "first staged block present")
	truthy(text:find("— rename d", 1, true), "second staged block note present")

	local ns = vim.api.nvim_get_namespaces()["brief.staged"]
	local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})
	truthy(#marks > 0, "expected extmarks on source buffer")

	composer.clear()
	eq(composer.count(), 0, "expected 0 staged items after clear")
	eq(brief.status(), "", "expected empty status after clear")
	local marks_after = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})
	eq(#marks_after, 0, "expected extmarks cleared")
	vim.fn.delete(tmp)
end)

test("composer toggle_expand_at_cursor expands and collapses reference", function()
	composer.clear()
	local tmp = vim.fn.tempname() .. ".lua"
	vim.fn.writefile({ "local one = 1", "local two = 2", "local three = 3" }, tmp)
	vim.cmd.edit(tmp)
	local buf = vim.api.nvim_get_current_buf()
	vim.bo[buf].filetype = "lua"
	vim.bo[buf].modified = false

	brief.add({ range = { line1 = 1, line2 = 3 }, mode = "reference" })
	composer.open({ insert = false })

	-- Move cursor to the reference header line (line 3 because lines 1-2 are blank header)
	vim.api.nvim_win_set_cursor(0, { 3, 0 })
	composer.toggle_expand_at_cursor()
	local expanded = composer.get_text()
	truthy(expanded:find("```lua", 1, true), "expected expanded code block")
	truthy(expanded:find("local two = 2", 1, true), "expected expanded content")

	-- Collapse back
	composer.toggle_expand_at_cursor()
	local collapsed = composer.get_text()
	truthy(not collapsed:find("```", 1, true), "expected collapsed reference")
	composer.close()
	composer.clear()
	vim.fn.delete(tmp)
end)

test("context.extract_hunk_at_line selects the hunk containing cursor row", function()
	local diff = table.concat({
		"diff --git a/foo.lua b/foo.lua",
		"--- a/foo.lua",
		"+++ b/foo.lua",
		"@@ -1,3 +1,4 @@",
		" local a = 1",
		"+local b = 2",
		"@@ -20,2 +21,3 @@",
		" local y = 20",
		"+local z = 21",
	}, "\n")

	local h1 = context.extract_hunk_at_line(diff, 2)
	truthy(h1 and h1:find("+local b = 2", 1, true) and not h1:find("+local z = 21", 1, true), "expected first hunk")

	local h2 = context.extract_hunk_at_line(diff, 22)
	truthy(h2 and h2:find("+local z = 21", 1, true) and not h2:find("+local b = 2", 1, true), "expected second hunk")

	local none = context.extract_hunk_at_line(diff, 10)
	eq(none, nil, "expected nil outside hunks")
end)

test("diagnostics and quickfix formatting", function()
	local tmp = vim.fn.tempname() .. ".lua"
	vim.fn.writefile({ "local x = 1", "local y = 2" }, tmp)
	vim.cmd.edit(tmp)
	local buf = vim.api.nvim_get_current_buf()
	local d_ns = vim.api.nvim_create_namespace("brief.test.diag")
	vim.diagnostic.set(d_ns, buf, {
		{ lnum = 0, col = 0, message = "unused x", severity = vim.diagnostic.severity.WARN },
		{ lnum = 1, col = 0, message = "bad y", severity = vim.diagnostic.severity.ERROR },
	})

	vim.api.nvim_win_set_cursor(0, { 2, 0 })
	local ctx = context.capture()
	local line_text, line_count = context.format_diagnostics(ctx, "line")
	eq(line_count, 1)
	truthy(line_text and line_text:find("bad y", 1, true), "expected line diagnostic")

	local buf_text, buf_count = context.format_diagnostics(ctx, "buf")
	eq(buf_count, 2)
	truthy(buf_text and buf_text:find("unused x", 1, true), "expected all buffer diagnostics")

	vim.fn.setqflist({ { bufnr = buf, lnum = 1, text = "qf hit" } })
	local qf_text, qf_count = context.format_quickfix(ctx.root)
	eq(qf_count, 1)
	truthy(qf_text and qf_text:find("qf hit", 1, true), "expected quickfix entry")

	vim.diagnostic.reset(d_ns, buf)
	vim.fn.setqflist({})
	vim.fn.delete(tmp)
end)

test("templates, submit via clipboard backend, and history ring", function()
	composer.clear()
	brief.setup({ backend = "clipboard", keymaps = false })
	eq(transport.backend().name, "clipboard")

	composer.append_block("src/app.lua:1-5")
	brief.template("review")
	local text = composer.get_text()
	truthy(vim.startswith(text, "Review the following code"), "expected template prepended")

	composer.submit()
	-- Wait briefly for scheduled coroutine completion
	vim.wait(200, function()
		return #composer.get_history() > 0
	end)

	truthy(#composer.get_history() >= 1, "expected prompt saved in history")
	eq(composer.count(), 0, "expected draft cleared after send")
end)

test(":Brief command completion", function()
	local subs = brief._complete("t", "Brief t")
	truthy(vim.tbl_contains(subs, "toggle"), "expected toggle completion")
	truthy(vim.tbl_contains(subs, "template"), "expected template completion")

	local diag_subs = brief._complete("w", "Brief diag w")
	eq(diag_subs, { "workspace" })
end)

io.write(string.format("\nResults: %d passed, %d failed\n", passed, failed))
if failed > 0 then
	vim.cmd("cq 1")
end
