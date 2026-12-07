-- Transport layer: backend detection, target discovery, pinning, and delivery.

local async = require("brief.async")
local config = require("brief.config")

local M = {}

local AUTO_ORDER = {
	"rex",
	"tmux",
	"kitty",
	"wezterm",
	"ghostty",
	"nvim_term",
	"clipboard",
}

---@type table?
local pinned_target = nil

---@param name string
---@return table?
function M.load_backend(name)
	local ok, mod = pcall(require, "brief.backends." .. name)
	if ok then
		return mod
	end
	return nil
end

---Detect the active backend according to config.options.backend.
---@return table
function M.backend()
	local choice = config.options.backend
	if choice and choice ~= "auto" then
		local mod = M.load_backend(choice)
		if mod then
			return mod
		end
		error("unknown backend: " .. tostring(choice), 0)
	end

	for _, name in ipairs(AUTO_ORDER) do
		local mod = M.load_backend(name)
		if mod and mod.available() then
			return mod
		end
	end
	return require("brief.backends.clipboard")
end

---Format a discovered terminal for vim.ui.select.
---@param t table
---@return string
function M.format_term(t)
	local label = t.cmd ~= "" and t.cmd or (t.title ~= "" and t.title or tostring(t.id))
	local cwd = t.cwd and t.cwd ~= "" and vim.fn.fnamemodify(t.cwd, ":~") or nil
	if cwd then
		return string.format("%s (%s) [%s]", label, cwd, t.backend or "term")
	end
	return string.format("%s [%s]", label, t.backend or "term")
end

---Return the currently pinned target, if any.
---@return table?
function M.get_pinned()
	return pinned_target
end

---Unpin the current target.
function M.unpin()
	pinned_target = nil
	vim.notify("brief.nvim: unpinned target agent", vim.log.levels.INFO)
end

---Discover candidate agent terminals (current tab first, then all tabs if configured).
---@async
---@param opts? { all?: boolean }
---@return table[], table
function M.discover(opts)
	opts = opts or {}
	local be = M.backend()
	local filter = { tab = opts.all and nil or "here", cmd_any = config.options.agents }
	local ok, hits = pcall(be.find, filter)
	hits = ok and hits or {}

	if #hits == 0 and not opts.all and config.options.search_all_tabs then
		local ok2, all_hits = pcall(be.find, { cmd_any = config.options.agents })
		hits = ok2 and all_hits or {}
	end
	return hits, be
end

---Interactively pick and pin a target agent pane for this Neovim session.
---@async
---@return table?
function M.pin()
	local hits, be = M.discover({ all = true })
	if #hits == 0 then
		-- Fallback: list any terminal panes even if cmd isn't in agents list
		local ok, any_hits = pcall(be.find, {})
		hits = ok and any_hits or {}
	end
	if #hits == 0 then
		vim.notify("brief.nvim: no terminal panes found via " .. be.name, vim.log.levels.WARN)
		return nil
	end
	local choice = async.select(hits, {
		prompt = "Pin target agent (" .. be.name .. "):",
		format_item = M.format_term,
	})
	if choice then
		pinned_target = choice
		vim.notify("brief.nvim: pinned " .. M.format_term(choice), vim.log.levels.INFO)
	end
	return choice
end

---Resolve the target terminal (pinned -> single match -> picker -> clipboard fallback).
---@async
---@return table?, table?
local function resolve_target()
	local be = M.backend()

	if pinned_target and pinned_target.backend == be.name then
		return pinned_target, be
	end

	local hits
	hits, be = M.discover()

	if #hits == 1 then
		return hits[1], be
	end

	if #hits > 1 then
		local choice = async.select(hits, {
			prompt = "Send brief to:",
			format_item = M.format_term,
		})
		return choice, be
	end

	-- Also check built-in nvim :terminal buffers if outer backend found nothing
	if be.name ~= "nvim_term" then
		local nvim_be = require("brief.backends.nvim_term")
		if nvim_be.available() then
			local term_hits = nvim_be.find({ cmd_any = config.options.agents })
			if #term_hits == 1 then
				return term_hits[1], nvim_be
			elseif #term_hits > 1 then
				local choice = async.select(term_hits, {
					prompt = "Send brief to (:terminal):",
					format_item = M.format_term,
				})
				return choice, nvim_be
			end
		end
	end

	if config.options.clipboard_fallback then
		local clip = require("brief.backends.clipboard")
		return clip.find()[1], clip
	end

	vim.notify(
		string.format("brief.nvim: no coding agent found (%s)", be.name),
		vim.log.levels.WARN
	)
	return nil, nil
end

---Deliver text to the resolved coding agent.
---@async
---@param text string
---@param opts? { submit?: boolean }
---@return boolean
function M.deliver(text, opts)
	opts = opts or {}
	local target, be = resolve_target()
	if not target or not be then
		return false
	end

	local should_submit = opts.submit
	if should_submit == nil then
		should_submit = config.options.submit
	end

	if should_submit then
		be.send(target, text)
	else
		be.paste(target, text)
	end

	if config.options.focus_on_send and be.focus then
		be.focus(target)
	end

	if be.name ~= "clipboard" then
		vim.notify(
			string.format("brief.nvim: %s to %s", should_submit and "sent" or "pasted", M.format_term(target)),
			vim.log.levels.INFO
		)
	end
	return true
end

return M
