import type { AgentEvent } from "../src/domain.js";
import { explicitlyRejectsVideo, parseVideoFallbacks } from "../src/video-fallback.js";
import assert from "node:assert/strict";
import {
  generateKeyPairSync,
  randomUUID,
  sign,
} from "node:crypto";
import { readFile } from "node:fs/promises";
import { afterEach, test } from "node:test";
import { createServer as createHTTPServer } from "node:http";
import type { AddressInfo } from "node:net";
import {
  ActivityPushProjector,
  type APNsProvider,
  OutboxDispatcher,
} from "../src/apns.js";
import { createSomaServer } from "../src/api.js";
import {
  buildGmailMessage,
  feedbackRecipient,
  feedbackSender,
  GmailFeedbackEmailProvider,
  type FeedbackEmailInput,
  type FeedbackEmailProvider,
} from "../src/feedback.js";
import type {
  ActivityToken,
  AgentJobInput,
} from "../src/domain.js";
import {
  InMemoryObjectStore,
} from "../src/object-store.js";
import {
  defaultProviderExtraConfig,
  modelStepRetryDelaysSeconds,
  OpenAICompatibleManagedProvider,
  parseProviderExtraConfig,
} from "../src/provider.js";
import {
  AllowDevelopmentAttestation,
  DeviceIdentityService,
  sha256,
  TokenCipher,
} from "../src/security.js";
import { InMemorySomaStore } from "../src/in-memory-store.js";
import {
  deviceToolRegistry,
  effectiveAllowedDeviceTools,
  normalizeToolArguments,
  validateDeviceTool,
} from "../src/tool-registry.js";
import {
  AgentWorker,
  DeterministicTestProvider,
} from "../src/worker.js";

const servers: ReturnType<typeof createSomaServer>[] = [];

afterEach(async () => {
  await Promise.all(
    servers.splice(0).map(
      (server) =>
        new Promise<void>((resolve, reject) => {
          server.close((error) => {
            if (error) reject(error);
            else resolve();
          });
        }),
    ),
  );
});

test("anonymous device signature rejects nonce replay", async () => {
  const store = new InMemorySomaStore();
  const identity = new DeviceIdentityService(
    store,
    "test-secret-that-is-at-least-thirty-two-characters",
    new AllowDevelopmentAttestation(),
  );
  const now = new Date("2026-07-31T00:00:00Z");
  const device = await registerDevice(store, identity, now);
  const rawBody = Buffer.from("{}");
  const timestamp = String(Math.floor(now.getTime() / 1_000));
  const nonce = randomUUID();
  const digest = sha256(rawBody);
  const canonical = ["GET", "/v1/example", timestamp, nonce, digest].join(
    "\n",
  );
  const signature = sign(
    "sha256",
    Buffer.from(canonical),
    device.privateKey,
  ).toString("base64");
  const input = {
    authorization: `Bearer ${device.accessToken}`,
    deviceID: device.id,
    timestamp,
    nonce,
    bodyDigest: digest,
    signature,
    method: "GET",
    path: "/v1/example",
    rawBody,
  };

  assert.equal(await identity.authenticate(input, now), device.id);
  await assert.rejects(
    identity.authenticate(input, now),
    (error: unknown) =>
      error instanceof Error && error.message.includes("nonce"),
  );
});

test("concurrent duplicate submissions converge on one server job", async () => {
  const store = new InMemorySomaStore();
  const input = makeJobInput();
  const submission = {
    deviceID: randomUUID(),
    input,
    bodyDigest: sha256(JSON.stringify(input)),
    now: new Date(),
  };

  const jobs = await Promise.all(
    Array.from({ length: 10 }, () => store.submitJob(submission)),
  );

  assert.equal(new Set(jobs.map((job) => job.id)).size, 1);
  await assert.rejects(
    store.submitJob({
      ...submission,
      bodyDigest: sha256("different"),
    }),
    (error: unknown) =>
      error instanceof Error && error.message.includes("不同内容"),
  );
});

test("event cursor replay is ordered and non-destructive", async () => {
  const store = new InMemorySomaStore();
  const job = await store.submitJob({
    deviceID: randomUUID(),
    input: makeJobInput(),
    bodyDigest: sha256("job"),
    now: new Date(),
  });
  const lease = await store.claimJob("worker-a", new Date(), 30);
  assert.ok(lease);
  await store.appendEvent(job.id, lease.epoch, {
    kind: "text",
    phase: "updated",
    payloadVersion: 1,
    payload: { text: "完成" },
    createdAt: new Date(),
  });

  const first = await store.events(job.id, 0, 100);
  const replay = await store.events(job.id, 1, 100);

  assert.deepEqual(
    first.map((event) => event.sequence),
    [1, 2],
  );
  assert.deepEqual(
    replay.map((event) => event.sequence),
    [2],
  );
  assert.equal((await store.events(job.id, 0, 100)).length, 2);
});

test("job and event commits wake waiters without polling", async () => {
  const store = new InMemorySomaStore();
  const jobSignal = store.waitForJobSignal(1_000);
  const job = await store.submitJob({
    deviceID: randomUUID(),
    input: makeJobInput(),
    bodyDigest: sha256("wake-job"),
    now: new Date(),
  });
  await jobSignal;

  const lease = await store.claimJob("worker", new Date(), 30);
  assert.ok(lease);
  const eventSignal = store.waitForEventSignal(job.id, 1, 1_000);
  await store.appendEvent(job.id, lease.epoch, {
    kind: "text",
    phase: "updated",
    payloadVersion: 1,
    payload: { delta: "首段" },
    createdAt: new Date(),
  });
  await eventSignal;
});

test("worker projects provider deltas before the terminal output", async () => {
  const store = new InMemorySomaStore();
  const input = makeJobInput();
  const job = await store.submitJob({
    deviceID: randomUUID(),
    input,
    bodyDigest: sha256(JSON.stringify(input)),
    now: new Date(),
  });
  const worker = new AgentWorker(store, {
    async run(_job, _events, _media, onTextDelta) {
      await onTextDelta?.("第一段");
      await onTextDelta?.("完成。");
      return { kind: "completed", answer: "第一段完成。" };
    },
  });

  await worker.runOnce();
  const events = await store.events(job.id, 0, 100);

  assert.deepEqual(
    events.filter((event) => event.kind === "text").map((event) => [
      event.phase,
      event.payload.delta ?? null,
    ]),
    [
      ["updated", "第一段"],
      ["updated", "完成。"],
      ["completed", null],
    ],
  );
  assert.equal(events.at(-1)?.kind, "output");
});

test("worker projects reasoning as one stable lifecycle before answer text", async () => {
  const store = new InMemorySomaStore();
  const input = makeJobInput();
  const job = await store.submitJob({
    deviceID: randomUUID(),
    input,
    bodyDigest: sha256(JSON.stringify(input)),
    now: new Date(),
  });
  const worker = new AgentWorker(store, {
    async run(_job, _events, _media, onTextDelta, onReasoningDelta) {
      await onReasoningDelta?.("先核对事实，");
      await onReasoningDelta?.("再生成答案。");
      await onTextDelta?.("最终答案。\n");
      return { kind: "completed", answer: "最终答案。" };
    },
  });

  await worker.runOnce();
  const events = await store.events(job.id, 0, 100);
  const reasoning = events.filter((event) => event.kind === "reasoning");

  assert.deepEqual(reasoning.map((event) => event.phase), [
    "started",
    "updated",
    "updated",
    "completed",
  ]);
  assert.ok(reasoning.every((event) =>
    event.payload.itemID === reasoning[0]?.payload.itemID
  ));
  assert.equal(reasoning[3]?.payload.text, "先核对事实，再生成答案。");
  assert.ok(
    (events.findIndex((event) => event.kind === "reasoning" && event.phase === "completed")) <
      events.findIndex((event) => event.kind === "text" && event.phase === "completed"),
  );
});

test("worker closes a partial reasoning lifecycle when the provider fails", async () => {
  const store = new InMemorySomaStore();
  const input = makeJobInput();
  const job = await store.submitJob({
    deviceID: randomUUID(),
    input,
    bodyDigest: sha256(JSON.stringify(input)),
    now: new Date(),
  });
  const worker = new AgentWorker(store, {
    async run(_job, _events, _media, _onTextDelta, onReasoningDelta) {
      await onReasoningDelta?.("尚未完成的思考");
      throw new Error("provider interrupted");
    },
  });

  assert.equal((await worker.runOnce())?.state, "failed");
  const reasoning = (await store.events(job.id, 0, 100)).filter((event) =>
    event.kind === "reasoning"
  );
  assert.deepEqual(reasoning.map((event) => event.phase), [
    "started",
    "updated",
    "failed",
  ]);
  assert.ok(reasoning.every((event) =>
    event.payload.itemID === reasoning[0]?.payload.itemID
  ));
  assert.equal(reasoning[2]?.payload.text, "尚未完成的思考");
});

test("worker model start records every exposed tool", async () => {
  const store = new InMemorySomaStore();
  const input = makeJobInput({
    allowedRemoteTools: ["load_skill"],
    allowedDeviceTools: ["list_workouts"],
  });
  const job = await store.submitJob({
    deviceID: randomUUID(),
    input,
    bodyDigest: sha256(JSON.stringify(input)),
    now: new Date(),
  });
  const worker = new AgentWorker(store, new DeterministicTestProvider());

  await worker.runOnce();
  const events = await store.events(job.id, 0, 100);
  const modelStart = events.find((event) =>
    event.kind === "model" && event.phase === "started"
  );

  assert.deepEqual(modelStart?.payload.exposedToolNames, [
    "load_skill",
    "list_workouts",
  ]);
  assert.equal(modelStart?.payload.exposedToolCount, 2);
});

