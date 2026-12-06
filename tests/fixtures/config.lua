-- test fixture: overrides, a removed agent, an added agent
return {
  projects_dir = "/tmp",
  agents = {
    opencode = false,
    aider = { title = "Aider", label = "aider", cmd = { "aider" } },
  },
  swarms = { grid = { workers = 6 } },
  settings = { ["guardian.ports"] = false, ["nope.x"] = true },
}
