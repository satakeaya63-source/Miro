/**
 * ReelLog Zero-Knowledge Encrypted Sync Worker (Cloudflare Workers + R2)
 *
 * R2 Bucket Binding: `REEL_BUCKET`
 *
 * Endpoints:
 * - GET  /health
 * - GET  /api/sync/:user_hash/version
 * - GET  /api/sync/:user_hash/pull?since=N
 * - POST /api/sync/:user_hash/push
 * - PUT  /api/sync/:user_hash/media/:note_id   (max 500 KB ciphertext)
 * - GET  /api/sync/:user_hash/media/:note_id
 *
 * Zero-Knowledge Guarantee:
 * The server only sees `user_hash` (first 32 hex chars of SHA-256(sync_code))
 * and opaque AES-256-GCM encrypted payloads / `.enc` media blobs.
 */

const USER_HASH_RE = /^[a-f0-9]{32}$/;
const NOTE_ID_RE = /^[a-zA-Z0-9_-]{1,128}$/;

// Hard abuse limit for encrypted WebP snapshots: 500 KB
export const MAX_MEDIA_BYTES = 500 * 1024;
// Hard limit for a single encrypted delta JSON push: 5 MB
export const MAX_DELTA_BYTES = 5 * 1024 * 1024;

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, PUT, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type",
  "Access-Control-Max-Age": "86400",
};

function jsonResponse(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      ...CORS_HEADERS,
    },
  });
}

function metaKey(userHash) {
  return `users/${userHash}/meta.json`;
}

function deltaKey(userHash, version) {
  const padded = String(version).padStart(10, "0");
  return `users/${userHash}/deltas/${padded}.json`;
}

function mediaKey(userHash, noteId) {
  return `users/${userHash}/media/${noteId}.enc`;
}

async function readMeta(bucket, userHash) {
  const obj = await bucket.get(metaKey(userHash));
  if (!obj) {
    return { version: 0, updated_at: "1970-01-01T00:00:00.000Z" };
  }
  const parsed = await obj.json();
  return {
    version: Number(parsed?.version ?? 0),
    updated_at: String(parsed?.updated_at ?? new Date().toISOString()),
  };
}

async function handleGetVersion(bucket, userHash) {
  const meta = await readMeta(bucket, userHash);
  return jsonResponse(meta, 200);
}

async function handlePull(bucket, userHash, url) {
  const sinceRaw = url.searchParams.get("since") ?? "0";
  const since = Number.parseInt(sinceRaw, 10);
  if (Number.isNaN(since) || since < 0) {
    return jsonResponse({ error: "Invalid since version parameter" }, 400);
  }

  const meta = await readMeta(bucket, userHash);
  if (meta.version <= since) {
    return jsonResponse(
      {
        version: meta.version,
        updated_at: meta.updated_at,
        deltas: [],
      },
      200
    );
  }

  const deltas = [];
  for (let ver = since + 1; ver <= meta.version; ver += 1) {
    const obj = await bucket.get(deltaKey(userHash, ver));
    if (!obj) continue;
    try {
      const record = await obj.json();
      if (record && typeof record.payload === "string") {
        deltas.push({
          version: Number(record.version ?? ver),
          payload: record.payload,
          created_at: String(record.created_at ?? meta.updated_at),
        });
      }
    } catch {
      // Skip corrupted delta object rather than blocking entire sync
    }
  }

  return jsonResponse(
    {
      version: meta.version,
      updated_at: meta.updated_at,
      deltas,
    },
    200
  );
}