test("worker survives process replacement and device tool result is idempotent", async () => {
  const store = new InMemorySomaStore();
  const deviceID = randomUUID();
  const input = makeJobInput({
    allowedDeviceTools: ["create_workout"],
  });
  const job = await store.submitJob({
    deviceID,
    input,
    bodyDigest: sha256(JSON.stringify(input)),
    now: new Date(),
  });
  const firstWorker = new AgentWorker(
    store,
    new DeterministicTestProvider({
      kind: "toolCalls",
      assistantText: "",
      calls: [{
        toolName: "create_workout",
        schemaVersion: 3,
        arguments: { workouts: [{ exercise_id: 1 }] },
      }],
    }),
    "worker-before-restart",
  );
  const waiting = await firstWorker.runOnce();
  assert.equal(waiting?.state, "waitingForDevice");
  const request = (await store.pendingToolRequests(deviceID))[0];
  assert.ok(request);
  const result = {
    toolCallID: request.toolCallID,
    digest: sha256('{"ok":true}'),
    result: { ok: true },
  };
  await store.submitToolResult(deviceID, job.id, result, new Date());
  await store.submitToolResult(deviceID, job.id, result, new Date());

  const replacementWorker = new AgentWorker(
    store,
    new DeterministicTestProvider(),
    "worker-after-restart",
  );
  const completed = await replacementWorker.runOnce();

  assert.equal(completed?.state, "completed");
  assert.equal((await store.pendingToolRequests(deviceID)).length, 0);
});

test("queued schema 2 plan tool remains executable after schema 3 becomes current", async () => {
  const store = new InMemorySomaStore();
  const deviceID = randomUUID();
  const input = makeJobInput({ allowedDeviceTools: ["create_program"] });
  const legacyParameters = {
    type: "object",
    properties: {
      program_name: { type: "string" },
      goal: { type: "string" },
      schedule_hint: { type: "string" },
      template_exercises: {
        type: "array",
        items: {
          type: "object",
          properties: {
            exercise_id: { type: "integer" },
            order: { type: "integer" },
            target_sets: { type: "integer" },
            target_reps: { type: "integer" },
          },
          required: ["exercise_id", "order"],
          additionalProperties: false,
        },
      },
    },
    required: ["program_name", "template_exercises"],
    additionalProperties: false,
  };
  input.modelInput.tools = [{
    name: "create_program",
    schemaVersion: 2,
    definition: {
      type: "function",
      function: {
        name: "create_program",
        parameters: legacyParameters,
      },
    },
  }];
  input.allowedDeviceToolSchemas = [{ name: "create_program", schemaVersion: 2 }];
  const job = await store.submitJob({
    deviceID,
    input,
    bodyDigest: sha256(JSON.stringify(input)),
    now: new Date(),
  });
  const worker = new AgentWorker(store, new DeterministicTestProvider({
    kind: "toolCalls",
    assistantText: "",
    calls: [{
      toolName: "create_program",
      schemaVersion: 2,
      arguments: {
        program_name: "虚构旧计划",
        goal: "兼容恢复",
        schedule_hint: "每周两次",
        template_exercises: [{
          exercise_id: 42,
          order: 1,
          target_sets: 3,
          target_reps: 8,
        }],
      },
    }],
  }));

  assert.equal((await worker.runOnce())?.state, "waitingForDevice");
  const request = (await store.pendingToolRequests(deviceID))[0];
  assert.equal(request?.jobID, job.id);
  assert.equal(request?.schemaVersion, 2);
  assert.equal(request?.toolName, "create_program");
});

test("worker executes submitted custom skills without delegating runtime tools", async () => {
  const store = new InMemorySomaStore();
  const deviceID = randomUUID();
  const input = makeJobInput({
    allowedRemoteTools: ["load_skill"],
  });
  input.modelInput.skills = [{
    id: "training_plan",
    content: "设备提交的自定义训练计划 Skill",
  }];
  input.modelInput.activeTools = ["load_skill"];
  const job = await store.submitJob({
    deviceID,
    input,
    bodyDigest: sha256(JSON.stringify(input)),
    now: new Date(),
  });
  let run = 0;
  const worker = new AgentWorker(store, {
    async run() {
      run += 1;
      return run === 1
        ? {
            kind: "toolCalls" as const,
            assistantText: "",
            calls: [{
              toolName: "load_skill",
              schemaVersion: 2,
              arguments: { skill_id: "training_plan" },
            }],
          }
        : { kind: "completed" as const, answer: "已使用自定义 Skill。" };
    },
  });

  const queued = await worker.runOnce();
  assert.equal(queued?.state, "queued");
  assert.equal((await store.pendingToolRequests(deviceID)).length, 0);
  const events = await store.events(job.id, 0, 100);
  assert.deepEqual(
    events.filter((event) => event.kind === "tool").map((event) => event.phase),
    ["started", "updated", "completed"],
  );
  const result = events.find((event) =>
    event.kind === "tool" && event.phase === "completed"
  );
  assert.equal(
    (result?.payload.result as { message?: string } | undefined)?.message,
    "设备提交的自定义训练计划 Skill",
  );
  assert.equal((await worker.runOnce())?.state, "completed");
});

test("parallel device tools remain waiting until every result arrives", async () => {
  const store = new InMemorySomaStore();
  const deviceID = randomUUID();
  const input = makeJobInput({
    allowedDeviceTools: ["search_exercises", "list_programs"],
  });
  const job = await store.submitJob({
    deviceID,
    input,
    bodyDigest: sha256(JSON.stringify(input)),
    now: new Date(),
  });
  const worker = new AgentWorker(
    store,
    new DeterministicTestProvider({
      kind: "toolCalls",
      assistantText: "",
      calls: [
        {
          toolCallID: "call-first",
          toolName: "search_exercises",
          schemaVersion: 2,
          arguments: { query: "深蹲" },
        },
        {
          toolCallID: "call-second",
          toolName: "list_programs",
          schemaVersion: 2,
          arguments: {},
        },
      ],
    }),
  );

  assert.equal((await worker.runOnce())?.state, "waitingForDevice");
  assert.equal((await store.pendingToolRequests(deviceID)).length, 2);
  await store.submitToolResult(deviceID, job.id, {
    toolCallID: "call-second",
    digest: sha256("second"),
    result: { ok: true, code: "ok", message: "second" },
  }, new Date());
  assert.equal((await store.getJob(deviceID, job.id))?.state, "waitingForDevice");
  assert.equal((await store.pendingToolRequests(deviceID)).length, 1);
  await store.submitToolResult(deviceID, job.id, {
    toolCallID: "call-first",
    digest: sha256("first"),
    result: { ok: true, code: "ok", message: "first" },
  }, new Date());
  assert.equal((await store.getJob(deviceID, job.id))?.state, "queued");
});

test("first terminal state wins cancellation race", async () => {
  const store = new InMemorySomaStore();
  const deviceID = randomUUID();
  const job = await store.submitJob({
    deviceID,
    input: makeJobInput(),
    bodyDigest: sha256("race"),
    now: new Date(),
  });
  await store.cancelJob(deviceID, job.id, new Date());
  const afterLateCompletion = await store.transition(
    job.id,
    "completed",
    new Date(),
  );

  assert.equal(afterLateCompletion.state, "cancelled");
});

test("retention clears content at hard limit and metadata at thirty days", async () => {
  const store = new InMemorySomaStore();
  const createdAt = new Date("2026-07-01T00:00:00Z");
  const job = await store.submitJob({
    deviceID: randomUUID(),
    input: makeJobInput(),
    bodyDigest: sha256("retention"),
    now: createdAt,
  });

  const eightDays = await store.cleanup(
    new Date("2026-07-09T00:00:00Z"),
  );
  assert.deepEqual(eightDays.expiredJobIDs, [job.id]);
  assert.deepEqual(eightDays.deletedContentJobIDs, [job.id]);
  assert.deepEqual(await store.events(job.id, 0, 100), []);
  const thirtyOneDays = await store.cleanup(
    new Date("2026-08-02T00:00:00Z"),
  );
  assert.deepEqual(thirtyOneDays.deletedMetadataJobIDs, [job.id]);
});

test("activity push ignores stale sequence and deletes terminal token", async () => {
  const store = new InMemorySomaStore();
  const cipher = new TokenCipher(Buffer.alloc(32, 9).toString("base64"));
  const token: ActivityToken = {
    jobID: randomUUID(),
    deviceID: randomUUID(),
    environment: "development",
    encryptedToken: cipher.encrypt("activity-token"),
    lastPushedSequence: 4,
    createdAt: new Date(),
  };
  await store.saveActivityToken(token);
  const calls: number[] = [];
  const provider: APNsProvider = {
    async sendActivityUpdate(input) {
      calls.push(input.sequence);
      return "accepted";
    },
  };
  const projector = new ActivityPushProjector(store, provider, cipher);
  const event = {
    id: randomUUID(),
    jobID: token.jobID,
    sequence: 3,
    kind: "output" as const,
    phase: "completed" as const,
    payloadVersion: 1 as const,
    payload: {},
    createdAt: new Date(),
  };
  await projector.project(token.jobID, event);
  await projector.project(token.jobID, { ...event, sequence: 5 });

  assert.deepEqual(calls, [5]);
  assert.equal(await store.activityToken(token.jobID), undefined);
});

