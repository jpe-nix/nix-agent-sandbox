import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import test from "node:test";

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), "..");

test("research jobs classify every packaged ZCode built-in tool", async (t) => {
  const zcodeWeb = process.env.ZCODE_WEB;
  assert.ok(zcodeWeb, "ZCODE_WEB must point to the packaged ZCode Web derivation");

  const handlersPath = join(
    zcodeWeb,
    "lib/zcode/apps/zcode-cli/packages/cli/node_modules/@zcode/core/dist/tool/handlers/index.js",
  );
  const tempDir = await mkdtemp(join(tmpdir(), "zcode-research-tools-"));
  t.after(() => rm(tempDir, { recursive: true, force: true }));
  const bundlePath = join(tempDir, "handlers.cjs");
  const bundle = spawnSync(
    "esbuild",
    [
      handlersPath,
      "--bundle",
      "--format=cjs",
      "--platform=node",
      "--target=node24",
      "--external:node:*",
      "--log-level=error",
      `--outfile=${bundlePath}`,
    ],
    { encoding: "utf8" },
  );
  assert.equal(bundle.status, 0, `${bundle.stdout}${bundle.stderr}`);

  const { builtInTools } = createRequire(import.meta.url)(bundlePath);
  assert.ok(Array.isArray(builtInTools), "packaged ZCode must export builtInTools");
  assert.ok(
    builtInTools.every((tool) => typeof tool?.metadata?.name === "string"),
    "every packaged ZCode built-in must have metadata.name",
  );

  const entrypoint = await readFile(join(repoRoot, "scripts", "entrypoint.sh"), "utf8");
  const forbiddenMatch = entrypoint.match(/zcode_tools=\(\s*--disallowed-tools "([^"]+)"\s*\)/);
  assert.ok(forbiddenMatch, "entrypoint must provide the ZCode research disallowed-tools list");
  const forbidden = new Set(forbiddenMatch[1].trim().split(/\s+/));
  const allowed = new Set([
    "AskUserQuestion",
    "CronList",
    "GetWorkflowRun",
    "ListModels",
    "ListProjects",
    "ListSavedWorkflows",
    "ListSessions",
    "ListWorkflowRuns",
    "OffPeakList",
    "ReadSession",
    "SearchPlugins",
    "TaskOutput",
    "TodoRead",
    "ToolSearch",
    "WaitForMcpServers",
    "WaitSessions",
    "WebFetch",
    "WebSearch",
  ]);
  const builtInNames = new Set(builtInTools.map(({ metadata }) => metadata.name));
  const unclassified = [...builtInNames]
    .filter((name) => !forbidden.has(name) && !allowed.has(name))
    .sort();
  const overlap = [...forbidden].filter((name) => allowed.has(name)).sort();
  const stale = [...new Set([...forbidden, ...allowed])]
    .filter((name) => !builtInNames.has(name))
    .sort();

  assert.equal(
    unclassified.length + overlap.length + stale.length,
    0,
    `ZCode research tool classification failed: unclassified=[${unclassified.join(", ")}], overlap=[${overlap.join(", ")}], stale=[${stale.join(", ")}]`,
  );
});