async function handlePush(bucket, userHash, request) {
  const contentLength = Number(request.headers.get("content-length") ?? "0");
  if (contentLength > MAX_DELTA_BYTES) {
    return jsonResponse({ error: "Delta payload exceeds 5 MB limit" }, 413);
  }

  let bodyText;
  try {
    bodyText = await request.text();
  } catch {
    return jsonResponse({ error: "Unable to read request body" }, 400);
  }

  if (new TextEncoder().encode(bodyText).byteLength > MAX_DELTA_BYTES) {
    return jsonResponse({ error: "Delta payload exceeds 5 MB limit" }, 413);
  }

  let parsed;
  try {
    parsed = JSON.parse(bodyText);
  } catch {
    return jsonResponse({ error: "Invalid JSON body" }, 400);
  }

  const payload = parsed?.payload;
  if (typeof payload !== "string" || payload.trim().length === 0) {
    return jsonResponse(
      { error: "Missing encrypted base64 'payload' field" },
      400
    );
  }

  const meta = await readMeta(bucket, userHash);
  const nextVersion = meta.version + 1;
  const nowIso = new Date().toISOString();

  await bucket.put(
    deltaKey(userHash, nextVersion),
    JSON.stringify({
      version: nextVersion,
      payload,
      created_at: nowIso,
    }),
    {
      httpMetadata: { contentType: "application/json; charset=utf-8" },
    }
  );

  await bucket.put(
    metaKey(userHash),
    JSON.stringify({
      version: nextVersion,
      updated_at: nowIso,
    }),
    {
      httpMetadata: { contentType: "application/json; charset=utf-8" },
    }
  );

  return jsonResponse(
    {
      version: nextVersion,
      updated_at: nowIso,
    },
    200
  );
}

async function handlePutMedia(bucket, userHash, noteId, request) {
  const contentLength = Number(request.headers.get("content-length") ?? "0");
  if (contentLength > MAX_MEDIA_BYTES) {
    return jsonResponse(
      { error: `Encrypted media exceeds ${MAX_MEDIA_BYTES} bytes (500 KB) limit` },
      413
    );
  }

  const bytes = await request.arrayBuffer();
  if (bytes.byteLength === 0) {
    return jsonResponse({ error: "Empty media body" }, 400);
  }
  if (bytes.byteLength > MAX_MEDIA_BYTES) {
    return jsonResponse(
      { error: `Encrypted media exceeds ${MAX_MEDIA_BYTES} bytes (500 KB) limit` },
      413
    );
  }

  await bucket.put(mediaKey(userHash, noteId), bytes, {
    httpMetadata: { contentType: "application/octet-stream" },
  });

  return jsonResponse(
    {
      ok: true,
      note_id: noteId,
      size: bytes.byteLength,
    },
    200
  );
}

async function handleGetMedia(bucket, userHash, noteId) {
  const obj = await bucket.get(mediaKey(userHash, noteId));
  if (!obj) {
    return jsonResponse({ error: "Encrypted snapshot not found" }, 404);
  }
  const bytes = await obj.arrayBuffer();
  return new Response(bytes, {
    status: 200,
    headers: {
      "Content-Type": "application/octet-stream",
      "Cache-Control": "private, max-age=31536000, immutable",
      ...CORS_HEADERS,
    },
  });
}

const DEFAULT_GITHUB_REPO = "satakeaya63-source/Miro";
const APK_ASSET_RE = /^[A-Za-z0-9._-]+\.apk$/;
const TAG_RE = /^[A-Za-z0-9._-]{1,64}$/;

function githubHeaders(env) {
  const headers = {
    "User-Agent": "ReelLog-Update-Worker/1.0",
    Accept: "application/vnd.github+json",
  };
  if (env?.GITHUB_TOKEN) {
    headers.Authorization = `Bearer ${env.GITHUB_TOKEN}`;
  }
  return headers;
}

function parseBuildNumberFromText(text) {
  const str = String(text || "");
  const m = str.match(/build[^0-9]*([0-9]{1,8})/i) || str.match(/\+([0-9]{1,8})/);
  if (m) return Number.parseInt(m[1], 10);
  return 0;
}