test("APNs retry remains in outbox with backoff until accepted", async () => {
  const store = new InMemorySomaStore();
  const now = new Date("2026-07-31T00:00:00Z");
  const deviceID = randomUUID();
  const job = await store.submitJob({
    deviceID,
    input: makeJobInput(),
    bodyDigest: sha256("retry"),
    now,
  });
  const lease = await store.claimJob("worker", now, 30);
  assert.ok(lease);
  const event = await store.appendEvent(job.id, lease.epoch, {
    kind: "model",
    phase: "updated",
    payloadVersion: 1,
    payload: {},
    createdAt: now,
  });
  const cipher = new TokenCipher(Buffer.alloc(32, 7).toString("base64"));
  await store.saveActivityToken({
    jobID: job.id,
    deviceID,
    environment: "development",
    encryptedToken: cipher.encrypt("activity-token"),
    lastPushedSequence: 0,
    createdAt: now,
  });
  let result: "accepted" | "retry" = "retry";
  const calls: number[] = [];
  const provider: APNsProvider = {
    async sendActivityUpdate(input) {
      calls.push(input.sequence);
      return result;
    },
  };
  const dispatcher = new OutboxDispatcher(
    store,
    new ActivityPushProjector(store, provider, cipher),
  );

  assert.equal(await dispatcher.runBatch(now), 2);
  assert.deepEqual(calls, [event.sequence]);
  assert.equal(
    await dispatcher.runBatch(new Date(now.getTime() + 1_000)),
    0,
  );
  result = "accepted";
  assert.equal(
    await dispatcher.runBatch(new Date(now.getTime() + 3_000)),
    1,
  );
  assert.deepEqual(calls, [event.sequence, event.sequence]);
  assert.equal(
    (await store.activityToken(job.id))?.lastPushedSequence,
    event.sequence,
  );
});

test("performance review uses the same integer identifier as the app Tool Schema", () => {
  const name = "record_performance_analysis";
  const validate = (performance_id: unknown) => validateDeviceTool({
    name,
    schemaVersion: 2,
    allowedNames: [name],
    arguments: {
      performance_id,
      input_fingerprint: "fixture-fingerprint",
      evidence: "可见杠铃",
      limitations: "侧面拍摄",
      feedback: "保持稳定"
    },
  });

  assert.doesNotThrow(() => validate(7));
  assert.throws(() => validate("7"));
});

test("tool validation rejects paths URLs and unsupported schemas", () => {
  assert.equal(
    validateDeviceTool({
      name: "create_meal",
      schemaVersion: 2,
      arguments: {
        title: "虚构午餐",
        total_sugar: 8,
        glycemic_speed: "moderate",
        glycemic_assessment: "混合餐，仅作定性估算。",
        items: [{ name: "虚构豆腐", protein: 12, total_sugar: 1 }],
      },
      allowedNames: ["create_meal"],
    }).mutation,
    true,
  );
  assert.throws(() =>
    validateDeviceTool({
      name: "create_meal",
      schemaVersion: 2,
      arguments: {
        title: "虚构午餐",
        glycemic_speed: "certain-spike",
      },
      allowedNames: ["create_meal"],
    }),
  );
  assert.equal(
    validateDeviceTool({
      name: "submit_feedback",
      schemaVersion: 1,
      arguments: {},
      allowedNames: ["submit_feedback"],
    }).mutation,
    true,
  );
  assert.throws(() =>
    validateDeviceTool({
      name: "submit_feedback",
      schemaVersion: 1,
      arguments: { message: "模型不得提供反馈正文" },
      allowedNames: ["submit_feedback"],
    }),
  );
  assert.throws(() =>
    validateDeviceTool({
      name: "create_workout",
      schemaVersion: 3,
      arguments: { local_path: "/private/file" },
      allowedNames: ["create_workout"],
    }),
  );
  assert.throws(() =>
    validateDeviceTool({
      name: "unknown",
      schemaVersion: 1,
      arguments: {},
      allowedNames: ["unknown"],
    }),
  );
});

test("numeric tool strings and simple fractions normalize by submitted schema", () => {
  const normalized = normalizeToolArguments({
    record_id: "42",
    protein: "1/3",
    items: [{ name: "虚构食物", fat: "2.5" }],
  }, testToolParameters("update_meal"));

  assert.equal(normalized.record_id, 42);
  assert.equal(normalized.protein, 1 / 3);
  assert.deepEqual(normalized.items, [{ name: "虚构食物", fat: 2.5 }]);

  const conservative = normalizeToolArguments({
    record_id: "1 2",
    protein: "1 / 3",
  }, testToolParameters("update_meal"));
  assert.equal(conservative.record_id, "1 2");
  assert.equal(conservative.protein, 1 / 3);
});

test("worker returns invalid tool arguments to the model for correction", async () => {
  const store = new InMemorySomaStore();
  const deviceID = randomUUID();
  const input = makeJobInput({ allowedDeviceTools: ["update_meal"] });
  const job = await store.submitJob({
    deviceID,
    input,
    bodyDigest: sha256(JSON.stringify(input)),
    now: new Date(),
  });
  let run = 0;
  const worker = new AgentWorker(store, {
    async run(_job, events) {
      run += 1;
      if (run === 1) {
        return {
          kind: "toolCalls" as const,
          assistantText: "",
          calls: [{
            toolCallID: "invalid-call",
            toolName: "update_meal",
            schemaVersion: 2,
            arguments: { record_id: "不是数字", protein: "1/3" },
          }],
        };
      }
      const failedTool = events.find((event) =>
        event.kind === "tool" && event.phase === "failed"
      );
      const result = failedTool?.payload.result as Record<string, unknown>;
      assert.equal(result.code, "invalid_tool_arguments");
      assert.equal(result.retryable, true);
      return { kind: "completed" as const, answer: "已自行修正参数。" };
    },
  });

  assert.equal((await worker.runOnce())?.state, "queued");
  assert.equal((await store.pendingToolRequests(deviceID)).length, 0);
  const firstPassEvents = await store.events(job.id, 0, 100);
  assert.deepEqual(
    firstPassEvents
      .filter((event) => event.kind === "tool")
      .map((event) => event.phase),
    ["started", "failed"],
  );
  assert.equal((await worker.runOnce())?.state, "completed");
  const events = await store.events(job.id, 0, 100);
  assert.equal(
    (events.find((event) => event.kind === "output")?.payload.answer),
    "已自行修正参数。",
  );
});

test("the direct daily energy and session media tools are unavailable through the remote worker", () => {
  for (const name of ["get_daily_energy", "read_session_media", "web_search"]) {
    assert.equal(deviceToolRegistry.has(name), false);
    assert.throws(() => validateDeviceTool({
      name,
      schemaVersion: 1,
      arguments: name === "read_session_media" ? { turn_id: "00000000-0000-0000-0000-000000000001" } : {},
      allowedNames: [name],
    }), /设备不支持该 Tool Schema/);
  }
});

test("plan schema 3 validates nested prescriptions and keeps schema 2 registered", () => {
  assert.equal(deviceToolRegistry.get("get_program")?.schemaVersion, 3);
  assert.equal(deviceToolRegistry.get("create_program")?.schemaVersion, 3);
  assert.equal(deviceToolRegistry.get("update_program")?.schemaVersion, 3);
  assert.equal(deviceToolRegistry.get("start_program")?.schemaVersion, 2);

  assert.equal(validateDeviceTool({
    name: "create_program",
    schemaVersion: 3,
    arguments: validPlanV3Arguments(),
    allowedNames: ["create_program"],
  }).schemaVersion, 3);
  assert.equal(validateDeviceTool({
    name: "create_program",
    schemaVersion: 2,
    arguments: {
      program_name: "虚构旧计划",
      goal: "旧目标",
      schedule_hint: "每周两次",
      template_exercises: [{
        exercise_id: 7,
        order: 1,
        target_sets: 2,
        target_reps: 8,
      }],
    },
    allowedNames: ["create_program"],
  }).schemaVersion, 2);

  const invalidValues: Record<string, unknown>[] = [
    {
      ...validPlanV3Arguments(),
      template_exercises: [{
        ...validPlanV3Exercise(),
        set_prescriptions: [{
          ...validPlanV3Set(),
          hidden_guess: true,
        }],
      }],
    },
    {
      ...validPlanV3Arguments(),
      template_exercises: [{
        ...validPlanV3Exercise(),
        set_prescriptions: [{ order: 1, kind: "working", target_kind: "repetitions" }],
      }],
    },
    {
      ...validPlanV3Arguments(),
      template_exercises: [{
        ...validPlanV3Exercise(),
        laterality: "alternating",
      }],
    },
    {
      ...validPlanV3Arguments(),
      template_exercises: [{
        ...validPlanV3Exercise(),
        set_prescriptions: [{ ...validPlanV3Set(), target_reps: 0 }],
      }],
    },
    {
      ...validPlanV3Arguments(),
      template_exercises: [{
        ...validPlanV3Exercise(),
        set_prescriptions: [{
          ...validPlanV3Set(),
          target_duration_seconds: 30,
        }],
      }],
    },
    {
      ...validPlanV3Arguments(),
      template_exercises: [{
        ...validPlanV3Exercise(),
        order: "1",
      }],
    },
  ];
  for (const argumentsValue of invalidValues) {
    assert.throws(() => validateDeviceTool({
      name: "create_program",
      schemaVersion: 3,
      arguments: argumentsValue,
      allowedNames: ["create_program"],
    }));
  }
});

test("exercise schema 5 requires canonical, nonoverlapping muscle IDs", () => {
  const row = {
    exercise_name: "虚构绳索划船",
    target_kind: "repetitions",
    laterality: "none",
    primary_muscle_ids: ["upper-back"],
    secondary_muscle_ids: ["biceps"],
  };
  const validate = (exercise: Record<string, unknown>) => validateDeviceTool({
    name: "create_exercise", schemaVersion: 5, arguments: { exercises: [exercise] }, allowedNames: ["create_exercise"],
  });
  assert.equal(validate(row).schemaVersion, 5);
  for (const primary of [undefined, [], ["背阔肌"], ["biceps"], ["upper-back", "upper-back"]]) {
    assert.throws(() => validate({ ...row, primary_muscle_ids: primary }));
  }
});

