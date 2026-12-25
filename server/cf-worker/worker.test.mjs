import assert from "node:assert/strict";
import test from "node:test";
import worker, { MAX_MEDIA_BYTES } from "./src/index.js";

/** In-memory mock implementing the Cloudflare R2Bucket subset used by the worker. */
class MemoryR2Bucket {
  constructor() {
    this.store = new Map();
  }

  async get(key) {
    const entry = this.store.get(key);
    if (!entry) return null;
    return {
      async json() {
        return JSON.parse(new TextDecoder().decode(entry));
      },
      async arrayBuffer() {
        return entry.buffer.slice(
          entry.byteOffset,
          entry.byteOffset + entry.byteLength
        );
      },
    };
  }

  async put(key, value) {
    if (typeof value === "string") {
      this.store.set(key, new TextEncoder().encode(value));
    } else if (value instanceof ArrayBuffer) {
      this.store.set(key, new Uint8Array(value));
    } else if (ArrayBuffer.isView(value)) {
      this.store.set(
        key,
        new Uint8Array(value.buffer, value.byteOffset, value.byteLength)
      );
    } else {
      throw new TypeError("Unsupported value type");
    }
  }
}

const VALID_HASH = "a1b2c3d4e5f60718293a4b5c6d7e8f90";

test("health check and input validation", async () => {
  const env = { REEL_BUCKET: new MemoryR2Bucket() };

  const health = await worker.fetch(new Request("https://sync.test/health"), env);
  assert.equal(health.status, 200);
  assert.equal((await health.json()).status, "ok");

  const badHash = await worker.fetch(
    new Request("https://sync.test/api/sync/not-a-valid-hash/version"),
    env
  );
  assert.equal(badHash.status, 400);
});

test("version, push, and incremental pull flow", async () => {
  const env = { REEL_BUCKET: new MemoryR2Bucket() };

  // Initial version is 0
  const v0Resp = await worker.fetch(
    new Request(`https://sync.test/api/sync/${VALID_HASH}/version`),
    env
  );
  assert.equal(v0Resp.status, 200);
  assert.equal((await v0Resp.json()).version, 0);

  // Push delta #1 (encrypted base64 blob)
  const p1Resp = await worker.fetch(
    new Request(`https://sync.test/api/sync/${VALID_HASH}/push`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ payload: "UkxHMV9lbmNyeXB0ZWRfZGVsdGFfMQ==" }),
    }),
    env
  );
  assert.equal(p1Resp.status, 200);
  assert.equal((await p1Resp.json()).version, 1);

  // Push delta #2
  const p2Resp = await worker.fetch(
    new Request(`https://sync.test/api/sync/${VALID_HASH}/push`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ payload: "UkxHMV9lbmNyeXB0ZWRfZGVsdGFfMg==" }),
    }),
    env
  );
  assert.equal(p2Resp.status, 200);
  assert.equal((await p2Resp.json()).version, 2);

  // Pull since=0 returns both deltas in order
  const fullPull = await worker.fetch(
    new Request(`https://sync.test/api/sync/${VALID_HASH}/pull?since=0`),
    env
  );
  assert.equal(fullPull.status, 200);
  const fullJson = await fullPull.json();
  assert.equal(fullJson.version, 2);
  assert.equal(fullJson.deltas.length, 2);
  assert.equal(fullJson.deltas[0].version, 1);
  assert.equal(fullJson.deltas[1].version, 2);

  // Pull since=1 returns only delta #2
  const incPull = await worker.fetch(
    new Request(`https://sync.test/api/sync/${VALID_HASH}/pull?since=1`),
    env
  );
  const incJson = await incPull.json();
  assert.equal(incJson.version, 2);
  assert.equal(incJson.deltas.length, 1);
  assert.equal(incJson.deltas[0].payload, "UkxHMV9lbmNyeXB0ZWRfZGVsdGFfMg==");
});

