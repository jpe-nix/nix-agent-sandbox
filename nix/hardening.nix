# Docker resource ceilings shared by `agent` and `agent-dispatch`, plus the
# local `agent` command's wall-clock timeout. Resource caps are env-overridable
# at call time; `AGENT_TIMEOUT` applies only to `agent`.
{
  memory = "8g";
  cpus = "4";
  pidsLimit = "512";
  timeout = "3600"; # seconds for the local `agent` command
}
