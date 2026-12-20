import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtemp, mkdir, readFile, rm, writeFile, chmod } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import test from "node:test";

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const taskPath = join(repoRoot, "scripts", "zcode-web-task.mjs");
const supervisorPath = join(repoRoot, "scripts", "zcode-web-supervisor.mjs");

test("web task leaves model selection to ZCode", async (t) => {
  const home = await mkdtemp(join(tmpdir(), "zcode-web-task-"));
  t.after(() => rm(home, { recursive: true, force: true }));
  await mkdir(join(home, "work"), { recursive: true });
  const serviceEnvPath = join(home, "service.env");
  await writeFile(serviceEnvPath, "AGENT_WEB_TOKEN=placeholder-token\nZAI_SUBSCRIPTION_KEY=placeholder-key\n");
  const clientPath = join(home, "client.mjs");
  const capturePath = join(home, "task-input.json");
  await writeFile(clientPath, `
import { writeFile } from "node:fs/promises";

export async function connectViaWebSocket(_url, { onOpenSocket }) {
  onOpenSocket({ close() {} });
  let onTerminal;
  let onReady;
  let createInput;
  const taskService = {
    async createTask(input) {
      createInput = input;
      return { taskId: "sess_01234567-89ab-cdef-0123-456789abcdef" };
    },
    onDynamicTaskTerminalOutcome() {
      return (callback) => {
        onTerminal = callback;
        return () => {};
      };
    },
    onDynamicTaskReady() {
      return (callback) => {
        onReady = callback;
        return () => {};
      };
    },
    async sendPrompt(input) {
      await writeFile(process.env.CAPTURE_FILE, JSON.stringify({
        createHasModelSelection: Object.hasOwn(createInput, "modelSelection"),
        promptHasModelSelection: Object.hasOwn(input, "modelSelection"),
        mode: createInput.mode,
        v4Create: createInput.v4Create,
      }));
      const { traceId } = input;
      onTerminal({ inputId: traceId, outcome: "succeeded" });
      onReady({ reason: "completed" });
    },
  };
  return { zcodeTaskService: taskService };
}
`);
  const env = {
    PATH: process.env.PATH ?? "",
    HOME: home,
    AGENT_SERVICE_ENV_FILE: serviceEnvPath,
    ZCODE_WEB_CLIENT: clientPath,
    CAPTURE_FILE: capturePath,
  };

  const result = spawnSync(process.execPath, [taskPath, "start", "workspace-one"], {
    encoding: "utf8",
    env,
    input: "Review the change",
  });

  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(JSON.parse(await readFile(capturePath, "utf8")), {
    createHasModelSelection: false,
    promptHasModelSelection: false,
    mode: "yolo",
    v4Create: true,
  });
});

test("web supervisor checks the native Z.ai provider without a model id", async (t) => {
  const home = await mkdtemp(join(tmpdir(), "zcode-web-supervisor-"));
  t.after(() => rm(home, { recursive: true, force: true }));
  const tools = join(home, "bin");
  await mkdir(tools);
  const serverPath = join(tools, "zcode-web");
  await writeFile(serverPath, "#!/bin/sh\nsleep 1\n");
  await chmod(serverPath, 0o755);
  const preloadPath = join(home, "fetch.mjs");
  await writeFile(preloadPath, "globalThis.fetch = async () => ({ ok: true });\n");
  const clientPath = join(home, "client.mjs");
  await writeFile(clientPath, `
import { writeFile } from "node:fs/promises";

export async function connectViaWebSocket(_url, { onOpenSocket }) {
  onOpenSocket({ close() {} });
  return {
    providerSettingsService: {
      async getView() {
        return {
          providerTemplates: [{ templateId: "zai-api", config: { access: { type: "api-key" } } }],
          providers: [],
        };
      },
      async createPersonalProvider() {},
    },
    modelSelectionService: {
      async getView() {
        await writeFile(process.env.CAPTURE_FILE, "view-read");
        return {
          providers: [{
            templateId: "zai-api",
            providerName: "nix-agent-sandbox",
            providerId: "placeholder-provider-id",
            models: [{}],
          }],
        };
      },
    },
  };
}
`);

  const result = spawnSync(process.execPath, ["--import", preloadPath, supervisorPath], {
    encoding: "utf8",
    env: {
      PATH: `${tools}:${process.env.PATH ?? ""}`,
      ZCODE_SERVER_AUTH_TOKEN: "placeholder-token",
      ZAI_SUBSCRIPTION_KEY: "placeholder-key",
      ZCODE_WEB_CLIENT: clientPath,
      CAPTURE_FILE: join(home, "model-selection-view.txt"),
    },
    timeout: 5000,
  });

  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /native Z.ai provider ready/);
  assert.equal(await readFile(join(home, "model-selection-view.txt"), "utf8"), "view-read");
});

test("ZCode entrypoint uses its native model selection", async () => {
  const entrypoint = await readFile(join(repoRoot, "scripts", "entrypoint.sh"), "utf8");
  const batchCase = entrypoint.match(/^\s*zcode\)\s*\n([\s\S]*?)^\s*;;/m);
  const webCase = entrypoint.match(/^\s*zcode-web\)\s*\n([\s\S]*?)^\s*;;/m);
  assert.ok(batchCase, "entrypoint.sh contains a ZCode batch case");
  assert.ok(webCase, "entrypoint.sh contains a ZCode Web case");
  assert.match(batchCase[1], /zcode --prompt "\$\{AGENT_PROMPT\}" --mode yolo/);
  assert.doesNotMatch(batchCase[1], /--model|DEFAULT_MODEL/i);
  assert.doesNotMatch(webCase[1], /--model|DEFAULT_MODEL/i);
});
