-- Strip indentation from multiline fixtures and start each motion in Normal mode.
return function(text, pos)
  if vim.fn.mode() == "v" then
    vim.cmd("normal! v")
  end
  local lines = vim.tbl_map(vim.trim, vim.split(vim.trim(text), "\n"))
  vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  vim.api.nvim_win_set_cursor(0, pos or { 1, 0 })
end
