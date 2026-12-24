// Fether adoption counter: one row per (program, team) with how many times it was reported, nothing else.
// The app reports a team once per install, so that number is about how many installs the team has.
// The website reads the same rows.
// No IP, user agent, device ID or request log is stored.

const MAX_TEAM = { FRC: 25599, FTC: 99999 };

// Keep it in step with
// what the app sends (ios/Fether/AdoptionReporter.swift) and PrivacyInfo.xcprivacy.
const PRIVACY_HTML = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Fether Privacy Policy</title>
<style>
  body { font: 16px/1.55 -apple-system, system-ui, sans-serif; max-width: 40rem; margin: 2.5rem auto; padding: 0 1.25rem; color: #1d1d1f; }
  @media (prefers-color-scheme: dark) { body { background: #111; color: #eee; } a { color: #8ab4ff; } }
  h1 { font-size: 1.6rem; } h2 { font-size: 1.1rem; margin-top: 1.8rem; }
</style>
</head>
<body>
<h1>Fether Privacy Policy</h1>
<p>Last updated December 24, 2026.</p>

<p>Fether is a driver station for FIRST robots. It talks to your robot over your local network, and almost
everything it does stays between your phone and your robot.</p>

<h2>What Fether collects</h2>
<p>When you enter your team, Fether sends two values to its developer: your program (FRC or FTC) and your
team number. This is used to count how many teams use Fether and about how many installs each team has. It is
sent once per team number, and you can turn it off with <em>Count My Team</em> in Settings.</p>
<p>The server stores the program, the team number, the date it was first seen and how many times it was sent.
Fether's website can show the programs, team numbers and counts publicly. The server does not store your IP
address, device identifiers, name, location or anything about your robot, and request logging is off.
Team numbers are public information, and the data is not linked to you or your device.</p>

<h2>What stays on your phone</h2>
<p>Your settings (robot address, driver name, deadzone and similar) are stored only on your phone. The robot
connection, controller input and robot logs go only to your robot on the local network.</p>
<p>Fether asks for location access only because iOS requires it to show the Wi-Fi network name. Fether reads
the network name and never reads or stores where you are.</p>

<h2>What Fether doesn't do</h2>
<p>No accounts, no ads, no analytics or tracking SDKs, no tracking across apps or websites, no selling of
data, and no sharing of it beyond the team numbers and counts described above.</p>

<h2>Removing your team</h2>
<p>To have a team number removed from the count and the website, open an issue at
<a href="https://github.com/zadelobo/Fether/issues">github.com/zadelobo/Fether</a>.</p>

<h2>Changes</h2>
<p>If this policy changes, the date above changes with it.</p>
</body>
</html>
`;

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    if (pathname === "/privacy" && (request.method === "GET" || request.method === "HEAD")) {
      return new Response(request.method === "HEAD" ? null : PRIVACY_HTML, {
        headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "public, max-age=3600" },
      });
    }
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
      `INSERT INTO teams (program, team, first_seen, installs) VALUES (?1, ?2, date('now'), 1)
       ON CONFLICT (program, team) DO UPDATE SET installs = installs + 1`,
    )
      .bind(program, team)
      .run();
    return new Response(null, { status: 204 });
  },
};