test("schema 4 carries workout laterality and keeps old exercise schemas registered", () => {
  assert.equal(deviceToolRegistry.get("search_exercises")?.schemaVersion, 4);
  assert.equal(deviceToolRegistry.get("create_exercise")?.schemaVersion, 5);
  assert.equal(deviceToolRegistry.get("update_exercise")?.schemaVersion, 4);
  assert.equal(deviceToolRegistry.get("create_workout")?.schemaVersion, 4);
  assert.equal(deviceToolRegistry.get("update_workout")?.schemaVersion, 4);

  assert.equal(validateDeviceTool({
    name: "create_exercise",
    schemaVersion: 3,
    arguments: { exercise_names: ["虚构硬拉", "虚构弹力带抗旋"] },
    allowedNames: ["create_exercise"],
  }).schemaVersion, 3);
  assert.equal(validateDeviceTool({
    name: "create_exercise",
    schemaVersion: 2,
    arguments: { exercise_name: "虚构硬拉" },
    allowedNames: ["create_exercise"],
  }).schemaVersion, 2);
  assert.equal(validateDeviceTool({
    name: "create_exercise",
    schemaVersion: 4,
    arguments: {
      exercises: [{
        exercise_name: "虚构保加利亚分腿蹲",
        target_kind: "repetitions",
        laterality: "both",
      }],
    },
    allowedNames: ["create_exercise"],
  }).schemaVersion, 4);
  const pairedWorkout = {
    workouts: [{
      exercise_id: 7,
      target_kind: "repetitions",
      laterality: "both",
      set_entries: [
        {
          logical_set_index: 1,
          side: "left",
          target_kind: "repetitions",
          reps: 12,
          external_weight_kg: 0,
          rest_seconds: 30,
        },
        {
          logical_set_index: 1,
          side: "right",
          target_kind: "repetitions",
          reps: 12,
          external_weight_kg: 0,
          rest_seconds: 60,
        },
      ],
    }],
  };
  assert.equal(validateDeviceTool({
    name: "create_workout",
    schemaVersion: 4,
    arguments: pairedWorkout,
    allowedNames: ["create_workout"],
  }).schemaVersion, 4);
  assert.throws(() => validateDeviceTool({
    name: "create_workout",
    schemaVersion: 4,
    arguments: {
      workouts: [{ ...pairedWorkout.workouts[0], laterality: "none" }],
    },
    allowedNames: ["create_workout"],
  }));
  assert.equal(validateDeviceTool({
    name: "create_workout",
    schemaVersion: 3,
    arguments: {
      workouts: [{
        exercise_id: 7,
        set_entries: [{ reps: 5, external_weight_kg: 60 }],
      }],
    },
    allowedNames: ["create_workout"],
  }).schemaVersion, 3);
  assert.equal(validateDeviceTool({
    name: "create_workout",
    schemaVersion: 2,
    arguments: {
      exercise_id: 7,
      set_entries: [{ reps: 8, external_weight_kg: 20 }],
    },
    allowedNames: ["create_workout"],
  }).schemaVersion, 2);

  assert.throws(() => validateDeviceTool({
    name: "create_workout",
    schemaVersion: 3,
    arguments: { exercise_id: 7 },
    allowedNames: ["create_workout"],
  }));
  assert.throws(() => validateDeviceTool({
    name: "create_workout",
    schemaVersion: 3,
    arguments: { workouts: [{ exercise_id: 7, record_id: 99 }] },
    allowedNames: ["create_workout"],
  }));
  assert.throws(() => validateDeviceTool({
    name: "create_workout",
    schemaVersion: 3,
    arguments: { workouts: [] },
    allowedNames: ["create_workout"],
  }));
});

test("envelope active tools stay as submitted", () => {
  const toolCallID = randomUUID();
  const now = new Date();
  const active = effectiveAllowedDeviceTools(
    ["load_skill", "list_workouts"],
    [
      {
        id: randomUUID(),
        jobID: randomUUID(),
        sequence: 1,
        kind: "tool",
        phase: "completed",
        payloadVersion: 1,
        payload: {
          toolCallID,
          toolName: "update_gym",
          arguments: {},
        },
        createdAt: now,
      },
    ],
  );

  assert.deepEqual(active, ["load_skill", "list_workouts"]);
  assert.ok(!active.includes("update_gym"));
});

test("managed provider streams text before completion and limits media", async () => {
  const store = new InMemorySomaStore();
  const job = await store.submitJob({
    deviceID: randomUUID(),
    input: makeJobInput({
      allowedDeviceTools: ["search_exercises"],
      modelInput: makeModelInput(
        ["current-image-0"],
        ["search_exercises"],
      ),
    }),
    bodyDigest: sha256("media"),
    now: new Date(),
  });
  let captured: Record<string, unknown> | undefined;
  const deltas: string[] = [];
  const provider = new OpenAICompatibleManagedProvider(
    "https://provider.invalid/v1",
    "test-key",
    "test-model",
    async (_input, init) => {
      captured = JSON.parse(String(init?.body)) as Record<string, unknown>;
      const encoder = new TextEncoder();
      const body = new ReadableStream<Uint8Array>({
        start(controller) {
          controller.enqueue(encoder.encode(
            'data: {"choices":[{"delta":{"content":"已分析"}}]}\n\n',
          ));
          controller.enqueue(encoder.encode(
            'data: {"choices":[{"delta":{"content":"可见关键帧。"},"finish_reason":"stop"}],"usage":{"prompt_tokens":4,"completion_tokens":3}}\n\n',
          ));
          controller.enqueue(encoder.encode("data: [DONE]\n\n"));
          controller.close();
        },
      });
      return new Response(body, {
        status: 200,
        headers: { "content-type": "text/event-stream" },
      });
    },
  );

  const step = await provider.run(
    job,
    [],
    [
      { id: "current-image-0", contentType: "image/jpeg", url: "https://signed.invalid/frame.jpg" },
      { id: "unused-video", contentType: "video/mp4", url: "https://signed.invalid/original.mp4" },
    ],
    async (delta) => {
      deltas.push(delta);
    },
  );

  const messages = captured?.messages as Record<string, unknown>[];
  const content = messages[1]?.content as Record<string, unknown>[];
  assert.equal(messages[0]?.content, "统一系统提示词");
  const tools = captured?.tools as Record<string, unknown>[];
  assert.match(JSON.stringify(tools), /统一 search_exercises 定义/);
  assert.equal(captured?.tool_choice, "auto");
  assert.equal(captured?.parallel_tool_calls, true);
  assert.equal(
    content.filter((part) => part.type === "image_url").length,
    1,
  );
  assert.match(
    String(content[0]?.text),
    /关键帧不足以证明完整动作轨迹/,
  );
  assert.doesNotMatch(JSON.stringify(captured), /original\.mp4/);
  assert.equal(captured?.stream, true);
  assert.deepEqual(deltas, ["已分析", "可见关键帧。"]);
  assert.deepEqual(step, {
    kind: "completed",
    answer: "已分析可见关键帧。",
    usage: { input: 4, output: 3 },
  });
});

test("managed provider streams reasoning separately from answer text", async () => {
  const store = new InMemorySomaStore();
  const job = await store.submitJob({
    deviceID: randomUUID(),
    input: makeJobInput(),
    bodyDigest: sha256("reasoning-stream"),
    now: new Date(),
  });
  let captured: Record<string, unknown> | undefined;
  const provider = new OpenAICompatibleManagedProvider(
    "https://dashscope.aliyuncs.com/compatible-mode/v1",
    "test-key",
    "qwen3.5-plus",
    async (_input, init) => {
      captured = JSON.parse(String(init?.body)) as Record<string, unknown>;
      const encoder = new TextEncoder();
      const body = new ReadableStream<Uint8Array>({
        start(controller) {
          controller.enqueue(encoder.encode(
            'data: {"choices":[{"delta":{"reasoning_content":"","analysis":"分析中。"}}]}\n\n',
          ));
          controller.enqueue(encoder.encode(
            'data: {"choices":[{"delta":{"content":"答案。"},"finish_reason":"stop"}]}\n\n',
          ));
          controller.enqueue(encoder.encode("data: [DONE]\n\n"));
          controller.close();
        },
      });
      return new Response(body, {
        status: 200,
        headers: { "content-type": "text/event-stream" },
      });
    },
  );
  const text: string[] = [];
  const reasoning: string[] = [];

  const step = await provider.run(
    job,
    [],
    [],
    async (delta) => {
      text.push(delta);
    },
    async (delta) => {
      reasoning.push(delta);
    },
  );

  assert.deepEqual(reasoning, ["分析中。"]);
  assert.deepEqual(text, ["答案。"]);
  assert.equal(captured?.enable_thinking, false);
  assert.deepEqual(step, {
    kind: "completed",
    answer: "答案。",
    usage: {},
  });
});

test("managed provider normalizes non-stream reasoning aliases", async () => {
  const store = new InMemorySomaStore();
  const job = await store.submitJob({
    deviceID: randomUUID(),
    input: makeJobInput(),
    bodyDigest: sha256("reasoning-json"),
    now: new Date(),
  });
  const provider = new OpenAICompatibleManagedProvider(
    "https://provider.invalid/v1",
    "test-key",
    "test-model",
    async () =>
      new Response(JSON.stringify({
        choices: [{
          message: {
            reasoning_content: "",
            analysis: "先分析事实",
            content: "再给答案",
          },
        }],
      }), {
        status: 200,
        headers: { "content-type": "application/json" },
      }),
  );
  const text: string[] = [];
  const reasoning: string[] = [];

  const step = await provider.run(
    job,
    [],
    [],
    async (delta) => {
      text.push(delta);
    },
    async (delta) => {
      reasoning.push(delta);
    },
  );

  assert.deepEqual(reasoning, ["先分析事实"]);
  assert.deepEqual(text, ["再给答案"]);
  assert.equal(step.kind, "completed");
});