test("encrypted media PUT/GET and 500 KB size guard", async () => {
  const env = { REEL_BUCKET: new MemoryR2Bucket() };
  const sampleEnc = new Uint8Array([82, 76, 77, 49, 1, 2, 3, 4, 5, 6]);

  // Upload encrypted still frame
  const putResp = await worker.fetch(
    new Request(`https://sync.test/api/sync/${VALID_HASH}/media/note_abc-123`, {
      method: "PUT",
      headers: { "Content-Type": "application/octet-stream" },
      body: sampleEnc,
    }),
    env
  );
  assert.equal(putResp.status, 200);
  const putJson = await putResp.json();
  assert.equal(putJson.ok, true);
  assert.equal(putJson.size, sampleEnc.byteLength);

  // Download encrypted still frame
  const getResp = await worker.fetch(
    new Request(`https://sync.test/api/sync/${VALID_HASH}/media/note_abc-123`),
    env
  );
  assert.equal(getResp.status, 200);
  const downloaded = new Uint8Array(await getResp.arrayBuffer());
  assert.deepEqual(downloaded, sampleEnc);

  // Oversized (> 500 KB) media is rejected with 413
  const oversized = new Uint8Array(MAX_MEDIA_BYTES + 1);
  const rejectResp = await worker.fetch(
    new Request(`https://sync.test/api/sync/${VALID_HASH}/media/note_big`, {
      method: "PUT",
      headers: { "Content-Type": "application/octet-stream" },
      body: oversized,
    }),
    env
  );
  assert.equal(rejectResp.status, 413);

  // Missing media returns 404
  const missingResp = await worker.fetch(
    new Request(`https://sync.test/api/sync/${VALID_HASH}/media/note_missing`),
    env
  );
  assert.equal(missingResp.status, 404);
});

