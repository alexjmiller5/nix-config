# What the folders that only exist on these Macs are, for the `hogs` disk CLI.
# It already knows the folders any Mac has. First match wins.
{
  programs.hogs = {
    enable = true;
    settings.rules = [
      {
        verdict = "SAFE";
        path = "~/.local/state/session-recovery/restic-cache";
        note = "backup cache, downloaded again by the next backup";
        idle = [
          "restic"
          "session-recovery"
        ];
      }
      {
        verdict = "KEEP";
        path = "~/.local/state/session-recovery";
        note = "session backups";
      }
      {
        verdict = "KEEP";
        path = "~/.local/state/people-sync/comm";
        note = "import outbox, may hold events not uploaded yet";
      }
      {
        verdict = "ASK";
        path = "~/.local/state/agent-scratch/*";
        note = "agent scratch, named by session ID; leftover if that session is finished";
      }
      {
        verdict = "ASK";
        path = "~/.local/state/agent-scratch";
        note = "smaller agent scratch folders, named by session ID";
      }
      {
        verdict = "ASK";
        path = "~/.claude/codex-imports/*";
        note = "evidence copied from converted Codex sessions";
      }
      {
        verdict = "ASK";
        path = "~/.local/state/*";
        note = "app state; old migrations and rollouts inside are often finished";
      }
    ];
  };
}
