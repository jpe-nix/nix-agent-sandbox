# Docker resource ceilings shared by `agent` and `agent-dispatch`, plus the
# time limits of both. Resource caps are env-overridable at call time;
# `AGENT_TIMEOUT` applies only to `agent`.
{
  memory = "8g";
  cpus = "4";
  pidsLimit = "512";
  timeout = "3600"; # seconds for the local `agent` command
  dispatchTimeout = "14400"; # seconds for a dispatched job
  startTimeout = "60"; # seconds a dispatched job has to record its start
}
