-- Select the previous command's output, up to the last starship prompt.
-- tmux: bind C-k  (prefix, then ctrl+k). Leaves copy mode with the region selected.
local function is_starship_glyph(line, i)
  local chunk = line:sub(i, i + 2)
  return chunk == "\226\157\175" or chunk == "\226\157\174" -- ❯ or ❮
end

-- Nearest prompt marker on a line. Starship's glyph is at column 1, or after
-- the spaces zsh uses to preserve a partial line (PROMPT_SP). A glyph inside
-- command output, such as "prompt-a ❯ echo", does not count.
local function last_prompt_marker(line)
  local best_at, best_col = nil, nil
  local i, col = 1, 1
  while i <= #line do
    local b = line:byte(i)
    local len = 1
    if b >= 0xF0 then len = 4
    elseif b >= 0xE0 then len = 3
    elseif b >= 0xC0 then len = 2
    end
    if i + len - 1 > #line then break end
    if len == 3 and is_starship_glyph(line, i) then
      local after = line:byte(i + 3)
      if after == nil or after == 32 or after == 9 then
        local before = line:sub(1, i - 1)
        if before == "" or before:match("^ *$") or before:match("  +$") then
          best_at = i
          best_col = col
        end
      end
    end
    col = col + 1
    i = i + len
  end
  return best_at, best_col
end

local function is_column0_prompt(line)
  local _, col = last_prompt_marker(line)
  return col == 1
end

local function is_blank_line(line)
  return line:match("^%s*$") ~= nil
end

local function rtrim_line(line)
  return (line:gsub("%s+$", ""))
end

local function display_width(line)
  local width, i, n = 0, 1, #line
  while i <= n do
    local b = line:byte(i)
    local len = 1
    if b >= 0xF0 then len = 4
    elseif b >= 0xE0 then len = 3
    elseif b >= 0xC0 then len = 2
    end
    if i + len - 1 > n then break end
    width = width + 1
    i = i + len
  end
  return width
end

local function split_screen_lines(text)
  text = (text or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
  local lines = {}
  if text == "" then return lines end
  local start = 1
  while true do
    local nl = text:find("\n", start, true)
    if not nl then
      lines[#lines + 1] = text:sub(start)
      break
    end
    lines[#lines + 1] = text:sub(start, nl - 1)
    start = nl + 1
    if start > #text then break end
  end
  while #lines > 0 and is_blank_line(lines[#lines]) do
    table.remove(lines)
  end
  return lines
end

local function command_on_prompt(line, marker_at)
  local rest = line:sub(marker_at + 3):gsub("^%s+", "")
  rest = rest:gsub("%s+%d%d:%d%d:%d%d%s*$", "")
  return rtrim_line(rest)
end

-- True when the command text reaches the right edge, so the next screen row
-- is a wrap of that command rather than its output. Clock padding does not count.
local function command_reaches_edge(line, marker_at, marker_col, cols)
  local after = line:sub(marker_at):gsub("%s+%d%d:%d%d:%d%d%s*$", "")
  return marker_col + display_width(rtrim_line(after)) - 1 >= cols
end

local function prompt_screen_end(lines, row, cursor, cols, marker_at, marker_col)
  local last = row
  if not command_reaches_edge(lines[row], marker_at, marker_col, cols) then
    return row
  end
  while last < cursor and display_width(lines[last]) >= cols do
    local nxt = lines[last + 1]
    if nxt == nil or is_column0_prompt(nxt) then break end
    last = last + 1
  end
  return last
end

rex.action{
  name = "copy_last_command",
  title = "Select Last Command Output",
  description = "Select the output of the last command, from the previous starship prompt to the current one.",
  category = "Pane",
  keywords = "copy mode starship prompt last command output yank tmux",
  run = function(ctx, args)
    if not ctx.block_id then
      error("no focused pane", 0)
    end

    local base = { session_id = ctx.session_id, block_id = ctx.block_id }
    local modes = rex.call("com.superlogical.terminal.modes", base)
    if modes and modes.screen == "alternate" then
      error("last-command select works in the shell, not in a full-screen program", 0)
    end

    local formatted, err = rex.call("com.superlogical.terminal.format", {
      session_id = ctx.session_id,
      block_id = ctx.block_id,
      args = { format = "text", trim = false, unwrap = false },
    })
    if err ~= nil then error(err, 0) end

    local size = rex.call("com.superlogical.terminal.size", base) or {}
    local cols = size.columns or 80
    local lines = split_screen_lines(formatted.content)
    if #lines == 0 then error("nothing to select", 0) end

    -- At a prompt the cursor is on the last non-blank screen row.
    local cursor = #lines
    local output_end = cursor
    if is_column0_prompt(lines[cursor]) then
      local i = cursor - 1
      while i >= 1 and not is_blank_line(lines[i]) and not last_prompt_marker(lines[i]) do
        i = i - 1
      end
      if i >= 1 and (is_blank_line(lines[i]) or last_prompt_marker(lines[i])) then
        output_end = i - 1
      else
        output_end = i
      end
    end

    local prev, marker_at, marker_col
    local i = output_end
    while i >= 1 do
      local at, col = last_prompt_marker(lines[i])
      if at and i < cursor then
        prev, marker_at, marker_col = i, at, col
        break
      end
      i = i - 1
    end
    if not prev then error("no previous starship prompt", 0) end

    local prompt_end = prompt_screen_end(
      lines, prev, cursor, cols, marker_at, marker_col)
    local start_line = prompt_end + 1
    local end_line = output_end
    while end_line >= start_line and is_blank_line(lines[end_line]) do
      end_line = end_line - 1
    end

    local start_col, end_col, down
    if end_line < start_line then
      local cmd = command_on_prompt(lines[prev], marker_at)
      if cmd == "" then error("nothing to select", 0) end
      start_line = prev
      end_line = prompt_end
      start_col = marker_col + 2 -- column after the glyph and its space
      if end_line == prev then
        end_col = start_col + display_width(cmd) - 1
      else
        end_col = math.max(1, display_width(rtrim_line(lines[end_line])))
      end
      down = end_line - start_line
    else
      start_col = 1
      end_col = math.max(1, display_width(rtrim_line(lines[end_line])))
      down = end_line - start_line
    end

    local up = cursor - start_line
    if up < 0 then error("nothing to select", 0) end

    -- Don't line_start before moving. On a starship prompt that follows a
    -- partial line, that jumps to the start of the soft-wrapped physical line.
    rex.client.queue("pane.copy_mode.enter")
    if up > 0 then
      rex.client.queue("pane.copy_mode.move", { to = "up", count = up })
    end
    rex.client.queue("pane.copy_mode.move", { to = "line_start" })
    if start_col > 1 then
      rex.client.queue("pane.copy_mode.move", { to = "right", count = start_col - 1 })
    end
    rex.client.queue("pane.copy_mode.select", { mode = "char" })
    if down > 0 then
      rex.client.queue("pane.copy_mode.move", { to = "down", count = down })
    end
    local right = end_col - start_col
    if down > 0 then
      -- down keeps the start column; the end line is measured from column 1
      right = end_col - 1
    end
    if right > 0 then
      rex.client.queue("pane.copy_mode.move", { to = "right", count = right })
    end
  end,
}

rex.bind("ctrl+space>ctrl+k", "copy_last_command")  -- tmux: prefix C-k