test("remote tool continuation replays assistant reasoning after worker replacement", async () => {
  const store = new InMemorySomaStore();
  const input = makeJobInput({ allowedRemoteTools: ["load_skill"] });
  input.modelInput.skills = [{
    id: "training_plan",
    content: "设备提交的训练计划 Skill",
  }];
  const job = await store.submitJob({
    deviceID: randomUUID(),
    input,
    bodyDigest: sha256("remote-reasoning-continuation"),
    now: new Date(),
  });
  const requestBodies: Record<string, unknown>[] = [];
  let requestCount = 0;
  const provider = new OpenAICompatibleManagedProvider(
    "https://provider.invalid/v1",
    "test-key",
    "test-model",
    async (_request, init) => {
      requestBodies.push(
        JSON.parse(String(init?.body)) as Record<string, unknown>,
      );
      requestCount += 1;
      const encoder = new TextEncoder();
      const body = new ReadableStream<Uint8Array>({
        start(controller) {
          if (requestCount === 1) {
            controller.enqueue(encoder.encode(
              `data: ${JSON.stringify({
                choices: [{
                  delta: {
                    reasoning_content: "先判断应加载哪个 Skill。",
                    tool_calls: [{
                      index: 0,
                      id: "call_reasoning_skill",
                      function: {
                        name: "load_skill",
                        arguments: JSON.stringify({ skill_id: "training_plan" }),
                      },
                    }],
                  },
                }],
              })}\n\n`,
            ));
          } else {
            controller.enqueue(encoder.encode(
              'data: {"choices":[{"delta":{"content":"已完成。"},"finish_reason":"stop"}]}\n\n',
            ));
          }
          controller.enqueue(encoder.encode("data: [DONE]\n\n"));
          controller.close();
        },
      });
      return new Response(body, {
        status: 200,
        headers: { "content-type": "text/event-stream" },
      });
    },
  );

  const firstWorker = new AgentWorker(store, provider, "reasoning-worker-1");
  assert.equal((await firstWorker.runOnce())?.state, "queued");
  const firstEvents = await store.events(job.id, 0, 100);
  const firstModelCompletion = firstEvents.find((event) =>
    event.kind === "model" && event.phase === "completed"
  );
  assert.equal(
    firstModelCompletion?.payload.reasoningText,
    "先判断应加载哪个 Skill。",
  );

  const replacementWorker = new AgentWorker(
    store,
    provider,
    "reasoning-worker-2",
  );
  assert.equal((await replacementWorker.runOnce())?.state, "completed");
  const continuationMessages = requestBodies[1]?.messages as
    | Record<string, unknown>[]
    | undefined;
  const assistant = continuationMessages?.find((message) =>
    message.role === "assistant"
  );
  assert.equal(
    assistant?.reasoning_content,
    "先判断应加载哪个 Skill。",
  );
  assert.equal(
    (assistant?.tool_calls as { id?: string }[] | undefined)?.[0]?.id,
    "call_reasoning_skill",
  );
});

test("managed provider extra config defaults and validation stay provider-specific", () => {
  assert.deepEqual(
    defaultProviderExtraConfig("https://openrouter.ai/api/v1", "provider/model"),
    { reasoning: { enabled: false } },
  );
  assert.deepEqual(
    parseProviderExtraConfig('{"reasoning":{"enabled":true},"top_k":32}'),
    { reasoning: { enabled: true }, top_k: 32 },
  );
  assert.throws(() => parseProviderExtraConfig('{"stream":false}'));
  assert.throws(() => parseProviderExtraConfig("[]"));
});

test("explicit direct-video capability sends video without duplicate frames", async () => {
  const store = new InMemorySomaStore();
  const job = await store.submitJob({
    deviceID: randomUUID(),
    input: makeJobInput({
      modelInput: makeModelInput(["current-video-0"]),
    }),
    bodyDigest: sha256("direct-video"),
    now: new Date(),
  });
  let captured: Record<string, unknown> | undefined;
  const provider = new OpenAICompatibleManagedProvider(
    "https://provider.invalid/v1",
    "test-key",
    "qwen3-vl-plus",
    async (_input, init) => {
      captured = JSON.parse(String(init?.body)) as Record<string, unknown>;
      const body = new ReadableStream<Uint8Array>({
        start(controller) {
          controller.enqueue(new TextEncoder().encode(
            'data: {"choices":[{"delta":{"content":"完整视频结果"},"finish_reason":"stop"}]}\n\n',
          ));
          controller.close();
        },
      });
      return new Response(body, {
        status: 200,
        headers: { "content-type": "text/event-stream" },
      });
    },
    undefined,
    true,
  );

  await provider.run(job, [], [
    { id: "current-video-0", contentType: "video/mp4", url: "https://signed.invalid/video.mp4" },
    { id: "unused-frame", contentType: "image/jpeg", url: "https://signed.invalid/frame.jpg" },
  ]);

  const messages = captured?.messages as Record<string, unknown>[];
  const content = messages[1]?.content as Record<string, unknown>[];
  assert.equal(content.filter((part) => part.type === "video_url").length, 1);
  assert.equal(content.filter((part) => part.type === "image_url").length, 0);
  assert.match(JSON.stringify(captured), /video\.mp4/);
  assert.doesNotMatch(JSON.stringify(captured), /frame\.jpg/);
  assert.ok(job.input);
  job.input.modelInput.messages.push(
    { role: "assistant", text: "已查看", mediaIDs: [] },
    { role: "user", text: "继续查看之前的视频", mediaIDs: [] },
  );
  await provider.run(job, [{
    id: randomUUID(), jobID: job.id, sequence: 1, kind: "model", phase: "completed",
    payloadVersion: 1, payload: {}, createdAt: new Date(),
  }], [
    { id: "current-video-0", contentType: "video/mp4", url: "https://signed.invalid/video.mp4" },
  ]);
  const continued = captured?.messages as Record<string, unknown>[];
  assert.match(JSON.stringify(continued[1]), /video\.mp4/);
  assert.doesNotMatch(JSON.stringify(captured), /"fps"/);
});

test("transient remote video errors preserve the complete file across retries", async () => {
  const store = new InMemorySomaStore();
  const directJob = await store.submitJob({
    deviceID: randomUUID(),
    input: makeJobInput({
      mediaMode: "direct_video",
      requestAttempt: 1,
      modelInput: makeModelInput(["current-video-0", "current-video-frame-0"]),
    }),
    bodyDigest: sha256("direct-video-failure"),
    now: new Date(),
  });
  const capturedBodies: Record<string, unknown>[] = [];
  const retryDelays: number[] = [];
  const directProvider = new OpenAICompatibleManagedProvider(
    "https://provider.invalid/v1",
    "test-key",
    "qwen3-vl-plus",
    async (_input, init) => {
      capturedBodies.push(JSON.parse(String(init?.body)) as Record<string, unknown>);
      if (capturedBodies.length <= modelStepRetryDelaysSeconds.length) {
        return new Response("unavailable", { status: 503 });
      }
      const body = new ReadableStream<Uint8Array>({
        start(controller) {
          controller.enqueue(new TextEncoder().encode(
            'data: {"choices":[{"delta":{"content":"完整视频结果"},"finish_reason":"stop"}]}\n\n',
          ));
          controller.close();
        },
      });
      return new Response(body, {
        status: 200,
        headers: { "content-type": "text/event-stream" },
      });
    },
    async (seconds) => {
      retryDelays.push(seconds);
    },
    true,
  );

  const step = await directProvider.run(directJob, [], [
    { id: "current-video-0", contentType: "video/mp4", url: "https://signed.invalid/video.mp4" },
    { id: "current-video-frame-0", contentType: "image/jpeg", url: "https://signed.invalid/frame.jpg" },
  ]);

  assert.equal(capturedBodies.length, 4);
  assert.deepEqual(retryDelays, [1, 2, 4]);
  assert.deepEqual(step, {
    kind: "completed",
    answer: "完整视频结果",
    usage: {},
  });
  assert.match(JSON.stringify(capturedBodies[0]), /video\.mp4/);
  assert.doesNotMatch(JSON.stringify(capturedBodies[0]), /frame\.jpg/);
  for (const body of capturedBodies.slice(1)) {
    assert.doesNotMatch(JSON.stringify(body), /frame\.jpg/);
    assert.match(JSON.stringify(body), /video\.mp4/);
  }
});

test("unsupported full video and legacy keyframe jobs fail before provider requests", async () => {
  const store = new InMemorySomaStore();
  let calls = 0;
  const provider = new OpenAICompatibleManagedProvider(
    "https://provider.invalid/v1", "test-key", "text-model",
    async () => { calls += 1; return new Response("unexpected"); },
    undefined, false,
  );
  for (const mediaMode of ["direct_video", "keyframes"] as const) {
    const job = await store.submitJob({
      deviceID: randomUUID(),
      input: makeJobInput({ mediaMode, modelInput: makeModelInput(["current-video-0"]) }),
      bodyDigest: sha256(mediaMode), now: new Date(),
    });
    await assert.rejects(provider.run(job, [], [
      { id: "current-video-0", contentType: "video/mp4", url: "https://signed.invalid/video.mp4" },
    ]), /完整视频/);
  }
  assert.equal(calls, 0);
});

test("remote model step stops after the third retry", async () => {
  const store = new InMemorySomaStore();
  const job = await store.submitJob({
    deviceID: randomUUID(),
    input: makeJobInput(),
    bodyDigest: sha256("remote-retry-exhausted"),
    now: new Date(),
  });
  let calls = 0;
  const retryDelays: number[] = [];
  const provider = new OpenAICompatibleManagedProvider(
    "https://provider.invalid/v1",
    "test-key",
    "test-model",
    async () => {
      calls += 1;
      return new Response("unavailable", { status: 503 });
    },
    async (seconds) => {
      retryDelays.push(seconds);
    },
  );

  await assert.rejects(provider.run(job, [], []));
  assert.equal(calls, 4);
  assert.deepEqual(retryDelays, [1, 2, 4]);
});

