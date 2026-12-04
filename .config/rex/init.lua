-- Session picker on cmd+j (Rex default is cmd+k)
rex.unbind("cmd+k")
rex.bind("ctrl+space>s>s", "session.switch")

-- Double prefix enters copy mode, matching tmux `bind C-space copy-mode`.
-- This used to send ctrl+space through to the focused program.
rex.bind("ctrl+space>ctrl+space", "pane.copy_mode.enter")

-- tmux (~/.config/tmux/tmux.conf)
rex.bind("ctrl+space>shift+r", "client.config.reload")
rex.bind("ctrl+space>c", "client.tab.new")
rex.bind("ctrl+space>r", "client.tab.rename")
rex.bind("ctrl+space>n", "client.tab.next")
rex.bind("ctrl+space>p", "client.tab.previous")
rex.bind("ctrl+space>shift+;", "client.palette.toggle")  -- mod+: command palette

-- tmux: bind C-l last-window. Navigate Back keeps walking history, so alternate
-- Back and Forward to toggle with the pane just left. If focus changes another
-- way before the next press, the next press goes back instead of forward.
local last_toggle = { away = false, origin = nil }

rex.action{
  name = "last_window",
  title = "Last Window",
  description = "Toggle with the pane you just left.",
  category = "Pane",
  keywords = "last window tab previous toggle tmux",
  run = function(ctx)
    local here = ctx.block_id
    if last_toggle.away and here and here ~= last_toggle.origin then
      rex.client.queue("client.navigate.forward")
      last_toggle.away = false
      last_toggle.origin = nil
    else
      rex.client.queue("client.navigate.back")
      last_toggle.away = true
      last_toggle.origin = here
    end
  end,
}

rex.bind("ctrl+space>l", "last_window")  -- tmux: prefix C-l

-- Floating tool panes (tmux-style popups)
-- bounds: x, y, w, h as window fractions; y=0 pins to top
local popup_bounds = { 0.02, 0, 0.96, 0.95 }

-- cwd of the focused pane (OSC 7 pwd, else process cwd / ancestors)
local function path_from_pwd_url(p)
  if not p or p == "" then return nil end
  if p:sub(1, 7) == "file://" then
    p = p:sub(8)
    if p:sub(1, 1) ~= "/" then
      local slash = p:find("/")
      if slash then p = p:sub(slash) end
    end
    p = p:gsub("%%(%x%x)", function(h)
      return string.char(tonumber(h, 16))
    end)
  end
  if p == "" then return nil end
  return p
end

local function focused_cwd(ctx)
  local args = {}
  if ctx then
    if ctx.session_id then args.session_id = ctx.session_id end
    if ctx.block_id then args.block_id = ctx.block_id end
  end

  -- session_id + block_id at top level (not nested method args)
  local pwd_info = rex.call("com.superlogical.terminal.pwd", args)
  if pwd_info then
    local p = path_from_pwd_url(pwd_info.pwd)
    if p then return p end
  end

  local proc = rex.call("com.superlogical.terminal.process", args)
  if not proc then return nil end

  local function from(procinfo)
    if procinfo and procinfo.cwd and procinfo.cwd ~= "" then
      return procinfo.cwd
    end
  end

  local cwd = from(proc.foreground) or from(proc.child)
  if cwd then return cwd end
  -- macOS: shell is often under login in ancestors
  if proc.ancestors then
    for i = 1, #proc.ancestors do
      cwd = from(proc.ancestors[i])
      if cwd then return cwd end
    end
  end
  return nil
end

-- Rex keeps floating terminals open after the command exits ("exited" screen).
-- Watch the block in the background and close the layer when the child finishes.
local rex_bin =
  "/Users/mpascoe/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
local rex_sock = "unix:///Users/mpascoe/Library/Application%20Support/rex/server.sock"

local function close_layer_when_done(session_id, layer_id, block_id)
  -- wait for the terminal child, then drop the floating layer
  local payload = string.format(
    '{"session_id":%s,"layer_id":%s}',
    string.format("%q", session_id),
    string.format("%q", layer_id)
  )
  local script = table.concat({
    string.format("%q", rex_bin),
    "-S", string.format("%q", rex_sock),
    "-s", string.format("%q", session_id),
    "wait", string.format("%q", block_id),
    ">/dev/null 2>&1;",
    string.format("%q", rex_bin),
    "-S", string.format("%q", rex_sock),
    "api", "call", "session.close_layer",
    string.format("%q", payload),
    ">/dev/null 2>&1",
  }, " ")
  rex.exec.start({ "/bin/sh", "-c", script }, { detach = true })
