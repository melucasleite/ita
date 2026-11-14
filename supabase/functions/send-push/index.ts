// Delivers queued notifications to Apple's push service.
//
// The database calls this (via pg_net) whenever something is due. It claims the
// due rows with `claim_pushes`, which marks them sent, then posts each one to
// APNs. Device tokens Apple reports as gone are removed.
//
// Secrets (supabase secrets set ...):
//   PUSH_HOOK_SECRET  shared with the database (Vault secret `push_hook_secret`)
//   APNS_KEY_P8       contents of the .p8 auth key
//   APNS_KEY_ID       its key ID
//   APNS_TEAM_ID      Apple developer team ID
//   APNS_BUNDLE_ID    the app's bundle identifier

interface Push {
  queue_id: number;
  device_token: string;
  apns_environment: "sandbox" | "production";
  push_title: string;
  push_body: string | null;
  push_kind: string;
  push_payload: Record<string, unknown>;
}

const env = (name: string) => Deno.env.get(name) ?? "";

const base64url = (input: Uint8Array | string) => {
  const bytes =
    typeof input === "string" ? new TextEncoder().encode(input) : input;
  return btoa(String.fromCharCode(...bytes))
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/, "");
};

function sameSecret(a: string, b: string) {
  if (a.length !== b.length || a.length === 0) return false;
  let difference = 0;
  for (let i = 0; i < a.length; i++)
    difference |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return difference === 0;
}

// Apple accepts a provider token for up to an hour; reuse it for 40 minutes.
let cached: { token: string; issuedAt: number } | null = null;

async function providerToken() {
  const now = Math.floor(Date.now() / 1000);
  if (cached && now - cached.issuedAt < 40 * 60) return cached.token;

  const pem = env("APNS_KEY_P8")
    .replace(/-----[A-Z ]+-----/g, "")
    .replace(/\s+/g, "");
  const key = await crypto.subtle.importKey(
    "pkcs8",
    Uint8Array.from(atob(pem), (c) => c.charCodeAt(0)),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const unsigned =
    base64url(JSON.stringify({ alg: "ES256", kid: env("APNS_KEY_ID") })) +
    "." +
    base64url(JSON.stringify({ iss: env("APNS_TEAM_ID"), iat: now }));
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(unsigned),
  );
  cached = {
    token: `${unsigned}.${base64url(new Uint8Array(signature))}`,
    issuedAt: now,
  };
  return cached.token;
}

async function database(path: string, init: RequestInit = {}) {
  const key = env("SUPABASE_SERVICE_ROLE_KEY");
  return await fetch(`${env("SUPABASE_URL")}/rest/v1/${path}`, {
    ...init,
    headers: {
      apikey: key,
      Authorization: `Bearer ${key}`,
      "Content-Type": "application/json",
    },
  });
}

async function deliver(push: Push, token: string) {
  const host =
    push.apns_environment === "sandbox"
      ? "api.sandbox.push.apple.com"
      : "api.push.apple.com";
  const response = await fetch(
    `https://${host}/3/device/${push.device_token}`,
    {
      method: "POST",
      headers: {
        authorization: `bearer ${token}`,
        "apns-topic": env("APNS_BUNDLE_ID"),
        "apns-push-type": "alert",
        "apns-priority": "10",
        "apns-collapse-id": `${push.push_kind}-${push.queue_id}`.slice(0, 64),
      },
      body: JSON.stringify({
        aps: {
          alert: { title: push.push_title, body: push.push_body ?? "" },
          sound: "default",
          "thread-id": push.push_kind,
        },
        kind: push.push_kind,
        ...push.push_payload,
      }),
    },
  );
  if (response.ok) return "sent";

  const reason =
    (await response.json().catch(() => ({})))?.reason ??
    String(response.status);
  if (
    response.status === 410 ||
    reason === "BadDeviceToken" ||
    reason === "Unregistered"
  ) {
    await database(`push_tokens?token=eq.${push.device_token}`, {
      method: "DELETE",
    });
  }
  return reason as string;
}

Deno.serve(async (request) => {
  if (
    !sameSecret(
      request.headers.get("x-push-secret") ?? "",
      env("PUSH_HOOK_SECRET"),
    )
  ) {
    return new Response("Forbidden", { status: 403 });
  }
  const missing = [
    "APNS_KEY_P8",
    "APNS_KEY_ID",
    "APNS_TEAM_ID",
    "APNS_BUNDLE_ID",
  ].filter((name) => !env(name));
  if (missing.length > 0) {
    // Leave the queue untouched so nothing is lost while push is not set up yet.
    return Response.json(
      { error: `Missing secrets: ${missing.join(", ")}` },
      { status: 503 },
    );
  }

  const claimed = await database("rpc/claim_pushes", {
    method: "POST",
    body: "{}",
  });
  if (!claimed.ok) {
    return Response.json({ error: await claimed.text() }, { status: 500 });
  }
  const pushes: Push[] = await claimed.json();
  const token = pushes.length > 0 ? await providerToken() : "";

  const results = await Promise.all(
    pushes.map((push) => deliver(push, token).catch((error) => String(error))),
  );
  const failures = results.filter((result) => result !== "sent");
  if (failures.length > 0) console.error("Push failures:", failures);
  return Response.json({
    claimed: pushes.length,
    sent: results.length - failures.length,
    failures,
  });
});
