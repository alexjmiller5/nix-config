rex.set("resume.defaults", false)
rex.set("resume.trust.codex", {
  command = { "codex", "resume", rex.match.uuid },
  flags = { ["--no-daemon"] = "keep", ["--remote"] = "keep" },
  detect = true,
})
rex.set("resume.trust.claude", {
  command = { "claude", "--resume", rex.match.uuid },
  flags = {
    ["--dangerously-skip-permissions"] = "keep",
    ["--model"] = "keep",
    ["--permission-mode"] = "keep",
  },
})