test("HTTP idempotent submission returns one job and no body log surface", async () => {
  const store = new InMemorySomaStore();
  const now = new Date("2026-07-31T00:00:00Z");
  const identity = new DeviceIdentityService(
    store,
    "test-secret-that-is-at-least-thirty-two-characters",
    new AllowDevelopmentAttestation(),
  );
  const device = await registerDevice(store, identity, now);
  const server = createSomaServer({
    store,
    identity,
    objects: new InMemoryObjectStore(),
    tokenCipher: new TokenCipher(Buffer.alloc(32, 7).toString("base64")),
    now: () => now,
  });
  servers.push(server);
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  const port = (server.address() as AddressInfo).port;
  const input = makeJobInput();
  const body = Buffer.from(JSON.stringify(input));
  const first = await signedFetch(
    `http://127.0.0.1:${port}/v1/agent-jobs`,
    body,
    device,
    now,
    input.clientJobID,
  );
  const second = await signedFetch(
    `http://127.0.0.1:${port}/v1/agent-jobs`,
    body,
    device,
    now,
    input.clientJobID,
  );
  const firstJSON = (await first.json()) as { id: string };
  const secondJSON = (await second.json()) as { id: string };

  assert.equal(first.status, 201);
  assert.equal(second.status, 201);
  assert.equal(firstJSON.id, secondJSON.id);
});

test("authenticated feedback sends exact text and media then deletes upload", async () => {
  const store = new InMemorySomaStore();
  const now = new Date("2026-08-09T00:00:00Z");
  const identity = new DeviceIdentityService(
    store,
    "test-secret-that-is-at-least-thirty-two-characters",
    new AllowDevelopmentAttestation(),
  );
  const device = await registerDevice(store, identity, now);
  const content = Buffer.from("synthetic feedback image");
  const uploadID = randomUUID();
  const objectKey = `temporary/${uploadID}`;
  await store.saveUpload({
    id: uploadID,
    deviceID: device.id,
    contentType: "image/png",
    expectedBytes: content.length,
    expectedDigest: sha256(content),
    objectKey,
    createdAt: now,
  });
  await store.completeUpload(
    device.id,
    uploadID,
    content.length,
    sha256(content),
    now,
  );
  const objects = new FeedbackObjectStore(
    new Map([[objectKey, content]]),
  );
  const feedback = new CapturingFeedbackProvider();
  const server = createSomaServer({
    store,
    identity,
    objects,
    feedback,
    tokenCipher: new TokenCipher(Buffer.alloc(32, 7).toString("base64")),
    now: () => now,
  });
  servers.push(server);
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  const port = (server.address() as AddressInfo).port;
  const feedbackID = randomUUID();
  const body = Buffer.from(JSON.stringify({
    feedbackID,
    protocolVersion: 1,
    message: "  这是虚构反馈。  ",
    uploadIDs: [uploadID],
  }));
  const response = await signedFetch(
    `http://127.0.0.1:${port}/v1/feedback`,
    body,
    device,
    now,
    feedbackID,
  );
  const result = (await response.json()) as {
    feedbackID: string;
    accepted: boolean;
  };

  assert.equal(response.status, 201);
  assert.equal(result.feedbackID, feedbackID);
  assert.equal(result.accepted, true);
  assert.equal(feedback.inputs.length, 1);
  assert.equal(feedback.inputs[0]?.message, "这是虚构反馈。");
  assert.equal(
    feedback.inputs[0]?.idempotencyKey,
    `feedback/${device.id}/${feedbackID}`,
  );
  assert.equal(feedback.inputs[0]?.attachments[0]?.filename, "feedback-1.png");
  assert.deepEqual(feedback.inputs[0]?.attachments[0]?.content, content);
  assert.deepEqual(objects.deletedKeys, [objectKey]);
  assert.equal((await store.getUploads(device.id, [uploadID])).length, 0);
});

test("Gmail feedback delivery refreshes OAuth and sends from the fixed mailbox", async () => {
  let capturedTokenBody = "";
  let capturedHeaders: Record<string, string | string[] | undefined> = {};
  let capturedMessage = Buffer.alloc(0);
  const deliveryServer = createHTTPServer(async (request, response) => {
    const chunks: Buffer[] = [];
    for await (const chunk of request) {
      chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
    }
    if (request.url === "/token") {
      capturedTokenBody = Buffer.concat(chunks).toString("utf8");
      response.writeHead(200, { "content-type": "application/json" });
      response.end('{"access_token":"gmail-access-token"}');
      return;
    }
    capturedHeaders = request.headers;
    capturedMessage = Buffer.concat(chunks);
    response.writeHead(200, { "content-type": "application/json" });
    response.end('{"id":"gmail-message-id"}');
  });
  servers.push(deliveryServer);
  await new Promise<void>((resolve) =>
    deliveryServer.listen(0, "127.0.0.1", resolve)
  );
  const port = (deliveryServer.address() as AddressInfo).port;
  const provider = new GmailFeedbackEmailProvider(
    "test-client-id",
    "test-client-secret",
    "test-refresh-token",
    `http://127.0.0.1:${port}/token`,
    `http://127.0.0.1:${port}/send?uploadType=media`,
  );

  const input: FeedbackEmailInput = {
    idempotencyKey: "feedback/device/id",
    message: "虚构反馈",
    attachments: [{
      filename: "feedback-1.jpg",
      contentType: "image/jpeg",
      content: Buffer.from("image"),
    }],
  };
  await provider.send(input);

  const tokenForm = new URLSearchParams(capturedTokenBody);
  assert.equal(tokenForm.get("client_id"), "test-client-id");
  assert.equal(tokenForm.get("client_secret"), "test-client-secret");
  assert.equal(tokenForm.get("refresh_token"), "test-refresh-token");
  assert.equal(tokenForm.get("grant_type"), "refresh_token");
  assert.equal(capturedHeaders.authorization, "Bearer gmail-access-token");
  assert.equal(capturedHeaders["content-type"], "message/rfc822");
  const mime = capturedMessage.toString("utf8");
  assert.match(mime, new RegExp(`^From: ${feedbackSender}\\r$`, "m"));
  assert.match(mime, new RegExp(`^To: ${feedbackRecipient}\\r$`, "m"));
  assert.match(mime, /^Subject: =\?UTF-8\?B\?.+\?=\r$/m);
  assert.match(mime, /filename="feedback-1.jpg"/);
  assert.ok(mime.includes(Buffer.from("虚构反馈").toString("base64")));
  assert.ok(mime.includes(Buffer.from("image").toString("base64")));
  assert.deepEqual(buildGmailMessage(input), capturedMessage);
});

test("migration defines database uniqueness and transactional outbox", async () => {
  const migration = await readFile(
    new URL("../migrations/001_initial.sql", import.meta.url),
    "utf8",
  );

  assert.match(migration, /UNIQUE \(device_id, client_job_id\)/);
  assert.match(migration, /UNIQUE \(job_id, sequence\)/);
  assert.match(migration, /UNIQUE \(job_id, tool_call_id\)/);
  assert.match(migration, /CREATE TABLE transactional_outbox/);
  assert.doesNotMatch(migration, /user_api_key|authorization_header/i);
});

test("performance migration indexes cleanup and erasure paths without duplicate cursor index", async () => {
  const migration = await readFile(
    new URL("../migrations/002_performance_indexes.sql", import.meta.url),
    "utf8",
  );

  assert.match(migration, /request_nonces \(expires_at\)/);
  assert.match(migration, /device_registration_challenges \(expires_at\)/);
  assert.match(migration, /devices \(revoked_at\)[\s\S]*WHERE revoked_at IS NOT NULL/);
  assert.match(migration, /activity_tokens \(device_id\)/);
  assert.match(migration, /transactional_outbox \(aggregate_id\)/);
  assert.match(migration, /DROP INDEX IF EXISTS agent_events_cursor_idx/);
  assert.doesNotMatch(migration, /agent_tool_requests \(expires_at\)/);
});

function makeJobInput(
  overrides: Partial<AgentJobInput> = {},
): AgentJobInput {
  const allowedRemoteTools = overrides.allowedRemoteTools ?? [];
  const allowedDeviceTools = overrides.allowedDeviceTools ?? [];
  const input: AgentJobInput = {
    clientJobID: randomUUID(),
    turnID: randomUUID(),
    sessionID: randomUUID(),
    protocolVersion: 1,
    modelInput: overrides.modelInput ?? makeModelInput(
      [],
      [...allowedRemoteTools, ...allowedDeviceTools],
    ),
    mediaBindings: [],
    uploadIDs: [],
    mediaMode: "text",
    requestAttempt: 1,
    allowedRemoteTools,
    allowedDeviceTools,
    allowedDeviceToolSchemas: allowedDeviceTools.map((name) => ({
      name,
      schemaVersion: testToolSchemaVersion(name),
    })),
    liveActivityEnabled: true,
    ...overrides,
  };
  return input;
}

function makeModelInput(
  mediaIDs: string[] = [],
  toolNames: string[] = [],
): AgentJobInput["modelInput"] {
  return {
    schemaVersion: 2,
    messages: [
      { role: "system", text: "统一系统提示词", mediaIDs: [] },
      {
        role: "user",
        text: "[SOMA CURRENT TURN v1]\n虚构远程任务\n关键帧不足以证明完整动作轨迹。",
        mediaIDs,
      },
    ],
    skills: [{ id: "training_plan", content: "自定义训练计划 Skill" }],
    tools: toolNames.map((name) => ({
      name,
      schemaVersion: testToolSchemaVersion(name),
      definition: {
        type: "function",
        function: {
          name,
          description: `统一 ${name} 定义`,
          parameters: testToolParameters(name),
        },
      },
    })),
    activeTools: toolNames,
    runtime: {
      toolChoice: "auto",
      parallelToolCalls: true,
      maxSteps: 100,
      deadlines: {
        textTTFT: 20,
        imageTTFT: 40,
        directVideoTTFT: 60,
        textLoopTotal: 180,
        imageLoopTotal: 300,
        videoLoopTotal: 600,
      },
    },
  };
}

