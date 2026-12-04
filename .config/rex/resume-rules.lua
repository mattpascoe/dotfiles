-- Resume rules: what Rex restarts in a pane when the server restarts.
-- Docs: https://www.superlogical.com/rex/docs/customize/resume-rules
-- Check with `rex config check`. Debug a pane with:
--   rex block call -b "$REX_BLOCK" program_resume_records

-- ssh never reports itself, so detect it from the foreground process.
-- Matches `ssh <host>` plus only the flags listed here, e.g. `ssh -A -p 2200 -o ForwardX11=yes nas`.
-- Flag values must be a separate argument: `-p 2200` works, `-p2200` does not.
-- A remote command (`ssh nas ls`) or any other flag (`-v`) is not resumed.
rex.set("resume.trust.ssh", {
  command = { "ssh", rex.match.any },
  flags = {
    ["-A"] = "keep",
    ["-p"] = { "keep", values = 1 },
    ["-o"] = { "keep", values = 1 },
  },
  detect = true,
})