test("published update manifest survives GitHub API HTTP 403", async () => {
  const originalFetch = globalThis.fetch;
  let newestTag = "v2.0.0";
  try {
    globalThis.fetch = async (input, init) => {
      const path = String(input);
      if (path.includes("api.github.com/") && path.endsWith("/releases/latest")) {
        return new Response("rate limited", { status: 403 });
      }
      if (path.endsWith("/releases/latest")) {
        assert.equal(init.redirect, "manual");
        return new Response(null, { status: 302, headers: {
          location: `https://github.com/satakeaya63-source/Miro/releases/tag/${newestTag}`,
        } });
      }
      if (path.endsWith("/releases/download/v2.0.0/update-manifest.json")) {
        return new Response(JSON.stringify({
          version: "2.0.0", build_number: 3031,
          signing_mode: "release", published_at: "2026-12-25T01:00:00Z",
        }), { status: 200 });
      }
      if (path.endsWith("/releases/download/v2.0.0/ReelLog-arm64-v8a.apk")) {
        if (init.method !== "HEAD") return new Response("apk-v2.0.0", { status: 200 });
        return new Response(null, { status: 200, headers: { "content-length": "37134469" } });
      }
      if (path.endsWith("/releases/download/v2.0.0/ReelLog-universal.apk")) {
        assert.equal(init.method, "HEAD");
        return new Response(null, { status: 404 });
      }
      throw new Error(`Unexpected fetch ${path}`);
    };
    const response = await worker.fetch(
      new Request("https://update.692718.xyz/api/update/latest"),
      { GITHUB_REPO: "satakeaya63-source/Miro" }
    );
    assert.equal(response.status, 200);
    const data = await response.json();
    assert.equal(data.build_number, 3031);
    assert.equal(data.tag, "v2.0.0");
    assert.equal(data.signing_mode, "release");
    assert.equal(data.assets.arm64.size, 37134469);
    assert.equal(data.assets.arm64.url,
      "https://update.692718.xyz/api/update/download/ReelLog-arm64-v8a.apk?tag=v2.0.0");
    assert.equal(data.assets.universal, undefined);
    newestTag = "v2.0.1";
    const apk = await worker.fetch(new Request(data.assets.arm64.url),
      { GITHUB_REPO: "satakeaya63-source/Miro" });
    assert.equal(apk.status, 200);
    assert.equal(await apk.text(), "apk-v2.0.0");
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("403 fallback rejects unsigned manifests and missing APKs", async () => {
  const originalFetch = globalThis.fetch;
  try {
    for (const signingMode of ["debug", "release"]) {
      globalThis.fetch = async (input) => {
        const path = String(input);
        if (path.includes("api.github.com/")) return new Response(null, { status: 403 });
        if (path.endsWith("/releases/latest")) {
          return new Response(null, { status: 302, headers: {
            location: "https://github.com/satakeaya63-source/Miro/releases/tag/v2.0.0",
          } });
        }
        if (path.endsWith("update-manifest.json")) {
          return new Response(JSON.stringify({
            version: "1.1.31", build_number: 3031, signing_mode: signingMode,
          }), { status: 200 });
        }
        return new Response(null, { status: 404 });
      };
      const response = await worker.fetch(
        new Request("https://update.692718.xyz/api/update/latest"),
        { GITHUB_REPO: "satakeaya63-source/Miro" }
      );
      assert.equal(response.status, 502);
    }
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("VPN-free update channel endpoints work without R2 bucket", async () => {
  const originalFetch = globalThis.fetch;
  try {
    globalThis.fetch = async (input) => {
      const urlStr = String(input);
      if (urlStr.includes("/releases/latest")) {
        return new Response(
          JSON.stringify({
            tag_name: "latest",
            name: "ReelLog Latest (Build 3012)",
            body: "优化放映机播放页与镭射影评票",
            published_at: "2026-12-25T00:00:00Z",
            assets: [
              {
                name: "update-manifest.json",
                size: 128,
                browser_download_url:
                  "https://github.com/satakeaya63-source/Miro/releases/download/latest/update-manifest.json",
              },
              {
                name: "ReelLog-arm64-v8a.apk",
                size: 28000000,
                browser_download_url:
                  "https://github.com/satakeaya63-source/Miro/releases/download/latest/ReelLog-arm64-v8a.apk",
              },
              {
                name: "ReelLog-universal.apk",
                size: 46000000,
                browser_download_url:
                  "https://github.com/satakeaya63-source/Miro/releases/download/latest/ReelLog-universal.apk",
              },
            ],
          }),
          { status: 200, headers: { "Content-Type": "application/json" } }
        );
      }
      if (urlStr.endsWith("update-manifest.json")) {
        return new Response(
          JSON.stringify({
            version: "1.1.12",
            build_number: 3012,
            signing_mode: "release",
            published_at: "2026-12-25T01:00:00Z",
          }),
          { status: 200, headers: { "Content-Type": "application/json" } }
        );
      }
      if (urlStr.endsWith("ReelLog-arm64-v8a.apk")) {
        return new Response(new Uint8Array([80, 75, 3, 4]), {
          status: 200,
          headers: {
            "Content-Type": "application/octet-stream",
            "Content-Length": "4",
          },
        });
      }
      return new Response("Not Found", { status: 404 });
    };

    // Note: no REEL_BUCKET configured in env
    const env = { GITHUB_REPO: "satakeaya63-source/Miro" };
    const latestResp = await worker.fetch(
      new Request("https://updates.test/api/update/latest"),
      env
    );
    assert.equal(latestResp.status, 200);
    const data = await latestResp.json();
    assert.equal(data.version, "1.1.12");
    assert.equal(data.build_number, 3012);
    assert.equal(data.signing_mode, "release");
    assert.equal(
      data.assets.arm64.url,
      "https://updates.test/api/update/download/ReelLog-arm64-v8a.apk?tag=latest"
    );

    const dlResp = await worker.fetch(new Request(data.assets.arm64.url), env);
    assert.equal(dlResp.status, 200);
    assert.equal(
      dlResp.headers.get("Content-Type"),
      "application/vnd.android.package-archive"
    );
    const bytes = new Uint8Array(await dlResp.arrayBuffer());
    assert.deepEqual(bytes, new Uint8Array([80, 75, 3, 4]));

    // Reject non-apk downloads
    const badDl = await worker.fetch(
      new Request("https://updates.test/api/update/download/secret.txt"),
      env
    );
    assert.equal(badDl.status, 400);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