function testToolSchemaVersion(name: string): number {
  if (name === "ask_user_questions") return 1;
  if ([
    "get_program",
    "create_program",
    "update_program",
    "create_exercise",
    "create_workout",
  ].includes(name)) {
    return 3;
  }
  return 2;
}

function testToolParameters(name: string): Record<string, unknown> {
  if (name === "ask_user_questions") return deviceToolRegistry.get(name)!.parameters;
  if (name === "get_program") {
    return {
      type: "object",
      properties: { program_id: { type: "integer" } },
      required: ["program_id"],
      additionalProperties: false,
    };
  }
  if (["create_program", "update_program"].includes(name)) {
    return {
      type: "object",
      properties: {
        ...(name === "create_program"
          ? { program_name: { type: "string" } }
          : { program_id: { type: "integer" } }),
        schedule_hint: { type: "string" },
        template_exercises: {
          type: "array",
          items: {
            type: "object",
            properties: {
              exercise_id: { type: "integer" },
              order: { type: "integer" },
              laterality: { type: "string", enum: ["none", "both", "left", "right"] },
              set_prescriptions: {
                type: "array",
                items: {
                  type: "object",
                  properties: {
                    order: { type: "integer" },
                    kind: { type: "string", enum: ["warmup", "working"] },
                    target_kind: { type: "string", enum: ["repetitions", "duration"] },
                    target_reps: { type: "integer" },
                    target_duration_seconds: { type: "integer" },
                  },
                  required: ["order", "kind", "target_kind"],
                  additionalProperties: false,
                },
              },
            },
            required: ["exercise_id", "order", "laterality", "set_prescriptions"],
            additionalProperties: false,
          },
        },
      },
      required: [
        name === "create_program" ? "program_name" : "program_id",
        "template_exercises",
      ],
      additionalProperties: false,
    };
  }
  if (name === "create_workout") {
    return {
      type: "object",
      properties: {
        workouts: {
          type: "array",
          items: {
            type: "object",
            properties: { exercise_id: { type: "integer" } },
            required: ["exercise_id"],
            additionalProperties: false,
          },
        },
      },
      required: ["workouts"],
      additionalProperties: false,
    };
  }
  if (name === "search_exercises") {
    return {
      type: "object",
      properties: {
        query: { type: "string" },
        limit: { type: "integer" },
      },
      required: ["query"],
      additionalProperties: false,
    };
  }
  if (name === "update_meal") {
    return {
      type: "object",
      properties: {
        record_id: { type: "integer" },
        protein: { type: "number" },
        items: {
          type: "array",
          items: {
            type: "object",
            properties: {
              name: { type: "string" },
              fat: { type: "number" },
            },
            required: ["name"],
            additionalProperties: false,
          },
        },
      },
      required: ["record_id"],
      additionalProperties: false,
    };
  }
  if (name === "load_skill") {
    return {
      type: "object",
      properties: { skill_id: { type: "string" } },
      required: ["skill_id"],
    };
  }
  return { type: "object", properties: {} };
}

function validPlanV3Set(): Record<string, unknown> {
  return {
    order: 1,
    kind: "working",
    target_kind: "repetitions",
    target_reps: 8,
    left_weight_kg: 20,
    right_weight_kg: 22.5,
  };
}

function validPlanV3Exercise(): Record<string, unknown> {
  return {
    exercise_id: 7,
    order: 1,
    laterality: "both",
    target_rest_seconds: 90,
    rest_between_sides_seconds: 15,
    set_prescriptions: [validPlanV3Set()],
  };
}

function validPlanV3Arguments(): Record<string, unknown> {
  return {
    program_name: "虚构逐组计划",
    overview: "左右独立，保持缺失事实为空。",
    schedule_hint: "每周两次",
    template_exercises: [validPlanV3Exercise()],
  };
}

async function registerDevice(
  store: InMemorySomaStore,
  identity: DeviceIdentityService,
  now: Date,
) {
  const keys = generateKeyPairSync("ec", {
    namedCurve: "prime256v1",
  });
  const id = randomUUID();
  const challenge = await identity.createChallenge(now);
  const timestamp = Math.floor(now.getTime() / 1_000);
  const signed = [
    challenge.challenge,
    id,
    "top.hedon.soma",
    "1",
    String(timestamp),
  ].join("\n");
  const tokens = await identity.register(
    {
      challengeID: challenge.challengeID,
      deviceID: id,
      publicKeyPem: keys.publicKey.export({
        type: "spki",
        format: "pem",
      }).toString(),
      signature: sign(
        "sha256",
        Buffer.from(signed),
        keys.privateKey,
      ).toString("base64"),
      timestamp,
      protocolVersion: 1,
    },
    now,
  );
  return {
    id,
    privateKey: keys.privateKey,
    accessToken: tokens.accessToken,
  };
}

async function signedFetch(
  rawURL: string,
  body: Buffer,
  device: Awaited<ReturnType<typeof registerDevice>>,
  now: Date,
  idempotencyKey: string,
) {
  const url = new URL(rawURL);
  const timestamp = String(Math.floor(now.getTime() / 1_000));
  const nonce = randomUUID();
  const digest = sha256(body);
  const canonical = [
    "POST",
    `${url.pathname}${url.search}`,
    timestamp,
    nonce,
    digest,
  ].join("\n");
  return fetch(url, {
    method: "POST",
    headers: {
      authorization: `Bearer ${device.accessToken}`,
      "content-type": "application/json",
      "idempotency-key": idempotencyKey,
      "x-soma-device-id": device.id,
      "x-soma-timestamp": timestamp,
      "x-soma-nonce": nonce,
      "x-soma-body-sha256": digest,
      "x-soma-signature": sign(
        "sha256",
        Buffer.from(canonical),
        device.privateKey,
      ).toString("base64"),
    },
    body,
  });
}

class FeedbackObjectStore extends InMemoryObjectStore {
  constructor(private readonly contents: Map<string, Buffer>) {
    super();
  }

  override async readObject(objectKey: string): Promise<Buffer> {
    const content = this.contents.get(objectKey);
    assert.ok(content);
    return content;
  }
}

class CapturingFeedbackProvider implements FeedbackEmailProvider {
  readonly inputs: FeedbackEmailInput[] = [];

  async send(input: FeedbackEmailInput): Promise<void> {
    this.inputs.push(input);
  }
}

test("explicit video rejection switches once to associated fallback images", async () => {
  const store = new InMemorySomaStore();
  const modelInput = makeModelInput(["current-video-0", "current-image-0"]);
  Object.assign(modelInput, { videoFallbacks: [{
    videoID: "current-video-0", frameIDs: Array.from({ length: 8 }, (_, index) => `backup-${index}`),
    timestampsSeconds: Array.from({ length: 8 }, (_, index) => index * 1.96 / 7), durationSeconds: 2,
  }] });
  const job = await store.submitJob({
    deviceID: randomUUID(), input: makeJobInput({ modelInput, mediaMode: "direct_video" }),
    bodyDigest: sha256("fictional-fallback"), now: new Date(),
  });
  const requests: Record<string, unknown>[] = [];
  const provider = new OpenAICompatibleManagedProvider(
    "https://provider.invalid/v1", "fixture", "fixture", async (_input, init) => {
      requests.push(JSON.parse(String(init?.body)) as Record<string, unknown>);
      if (requests.length === 1) return new Response(JSON.stringify({ error: {
        message: "unknown variant `video_url`, expected `text`, `image_url`, `file`",
      } }), { status: 400 });
      return new Response(JSON.stringify({ choices: [{ message: { content: "虚构画面分析结果" } }] }), {
        status: 200, headers: { "content-type": "application/json" },
      });
    }, async () => assert.fail("capability rejection must not use transient backoff"), true,
  );
  const result = await provider.run(job, [], [
    { id: "current-video-0", contentType: "video/mp4", url: "https://signed.invalid/clip.mp4" },
    { id: "current-image-0", contentType: "image/jpeg", url: "https://signed.invalid/photo.jpg" },
    ...Array.from({ length: 8 }, (_, index) => ({ id: `backup-${index}`, contentType: "image/jpeg",
      url: `https://signed.invalid/frame${index}.jpg`, byteLength: 100 })),
  ].map((value) => value));
  assert.equal(result.kind, "completed");
  assert.equal(requests.length, 2);
  assert.match(JSON.stringify(requests[0]), /video_url/);
  assert.doesNotMatch(JSON.stringify(requests[0]), /frame0.jpg/);
  assert.doesNotMatch(JSON.stringify(requests[1]), /video_url/);
  assert.match(JSON.stringify(requests[1]), /frame0.jpg/);
  assert.match(JSON.stringify(requests[1]), /frame1.jpg/);
  assert.match(JSON.stringify(requests[1]), /photo.jpg/);
});

test("video fallback classifier excludes transient, auth, size, and nonvideo errors", () => {
  for (const status of [400, 415, 422]) assert.equal(explicitlyRejectsVideo(status, "unknown variant video_url"), true);
  for (const status of [401, 403, 408, 429, 500, 503]) assert.equal(explicitlyRejectsVideo(status, "unsupported video_url"), false);
  for (const text of ["invalid request", "video_url exceeds size limit", "unsupported image_url", "video_url must be a valid URL"]) {
    assert.equal(explicitlyRejectsVideo(400, text), false);
  }
});

