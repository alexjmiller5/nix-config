rex.set("resume.defaults", false)
rex.set("resume.trust.codex", {
  command = { "codex", "resume", rex.match.uuid },
  detect = true,
})