end

-- One floating pane per label. A second press focuses that pane instead of opening another.
local function find_popups(sid, label)
  local view = rex.session.view{ session_id = sid }
  local found = {}
  if not view then return found end
  for _, w in ipairs(view.windows or {}) do
    for _, L in ipairs(w.layers or {}) do
      for _, b in ipairs(L.blocks or {}) do
        if b.label == label then
          found[#found + 1] = {
            window_id = w.window_id,
            layer_id  = L.layer_id,
            block_id  = b.block_id,
            kind      = L.kind,
            state     = L.state,
          }
        end
      end
    end
  end
  return found
end

local function popup_still_running(sid, block_id)
  local proc = rex.call("com.superlogical.terminal.process", {
    session_id = sid,
    block_id   = block_id,
  })
  if not proc then return true end
  return proc.last_exit == nil
end

local function focus_popup(sid, found)
  if found.kind == "floating" and found.state == "minimized" then
    local _, err = rex.session.set_layer_state{
      session_id = sid,
      layer_id   = found.layer_id,
      state      = "normal",
      focus      = true,
    }
    if err ~= nil then error(err, 0) end
    return
  end
  if found.layer_id and found.kind == "floating" then
    rex.session.raise_layer{
      session_id = sid,
      layer_id   = found.layer_id,
    }
  end
  local _, err = rex.session.focus_block{
    session_id = sid,
    block_id   = found.block_id,
  }
  if err ~= nil then error(err, 0) end
end

local function open_popup(ctx, command, label)
  local sid = ctx and ctx.session_id
  local existing = find_popups(sid, label)
  local keep = nil
  for _, found in ipairs(existing) do
    if popup_still_running(sid, found.block_id) then
      if not keep then
        keep = found
      elseif found.layer_id then
        rex.session.close_layer{ session_id = sid, layer_id = found.layer_id }
      end
    elseif found.layer_id then
      rex.session.close_layer{ session_id = sid, layer_id = found.layer_id }
    end
  end
  if keep then
    focus_popup(sid, keep)
    return keep
  end

  local options = {
    command = command,
    shell   = "none",
  }
  local cwd = focused_cwd(ctx)
  if cwd then options.cwd = cwd end

  local layer, err = rex.session.new_layer{
    bounds = popup_bounds,
    focus  = true,
    layout = rex.layout.block{
      flavor  = "com.superlogical.terminal.shell",
      label   = label,
      options = options,
    },
  }
  if err ~= nil then error(err, 0) end

  local block_id = layer.block_ids and layer.block_ids[1]
  local session_id = sid or layer.session_id
  if layer.layer_id and block_id and session_id then
    close_layer_when_done(session_id, layer.layer_id, block_id)
  end
  return layer
end

local function def_popup(name, title, command)
  rex.action{
    name  = name,
    title = title,
    run   = function(ctx, args)
      open_popup(ctx, command, "popup-" .. name)
    end,
  }
end

-- Keys match the old tmux popup binds where possible
def_popup("btop",       "btop",       { "/opt/homebrew/bin/btop" })
def_popup("lazygit",    "LazyGit",    { "/opt/homebrew/bin/lazygit" })
def_popup("lazydocker", "LazyDocker", { "/opt/homebrew/bin/lazydocker" })
def_popup("aven",       "aven",       { "/opt/homebrew/bin/aven" })
def_popup("popup_shell","Popup Shell",{ "/bin/zsh" })

-- aichat: long-running pane (tmux Popup-aichat style). First mod+a creates it;
-- later presses toggle show/hide. The float follows the active tab/window.
local AICHAT_LABEL = "aichat-popup"
local AICHAT_WINDOW_LABEL = "aichat"
-- Prior tab titles, restored when aichat is hidden (keyed by window_id)
local aichat_saved_window_labels = {}
local aichat_command = {
  "/usr/bin/env",
  "XDG_CONFIG_HOME=/Users/mpascoe/.config",
  "AICHAT_CONFIG_DIR=/Users/mpascoe/.config/aichat",
  "/opt/homebrew/bin/aichat", "--session", "pop", "-r", "popup",
}