test("fallback manifest rejects unrelated frames, duplicate IDs, invalid time and unbounded counts", () => {
  const input = makeModelInput(["video", "photo"]);
  const valid = { videoID: "video", frameIDs: Array.from({ length: 8 }, (_, index) => `frame${index}`),
    timestampsSeconds: Array.from({ length: 8 }, (_, index) => index * 1.96 / 7), durationSeconds: 2 };
  assert.equal(parseVideoFallbacks([valid], input.messages).length, 1);
  for (const bad of [
    { ...valid, videoID: "missing" }, { ...valid, frameIDs: ["photo", ...valid.frameIDs.slice(1)] },
    { ...valid, frameIDs: ["frame1", ...valid.frameIDs.slice(1)] }, { ...valid, timestampsSeconds: [...valid.timestampsSeconds.slice(0, 7), 2] },
    { ...valid, timestampsSeconds: [1, ...valid.timestampsSeconds.slice(1)] }, { ...valid, durationSeconds: Infinity },
    { ...valid, frameIDs: ["frame0"] },
  ]) assert.throws(() => parseVideoFallbacks([bad], input.messages));
  assert.throws(() => parseVideoFallbacks([valid, valid], input.messages));
});

function fallbackFixtureInput(): AgentJobInput {
  const modelInput = makeModelInput(["video"]);
  modelInput.messages.push({ role: "assistant", text: "先前的回复", mediaIDs: [] },
    { role: "user", text: "继续看之前的视频", mediaIDs: [] });
  modelInput.videoFallbacks = [{ videoID: "video", frameIDs: Array.from({ length: 8 }, (_, index) => `f${index}`), timestampsSeconds: Array.from({ length: 8 }, (_, index) => index * 1.96 / 7), durationSeconds: 2 }];
  return makeJobInput({ modelInput, mediaMode: "direct_video" });
}

function fallbackFixtureMedia() {
  return [
    { id: "video", contentType: "video/mp4", url: "https://signed.invalid/video.mp4", byteLength: 200 },
    ...Array.from({ length: 8 }, (_, index) => ({ id: `f${index}`, contentType: "image/jpeg",
      url: `https://signed.invalid/f${index}.jpg`, byteLength: 100 })),
  ];
}

test("persisted video fallback survives provider restart with prior tool results intact", async () => {
  const store = new InMemorySomaStore();
  const job = await store.submitJob({ deviceID: randomUUID(), input: fallbackFixtureInput(), bodyDigest: sha256("restore-frames"), now: new Date() });
  let count = 0;
  const provider = new OpenAICompatibleManagedProvider("https://provider.invalid/v1", "fixture", "fixture", async () => {
    count += 1;
    return count === 1 ? new Response("unsupported video_url", { status: 400 })
      : new Response(JSON.stringify({ choices: [{ message: { content: "虚构结果" } }] }));
  }, undefined, true);
  let savedMode: AgentEvent | undefined;
  await provider.run(job, [], fallbackFixtureMedia(), undefined, undefined, async (frameCount) => {
    assert.equal(frameCount, 8);
    savedMode = { id: randomUUID(), jobID: job.id, sequence: 1, kind: "model", phase: "updated",
      payloadVersion: 1, payload: { mediaMode: "keyframes", fallbackReason: "video_input_unsupported", frameCount }, createdAt: new Date() };
  });
  assert.ok(savedMode);
  const history: AgentEvent[] = [savedMode, {
    id: randomUUID(), jobID: job.id, sequence: 2, kind: "model", phase: "completed", payloadVersion: 1,
    payload: { assistantText: "已经保存", toolCalls: [{ id: "saved-call", type: "function", function: { name: "create_workout", arguments: "{}" } }] }, createdAt: new Date(),
  }, {
    id: randomUUID(), jobID: job.id, sequence: 3, kind: "tool", phase: "completed", payloadVersion: 1,
    payload: { toolCallID: "saved-call", result: { record_id: 9, saved: true } }, createdAt: new Date(),
  }];
  let resumed = 0;
  const restarted = new OpenAICompatibleManagedProvider("https://provider.invalid/v1", "fixture", "fixture", async (_url, init) => {
    resumed += 1;
    const body = String(init?.body);
    assert.doesNotMatch(body, /video_url/);
    assert.match(body, /f0.jpg/);
    assert.match(body, /f1.jpg/);
    assert.match(body, /saved-call/);
    assert.match(body, /record_id/);
    return new Response(JSON.stringify({ choices: [{ message: { content: "继续解释已保存结果" } }] }));
  }, undefined, true);
  await restarted.run(job, history, fallbackFixtureMedia(), undefined, undefined, async () => assert.fail("fallback notice must not repeat"));
  assert.equal(resumed, 1);
});

test("missing or oversized fallback never removes video and proceeds as text", async () => {
  const store = new InMemorySomaStore();
  const job = await store.submitJob({ deviceID: randomUUID(), input: fallbackFixtureInput(), bodyDigest: sha256("missing-frames"), now: new Date() });
  for (const media of [fallbackFixtureMedia().slice(0, 2), fallbackFixtureMedia().map((item) => ({ ...item, byteLength: 9 * 1024 * 1024 }))]) {
    let count = 0;
    const provider = new OpenAICompatibleManagedProvider("https://provider.invalid/v1", "fixture", "fixture", async () => {
      count += 1;
      return new Response("unsupported video_url", { status: 400 });
    }, undefined, true);
    await assert.rejects(provider.run(job, [], media), /备用画面/);
    assert.equal(count, 1);
  }
});

test("partial provider output prevents fallback and second image rejection stops", async () => {
  const store = new InMemorySomaStore();
  const job = await store.submitJob({ deviceID: randomUUID(), input: fallbackFixtureInput(), bodyDigest: sha256("partial-frames"), now: new Date() });
  let count = 0;
  let partial = "";
  const provider = new OpenAICompatibleManagedProvider("https://provider.invalid/v1", "fixture", "fixture", async () => {
    count += 1;
    let sent = false;
    return new Response(new ReadableStream<Uint8Array>({ pull(controller) {
      if (!sent) {
        sent = true;
        controller.enqueue(new TextEncoder().encode('data: {"choices":[{"delta":{"content":"部分结果"}}]}\n\n'));
      } else controller.error(new Error("unsupported video_url"));
    } }), { headers: { "content-type": "text/event-stream" } });
  }, undefined, true);
  await assert.rejects(provider.run(job, [], fallbackFixtureMedia(), async (text) => { partial += text; }));
  assert.equal(count, 1);
  assert.equal(partial, "部分结果");
  let rejected = 0;
  const noImages = new OpenAICompatibleManagedProvider("https://provider.invalid/v1", "fixture", "fixture", async () => {
    rejected += 1;
    return new Response(rejected === 1 ? "unsupported video_url" : "unsupported image_url", { status: 400 });
  }, undefined, true);
  await assert.rejects(noImages.run(job, [], fallbackFixtureMedia()));
  assert.equal(rejected, 2);
});

test("provider failures preserve actionable categories without leaking raw response", async () => {
  const { providerFailure } = await import("../src/provider-failure.js");
  const cases = [
    [401, "invalid_api_key", "provider_authentication_failed"],
    [429, "insufficient_quota", "provider_quota_exhausted"],
    [429, "rate limit", "provider_rate_limited"],
    [413, "large", "provider_payload_too_large"],
    [400, "context_length_exceeded", "provider_context_exceeded"],
    [400, "unsupported image_url", "provider_vision_unsupported"],
    [404, "model_not_found", "provider_configuration_invalid"],
    [503, "upstream payload", "provider_unavailable"],
  ] as const;
  for (const [status, message, code] of cases) {
    const failure = providerFailure(status, JSON.stringify({ error: message, request_id: "fictional-private-marker" }));
    assert.equal(failure.code, code);
    assert.doesNotMatch(failure.message, /fictional-private-marker|request_id|\{/);
  }
});

test("quota exhaustion waits for user instead of repeating billable requests", async () => {
  const store = new InMemorySomaStore();
  const job = await store.submitJob({ deviceID: randomUUID(), input: makeJobInput(), bodyDigest: sha256("quota"), now: new Date() });
  let count = 0;
  const provider = new OpenAICompatibleManagedProvider("https://provider.invalid/v1", "fixture", "fixture", async () => {
    count += 1;
    return new Response('{"error":{"message":"insufficient_quota"}}', { status: 429 });
  }, async () => assert.fail("quota is not a transient rate limit"));
  await assert.rejects(provider.run(job, [], []), /额度/);
  assert.equal(count, 1);
});

test("answered question tool finishes after device handoff without another provider call", async () => {
  const store = new InMemorySomaStore();
  const deviceID = randomUUID();
  const input = makeJobInput({ allowedDeviceTools: ["ask_user_questions"] });
  const job = await store.submitJob({ deviceID, input, bodyDigest: sha256(JSON.stringify(input)), now: new Date() });
  let calls = 0;
  const provider = {
    async run() {
      calls += 1;
      return {
        kind: "toolCalls" as const, assistantText: "", calls: [{
          toolName: "ask_user_questions", schemaVersion: 1, arguments: {
            questions: [{ id: "goal", question: "想做什么？", options: [{ id: "talk", text: "聊聊恢复" }], allows_custom_input: true }],
          },
        }],
      };
    },
  };
  assert.equal((await new AgentWorker(store, provider).runOnce())?.state, "waitingForDevice");
  const request = (await store.pendingToolRequests(deviceID))[0];
  assert.ok(request);
  const result = { ok: true, code: "user_questions", message: "想做什么？\n- 聊聊恢复" };
  await store.submitToolResult(deviceID, job.id, { toolCallID: request.toolCallID, digest: sha256(JSON.stringify(result)), result }, new Date());
  assert.equal((await new AgentWorker(store, provider, "replacement").runOnce())?.state, "completed");
  assert.equal(calls, 1);
  assert.equal((await store.events(job.id, 0, 100)).at(-1)?.payload.answer, result.message);
});
