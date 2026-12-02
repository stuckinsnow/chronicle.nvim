if vim.g.loaded_chronicle_nvim then
  return
end
vim.g.loaded_chronicle_nvim = 1

vim.api.nvim_create_user_command("Chronicle", function()
  require("chronicle").toggle()
end, { desc = "Toggle Chronicle undo history" })

vim.api.nvim_create_user_command("ChronicleToggle", function()
  require("chronicle").toggle()
end, { desc = "Toggle Chronicle undo history" })

vim.api.nvim_create_user_command("ChronicleOpen", function()
  require("chronicle").open()
end, { desc = "Open Chronicle undo history" })

vim.api.nvim_create_user_command("ChronicleClose", function()
  require("chronicle").close()
end, { desc = "Close Chronicle undo history" })