local function window_label(view, window_id)
  for _, w in ipairs((view and view.windows) or {}) do
    if w.window_id == window_id then
      return w.label
    end
  end
  return nil
end

local function set_window_label(sid, window_id, label)
  local _, err = rex.session.set_window_label{
    session_id = sid,
    window_id  = window_id,
    label      = label or "",
  }
  if err ~= nil then error(err, 0) end
end

-- While aichat is shown, the host tab is named "aichat"; previous name is restored on hide.
local function mark_window_aichat(sid, view, window_id)
  if not window_id then return end
  local current = window_label(view, window_id)
  if current ~= AICHAT_WINDOW_LABEL and aichat_saved_window_labels[window_id] == nil then
    aichat_saved_window_labels[window_id] = current or ""
  end
  if current ~= AICHAT_WINDOW_LABEL then
    set_window_label(sid, window_id, AICHAT_WINDOW_LABEL)
  end
end

local function restore_window_label(sid, window_id)
  if not window_id then return end
  local prev = aichat_saved_window_labels[window_id]
  aichat_saved_window_labels[window_id] = nil
  if prev == nil then return end
  -- empty string → Rex default (Window <id-suffix>)
  set_window_label(sid, window_id, prev)
end

local function find_aichat_layer(view)
  if not view or not view.windows then return nil end
  for _, w in ipairs(view.windows) do
    for _, L in ipairs(w.layers or {}) do
      for _, b in ipairs(L.blocks or {}) do
        if b.label == AICHAT_LABEL then
          return {
            window_id = w.window_id,
            layer_id  = L.layer_id,
            block_id  = b.block_id,
            kind      = L.kind,
            -- omitted when normal; "minimized" when stashed (legacy)
            state     = L.state,
          }
        end
      end
    end
  end
  return nil
end

-- Also find aichat when hidden via detach (no capsule bubble)
local function find_aichat(sid, view)
  local placed = find_aichat_layer(view)
  if placed then return placed end
  local listed = rex.session.list_blocks{ session_id = sid }
  if listed and listed.blocks then
    for _, b in ipairs(listed.blocks) do
      if b.label == AICHAT_LABEL then
        return {
          block_id   = b.block_id,
          kind       = "detached",
          placement  = b.placement,
          window_id  = b.window_id,
        }
      end
    end
  end
  return nil
end

-- A tiled pane on the active window to park beside when rehosting the float
local function active_anchor(view, aichat_block_id)
  local aw = view.active_window_id
  for _, w in ipairs(view.windows or {}) do
    if w.window_id == aw then
      if w.focused_block_id and w.focused_block_id ~= aichat_block_id then
        return w.focused_block_id
      end
      for _, L in ipairs(w.layers or {}) do
        if L.kind == "tiled" then
          for _, b in ipairs(L.blocks or {}) do
            if b.block_id ~= aichat_block_id then
              return b.block_id
            end
          end
        end
      end
    end
  end
  return nil
end

-- Place the existing aichat block onto the active window as a float
local function show_aichat_on_active_window(sid, found, view)
  local anchor = active_anchor(view, found.block_id)
  if not anchor then
    error("no pane on this tab to attach aichat to", 0)
  end

  -- Leaving another tab: restore that tab's previous title
  if found.window_id and found.window_id ~= view.active_window_id then
    restore_window_label(sid, found.window_id)
  end

  local _, err = rex.session.move_block{
    session_id      = sid,
    block_id        = found.block_id,
    anchor_block_id = anchor,
  }
  if err ~= nil then error(err, 0) end
  local layer, err2 = rex.session.float_block{
    session_id = sid,
    block_id   = found.block_id,
    bounds     = popup_bounds,
  }
  if err2 ~= nil then error(err2, 0) end
  local _, err3 = rex.session.focus_block{
    session_id = sid,
    block_id   = found.block_id,
  }
  if err3 ~= nil then error(err3, 0) end

  -- Fresh view: host tab is now active_window after focus_block
  local view2 = rex.session.view{ session_id = sid }
  local host = (view2 and view2.active_window_id) or view.active_window_id
  mark_window_aichat(sid, view2 or view, host)
  return layer
end