async function handleUpdateLatest(url, env) {
  const repo = String(env?.GITHUB_REPO || DEFAULT_GITHUB_REPO).trim();
  const apiUrl = `https://api.github.com/repos/${repo}/releases/latest`;
  let upstream;
  try {
    upstream = await fetch(apiUrl, { headers: githubHeaders(env) });
  } catch (err) {
    return jsonResponse(
      { error: `Failed to reach GitHub Releases: ${String(err)}` },
      502
    );
  }
  let manifest = null;
  let release = null;
  if (upstream.status === 403) {
    try {
      // ponytail: a published manifest bypasses anonymous GitHub API limits;
      // keep release metadata as the primary path for notes and asset sizes.
      const latest = await fetch(`https://github.com/${repo}/releases/latest`, {
        headers: { "User-Agent": "ReelLog-Update-Worker/1.0" },
        redirect: "manual",
      });
      const destination = new URL(latest.headers.get("location") || "", "https://github.com");
      const prefix = `/${repo}/releases/tag/`;
      if (destination.origin !== "https://github.com" || !destination.pathname.startsWith(prefix)) {
        throw new Error("Latest release tag unavailable");
      }
      const pinnedTag = decodeURIComponent(destination.pathname.slice(prefix.length));
      if (!TAG_RE.test(pinnedTag)) throw new Error("Invalid latest release tag");
      const assetBase = `https://github.com/${repo}/releases/download/${encodeURIComponent(pinnedTag)}/`;
      const direct = await fetch(`${assetBase}update-manifest.json`, {
        headers: { "User-Agent": "ReelLog-Update-Worker/1.0" },
        redirect: "follow",
      });
      if (direct.ok) {
        const candidate = await direct.json();
        if (candidate?.signing_mode === "release" &&
            typeof candidate.version === "string" &&
            Number.isSafeInteger(candidate.build_number) && candidate.build_number > 0) {
          const names = ["ReelLog-arm64-v8a.apk", "ReelLog-universal.apk"];
          const assets = (await Promise.all(names.map(async (name) => {
            try {
              const probe = await fetch(`${assetBase}${name}`, {
                method: "HEAD", redirect: "follow",
              });
              return probe.ok ? { name, size: Number(probe.headers.get("content-length") || 0) } : null;
            } catch { return null; }
          }))).filter(Boolean);
          if (assets.length) {
            manifest = candidate;
            release = { tag_name: pinnedTag, published_at: candidate.published_at, assets };
          }
        }
      }
    } catch {
      // Return the original upstream error when the published manifest is unavailable.
    }
  }
  if (!upstream.ok && !release) {
    return jsonResponse(
      { error: `GitHub Releases returned HTTP ${upstream.status}` },
      upstream.status === 404 ? 404 : 502
    );
  }

  release ||= await upstream.json();
  const tag = String(release?.tag_name || "latest");
  const rawAssets = Array.isArray(release?.assets) ? release.assets : [];

  const manifestAsset = rawAssets.find(
    (a) => a && a.name === "update-manifest.json" && a.browser_download_url
  );
  if (!manifest && manifestAsset) {
    try {
      const mResp = await fetch(manifestAsset.browser_download_url, {
        headers: { "User-Agent": "ReelLog-Update-Worker/1.0" },
        redirect: "follow",
      });
      if (mResp.ok) {
        manifest = await mResp.json();
      }
    } catch {
      // Fallback to release metadata when manifest cannot be fetched
    }
  }

  const version = String(
    manifest?.version || tag.replace(/^v/i, "") || "1.0.0"
  );
  const buildNumber =
    Number(manifest?.build_number) ||
    parseBuildNumberFromText(release?.name) ||
    parseBuildNumberFromText(release?.body) ||
    0;

  const assets = {};
  for (const asset of rawAssets) {
    const name = String(asset?.name || "");
    if (!APK_ASSET_RE.test(name)) continue;
    const proxiedUrl = `${url.origin}/api/update/download/${encodeURIComponent(
      name
    )}?tag=${encodeURIComponent(tag)}`;
    const info = {
      name,
      size: Number(asset?.size || 0),
      url: proxiedUrl,
    };
    if (/arm64/i.test(name)) {
      assets.arm64 = info;
    } else if (/universal/i.test(name) || !assets.universal) {
      assets.universal = info;
    }
  }

  return new Response(
    JSON.stringify({
      repo,
      tag,
      version,
      build_number: buildNumber,
      signing_mode: String(manifest?.signing_mode || "unknown"),
      published_at: String(
        manifest?.published_at || release?.published_at || ""
      ),
      notes: String(release?.body || release?.name || ""),
      assets,
    }),
    {
      status: 200,
      headers: {
        "Content-Type": "application/json; charset=utf-8",
        "Cache-Control": "public, max-age=120",
        ...CORS_HEADERS,
      },
    }
  );
}

