---@class Flash.Prompt
---@field win? number
---@field buf? number
---@field prompt string
local M = {}

local ns = vim.api.nvim_create_namespace("flash_prompt")

function M.visible()
  return M.win and vim.api.nvim_win_is_valid(M.win) and vim.api.nvim_win_get_buf(M.win) == M.buf
end

function M.show(opts)
  if M.visible() then
    return
  end
  M.hide()
  require("flash.highlight")

  M.buf = vim.api.nvim_create_buf(false, true)
  vim.bo[M.buf].buftype = "nofile"
  vim.bo[M.buf].bufhidden = "wipe"
  vim.bo[M.buf].filetype = "flash_prompt"

  -- Resolve relative sizes against the current screen each time the prompt opens.
  local config = vim.deepcopy(opts.win_config)

  if config.width <= 1 then
    config.width = math.max(1, math.floor(config.width * vim.go.columns))
  end

  if config.row < 0 then
    config.row = vim.go.lines + config.row
  end

  if config.col < 0 then
    config.col = vim.go.columns + config.col
  end

  config = vim.tbl_extend("force", config, {
    style = "minimal",
    focusable = false,
    noautocmd = true,
  })

  M.win = vim.api.nvim_open_win(M.buf, false, config)
  vim.wo[M.win].winhighlight = "Normal:FlashPrompt"
end

function M.hide()
  M.prompt = ""

  local win, buf = M.win, M.buf
  local visible = M.visible()
  M.win, M.buf = nil, nil
  if visible then
    vim.api.nvim_win_close(win, true)
  end
  if buf and vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_delete(buf, { force = true })
  end
end

---@param pattern string
---@param opts table
function M.set(pattern, opts)
  if opts.enabled then
    M.show(opts)
  end
  local text = vim.list_extend({}, opts.prefix)
  text[#text + 1] = { pattern }

  -- Statuslines can read flash.prompt() even when the float is disabled.
  local chunks = {}
  for i, item in ipairs(text) do
    chunks[i] = item[1]
  end
  M.prompt = table.concat(chunks)
  if not opts.enabled then
    return
  end

  vim.api.nvim_buf_set_lines(M.buf, 0, -1, false, { M.prompt })
  vim.api.nvim_buf_clear_namespace(M.buf, ns, 0, -1)
  local col = 0
  for _, item in ipairs(text) do
    local width = #item[1]
    if item[2] then
      vim.api.nvim_buf_set_extmark(M.buf, ns, 0, col, {
        hl_group = item[2],
        end_col = col + width,
      })
    end
    col = col + width
  end
end

return M