rex.action{
  name  = "aichat",
  title = "AI Chat",
  run   = function(ctx, args)
    local sid = ctx.session_id
    local view = rex.session.view{ session_id = sid }
    local found = find_aichat(sid, view)
    local active = view and view.active_window_id

    if found then
      local here = found.window_id and found.window_id == active
      local visible_here = here
        and found.kind == "floating"
        and found.state ~= "minimized"

      -- Visible float on this tab → hide with detach (no corner capsule)
      if visible_here then
        local host = found.window_id
        local _, err = rex.session.detach_block{
          session_id = sid,
          block_id   = found.block_id,
        }
        if err ~= nil then error(err, 0) end
        restore_window_label(sid, host)
        return
      end

      -- Detached, minimized, or on another tab → show on this tab
      show_aichat_on_active_window(sid, found, view)
      return
    end

    -- First time (or pane was closed): create a persistent floating aichat here
    local options = {
      command = aichat_command,
      shell   = "none",
    }
    local cwd = focused_cwd(ctx)
    if cwd then options.cwd = cwd end

    local layer, err = rex.session.new_layer{
      bounds = popup_bounds,
      focus  = true,
      layout = rex.layout.block{
        flavor  = "com.superlogical.terminal.shell",
        label   = AICHAT_LABEL,
        options = options,
      },
    }
    if err ~= nil then error(err, 0) end
    mark_window_aichat(sid, view, active)
    -- stays alive while detached / moved; no auto-close watcher
  end,
}

rex.bind("ctrl+space>b", "btop")
rex.bind("ctrl+space>ctrl+d", "lazydocker")  -- tmux: prefix C-d
rex.bind("ctrl+space>t", "aven")
rex.bind("ctrl+space>a", "aichat")
rex.bind("ctrl+space>shift+s", "popup_shell")  -- tmux: prefix S

-- goto-group (tmux -Tgoto-group): mod+g then a key
-- Find session by label, create if missing, then session.select
local function find_session_id(label)
  local list = rex.call("session.list", {})
  for _, s in ipairs((list and list.sessions) or {}) do
    if s.label == label then
      return s.session_id
    end
  end
  return nil
end

local function goto_session(label, create_opts)
  local id = find_session_id(label)
  if not id then
    local args = { label = label }
    if create_opts and create_opts.initial_windows then
      args.initial_windows = create_opts.initial_windows
    else
      args.initial_windows = {{
        layout = rex.layout.block{
          flavor = "com.superlogical.terminal.shell",
        },
      }}
    end
    -- session.create is a server method; use rex.call (rex.session.create is nil here)
    local created, err = rex.call("session.create", args)
    if err ~= nil then error(err, 0) end
    if not created or not created.session_id then
      error("session.create did not return a session_id", 0)
    end
    id = created.session_id
  end
  rex.client.queue("session.select", { session_id = id })
end

local function def_goto_session(name, title, label, create_opts)
  rex.action{
    name  = name,
    title = title,
    run   = function(ctx, args)
      goto_session(label, create_opts)
    end,
  }
end

def_goto_session("goto_home",   "Go to Home",   "Home")
def_goto_session("goto_remote", "Go to Remote", "Remote")
def_goto_session("goto_aven",   "Go to Aven",   "Aven", {
  initial_windows = {{
    window_label = "aven",
    layout = rex.layout.block{
      flavor  = "com.superlogical.terminal.shell",
      options = {
        command = { "/opt/homebrew/bin/aven" },
        shell   = "none",
      },
    },
  }},
})
def_goto_session("goto_wiki",   "Go to Wiki",   "Wiki", {
  initial_windows = {{
    window_label = "Editor",
    layout = rex.layout.block{
      flavor  = "com.superlogical.terminal.shell",
      options = {
        command = { "/opt/homebrew/bin/nvim", "/Users/mpascoe/data/SYNC/zk/index.md" },
        shell   = "none",
        cwd     = "/Users/mpascoe/data/SYNC/zk",
      },
    },
  }},
})

rex.mode("goto", { exclusive = true })
rex.bind("ctrl+space>g", "client.mode.enter", { name = "goto", once = true })
rex.bind("goto/escape", "client.mode.exit")
rex.bind("goto/h", "goto_home")
rex.bind("goto/r", "goto_remote")
rex.bind("goto/w", "goto_wiki")
rex.bind("goto/g", "lazygit")  -- same as old goto-group g

require("resume-rules")
require("plugins.select-last")
-- require("plugins.session-rename")

-- Ghostty (~/.config/ghostty/config)
rex.bind("cmd+c", "pane.copy")
rex.bind("cmd+v", "pane.paste")