async function handleUpdateDownload(assetName, url, env) {
  if (!APK_ASSET_RE.test(assetName)) {
    return jsonResponse({ error: "Invalid APK asset name" }, 400);
  }
  const repo = String(env?.GITHUB_REPO || DEFAULT_GITHUB_REPO).trim();
  const tagParam = (url.searchParams.get("tag") || "").trim();
  if (tagParam && !TAG_RE.test(tagParam)) {
    return jsonResponse({ error: "Invalid release tag" }, 400);
  }

  const targetUrl = tagParam
    ? `https://github.com/${repo}/releases/download/${encodeURIComponent(
        tagParam
      )}/${encodeURIComponent(assetName)}`
    : `https://github.com/${repo}/releases/latest/download/${encodeURIComponent(
        assetName
      )}`;

  let upstream;
  try {
    upstream = await fetch(targetUrl, {
      headers: { "User-Agent": "ReelLog-Update-Worker/1.0" },
      redirect: "follow",
    });
  } catch (err) {
    return jsonResponse(
      { error: `Failed to proxy APK download: ${String(err)}` },
      502
    );
  }

  if (!upstream.ok) {
    return jsonResponse(
      { error: `Upstream APK returned HTTP ${upstream.status}` },
      upstream.status === 404 ? 404 : 502
    );
  }

  const headers = {
    "Content-Type": "application/vnd.android.package-archive",
    "Content-Disposition": `attachment; filename="${assetName}"`,
    "Cache-Control": "public, max-age=600",
    ...CORS_HEADERS,
  };
  const contentLength = upstream.headers.get("content-length");
  if (contentLength) {
    headers["Content-Length"] = contentLength;
  }

  return new Response(upstream.body, {
    status: 200,
    headers,
  });
}

export default {
  async fetch(request, env) {
    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }

    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";

    if (request.method === "GET" && path === "/health") {
      return jsonResponse({ status: "ok", service: "reellog-cf-worker" }, 200);
    }

    // VPN-free App Update Channel (works even without R2 sync bucket configured)
    if (request.method === "GET" && path === "/api/update/latest") {
      return handleUpdateLatest(url, env);
    }
    const downloadMatch = path.match(/^\/api\/update\/download\/([^/]+)$/);
    if (downloadMatch) {
      if (request.method !== "GET") {
        return jsonResponse({ error: "Method not allowed" }, 405);
      }
      const assetName = decodeURIComponent(downloadMatch[1]);
      return handleUpdateDownload(assetName, url, env);
    }

    const bucket = env?.REEL_BUCKET;
    if (!bucket) {
      return jsonResponse(
        { error: "R2 bucket binding REEL_BUCKET is not configured" },
        503
      );
    }

    // Match /api/sync/:user_hash/(version|pull|push)
    const syncMatch = path.match(/^\/api\/sync\/([^/]+)\/(version|pull|push)$/);
    if (syncMatch) {
      const [, userHash, action] = syncMatch;
      if (!USER_HASH_RE.test(userHash)) {
        return jsonResponse(
          { error: "Invalid user_hash (must be 32 lowercase hex chars)" },
          400
        );
      }

      if (action === "version" && request.method === "GET") {
        return handleGetVersion(bucket, userHash);
      }
      if (action === "pull" && request.method === "GET") {
        return handlePull(bucket, userHash, url);
      }
      if (action === "push" && request.method === "POST") {
        return handlePush(bucket, userHash, request);
      }
      return jsonResponse({ error: "Method not allowed" }, 405);
    }

    // Match /api/sync/:user_hash/media/:note_id
    const mediaMatch = path.match(/^\/api\/sync\/([^/]+)\/media\/([^/]+)$/);
    if (mediaMatch) {
      const [, userHash, noteId] = mediaMatch;
      if (!USER_HASH_RE.test(userHash)) {
        return jsonResponse(
          { error: "Invalid user_hash (must be 32 lowercase hex chars)" },
          400
        );
      }
      if (!NOTE_ID_RE.test(noteId)) {
        return jsonResponse({ error: "Invalid note_id" }, 400);
      }

      if (request.method === "PUT") {
        return handlePutMedia(bucket, userHash, noteId, request);
      }
      if (request.method === "GET") {
        return handleGetMedia(bucket, userHash, noteId);
      }
      return jsonResponse({ error: "Method not allowed" }, 405);
    }

    return jsonResponse({ error: "Not found" }, 404);
  },
};
