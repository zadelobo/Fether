// Fether adoption counter: one row per (program, team), nothing else.
// No IP, user agent, device ID or request log is stored.

const MAX_TEAM = { FRC: 25599, FTC: 99999 };

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    if (pathname !== "/v1/team") return new Response("Not found", { status: 404 });
    if (request.method !== "POST") {
      return new Response("Method not allowed", { status: 405, headers: { Allow: "POST" } });
    }
    if (Number(request.headers.get("content-length") ?? 0) > 128) {
      return new Response("Too large", { status: 413 });
    }

    let body;
    try {
      const text = await request.text();
      if (text.length > 128) return new Response("Too large", { status: 413 });
      body = JSON.parse(text);
    } catch {
      return new Response("Bad request", { status: 400 });
    }

    const { program, team } = body ?? {};
    if (
      typeof program !== "string" ||
      !Object.hasOwn(MAX_TEAM, program) ||
      !Number.isInteger(team) ||
      team < 1 ||
      team > MAX_TEAM[program]
    ) {
      return new Response("Bad request", { status: 400 });
    }

    await env.DB.prepare(
      "INSERT OR IGNORE INTO teams (program, team, first_seen) VALUES (?1, ?2, date('now'))",
    )
      .bind(program, team)
      .run();
    return new Response(null, { status: 204 });
  },
};
