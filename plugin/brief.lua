if vim.g.loaded_brief_nvim then
	return
end
vim.g.loaded_brief_nvim = true

vim.api.nvim_create_user_command("Brief", function(args)
	require("brief")._command(args)
end, {
	nargs = "*",
	range = true,
	complete = function(arg_lead, cmd_line)
		return require("brief")._complete(arg_lead, cmd_line)
	end,
	desc = "Compose and send code-grounded prompts to CLI coding agents",
})
