-- session rename shortcut
-- Seems to be a good example for other use cases as well
rex.action{
  name = "rename_session",
  title = "Rename rex session with custom UI",
  run = function(ctx, args)
    local name, why = rex.ui.input{
      title = "Session name",
      confirm = "Rename",
    }
    if name == nil then return end
    rex.session.set_label{
      session_id = ctx.session_id,
      label = name,
    }
  end,
}
rex.bind("cmd+r", "rename_session")
