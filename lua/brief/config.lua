local M = {}

---@class brief.FormatConfig
---@field mode "auto"|"snippet"|"reference"
---@field auto_max_lines integer
---@field reference_format string

---@class brief.ComposerConfig
---@field position "botright"|"topleft"|"vertical"|"float"
---@field height integer
---@field width integer
---@field insert_on_open boolean
---@field clear_on_send boolean
---@field signs boolean
---@field virtual_text boolean
---@field sign_text string

---@class brief.Config
---@field backend "auto"|"rex"|"tmux"|"kitty"|"wezterm"|"ghostty"|"nvim_term"|"clipboard"
---@field agents string[]
---@field search_all_tabs boolean
---@field submit boolean
---@field focus_on_send boolean
---@field clipboard_fallback boolean
---@field target_kinds string[]
---@field history_limit integer
---@field format brief.FormatConfig
---@field composer brief.ComposerConfig
---@field templates table<string, string>
---@field keymaps table<string, string|false>|false

---@type brief.Config
M.defaults = {
	backend = "auto",
	agents = {
		"claude",
		"codex",
		"pi",
		"agy",
		"antigravity",
		"opencode",
		"opencode2",
		"kimi",
		"aider",
		"goose",
		"amp",
		"prime-agent",
	},
	search_all_tabs = true,
	submit = true,
	focus_on_send = false,
	clipboard_fallback = true,
	target_kinds = { "function", "method", "class", "impl_item", "struct_item" },
	history_limit = 50,
	format = {
		mode = "auto",
		auto_max_lines = 25,
		reference_format = "%s:%d-%d",
	},
	composer = {
		position = "botright",
		height = 16,
		width = 80,
		insert_on_open = true,
		clear_on_send = true,
		signs = true,
		virtual_text = true,
		sign_text = "┃",
	},
	templates = {
		review = "Review the following code for bugs, edge cases, and readability improvements:",
		explain = "Explain how the following code works and any subtle assumptions it makes:",
		fix = "Diagnose and fix the issue in the following code:",
		tests = "Write focused unit tests covering the main behavior and edge cases of:",
		refactor = "Refactor the following code for clarity without changing behavior:",
	},
	keymaps = {
		send = "<leader>pp",
		add = "<leader>pa",
		note = "<leader>pn",
		toggle = "<leader>po",
		clear = "<leader>px",
		diag_line = "<leader>dp",
		diag_buf = "<leader>dP",
		git_hunk = "<leader>pg",
		quickfix = "<leader>pq",
		template = "<leader>pt",
		history = "<leader>ph",
		pin = "<leader>pP",
	},
}

---@type brief.Config
M.options = vim.deepcopy(M.defaults)

---@param opts? table
---@return brief.Config
function M.setup(opts)
	M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
	if opts and opts.keymaps == false then
		M.options.keymaps = false
	end
	return M.options
end

return M
