// Fether protocol watch: a daily check of new Driver Station, Systemcore and mrclib releases against Fether's
// protocol writes data.json. Green: works with the current versions in simulation. Blue: a merged fix is waiting for
// the App Store (review or release). Attention: App Review rejected the merged fix, or its release failed. Yellow: a
// minor change, fixed in a PR the check confirms. Orange: a major change, fixed in a PR that needs a physical robot
// test. Red: a change with no fix. Unknown: the check could not run, which says nothing about Fether.
// data.json also has 2 sets of versions: *Simulated, the last a green check passed with, and *RobotTested, confirmed
// on a robot. *Verified is the old name of *Simulated.
const FULL = { maxWidth: "infinity", maxHeight: "infinity" };
const system = ({ ground = { light: "#FFFFFF", dark: "#1F1F1F" }, well = { light: "#F4F4F4", dark: "#2C2C2C" }, ink = { light: "#1A1A1A", dark: "#EFEFEF" }, gray = { light: "#1A1A1AB3", dark: "#EFEFEFB3" }, accent = ink, muted = { light: "#1A1A1A9E", dark: "#EFEFEF8C" } } = {}) => {
  const t = (s, font, weight, o = {}) => Text(String(s), { font, weight, color: ink, lineLimit: 1, ...o });
  return { ground, well, ink, gray, accent, muted, t, second: (s, font = 15, o = {}) => t(s, font, "regular", { color: gray, ...o }),
    root: { containerBackground: { linear: [ground, ground] }, tint: accent, color: ink, lineGap: 3, padding: 4, ...FULL } }; };
const P = (light, dark) => ({ light, dark });
const STATES = {
  green: { word: "All clear", lamp: "#34C759", ink: P("#1E7B34", "#34C759"), icon: "check" },
  blue: { word: "Shipping", lamp: "#4DA3FF", ink: P("#0A5FC2", "#4DA3FF"), icon: "clock" },
  yellow: { word: "Fix ready", lamp: "#FFCC00", ink: P("#7A5C00", "#FFD60A"), icon: "wrench" },
  orange: { word: "Robot test", lamp: "#FF9500", ink: P("#A34A00", "#FF9F0A"), icon: "robot" },
  red: { word: "No fix yet", lamp: "#FF3B30", ink: P("#C4231A", "#FF453A"), icon: "x" },
  attention: { word: "Blocked", lamp: "#2FB8AE", ink: P("#0B6B66", "#40C8BE"), icon: "warning" },
  unknown: { word: "No result", lamp: "#C7C7CC", ink: P("#4A4A4F", "#D1D1D6"), icon: "question" },
  stale: { word: "Outdated", lamp: "#8E8E93", ink: P("#5A5A5F", "#AEAEB2"), icon: "clock" },
  none: { word: "Waiting", lamp: "#8E8E93", ink: P("#5A5A5F", "#AEAEB2"), icon: "clock" },
};
const PULLS = "https://github.com/zadelobo/Fether/pulls";
const { t, second, muted, well, root } = system({ accent: "#FF9500" });
const LEFT = { textAlign: "leading", maxWidth: "infinity", frameAlign: "leading" };
const text = v => (typeof v === "string" ? v.trim() : "");
// The watch runs every day, so a result from over 36 hours ago no longer says how things are. The status page
// (zadelobo/fether-site, src/status-view.ts) uses the same limit.
const STALE_HOURS = 36;
const isStale = (checkedAt, now) => checkedAt > 0 && now - checkedAt > STALE_HOURS * 3600000;
// What to show: the result, or that it is out of date. now is missing on some Lock Screen renders.
const ST = (s, now = Date.now()) => (isStale(s.at, now) ? STATES.stale : STATES[s.status] || STATES.none);
// Finding levels: red, a break or the check could not run; orange, a change Fether should follow; fix, the fix PR.
const LEVELS = ["red", "orange", "fix"];
const LETTERS = { g: "green", b: "blue", y: "yellow", o: "orange", r: "red", a: "attention", u: "unknown" };

// The lamp: 1 disc in the status color, its icon says the state on a tinted Home Screen too.
const lamp = (s, now, d, z = 20) => ZStack({ width: d, height: d }, Circle({ fill: ST(s, now).lamp, accentable: true }),
  Icon(ST(s, now).icon, { font: z, weight: "bold", color: "#1A1A1A", label: ST(s, now).word }));
const dotOf = lv => (lv === "red" ? STATES.red.lamp : lv === "orange" ? STATES.orange.lamp : lv === "fix" ? STATES.yellow.lamp : { light: "#1A1A1A40", dark: "#EFEFEF40" });
const verdict = (s, now, z) => t(ST(s, now).word, z, "bold", { color: ST(s, now).ink, minScale: 0.8 });
// new: no check has passed with it yet. sim: a check has, no robot has.
const tagOf = (now, sim, robot) => (!now || !sim ? "" : now !== sim ? "new" : robot && now !== robot ? "sim" : "");
const ver = (name, now, sim, robot, z, lw) => HStack({ spacing: 6, ...LEFT },
  second(name, z, { width: lw, ...LEFT }), t(now || "-", z, "semibold", { minScale: 0.8, fixedSize: false }),
  t(tagOf(now, sim, robot) || "new", z, "semibold", { color: tagOf(now, sim, robot) === "sim" ? muted : STATES.orange.ink, fixedSize: true, hidden: !tagOf(now, sim, robot) }), Spacer({ minLength: 0 }));
// A fix row opens the repo's pull requests.
const opens = (f, node) => (f.level === "fix" ? Link(PULLS, node) : node);
const finding = (f, h) => opens(f, HStack({ spacing: 10, height: h, ...LEFT },
  Circle({ fill: dotOf(f.level), width: 10, height: 10 }), t(f.text, 13, f.level === "info" ? "regular" : "semibold", { ...LEFT, color: f.level === "info" ? muted : undefined })));
const histDots = (h, w) => Dots({ data: Array.from({ length: 30 }, (_, i) => { const c = h[h.length - 30 + i]; return LETTERS[c] ? STATES[LETTERS[c]].lamp : 0; }), columns: 30, gap: 0.3, width: w, height: w / 30 });

widget = {
  layout: 2,
  initialState: { at: 0, status: "", headline: "", ds: "", dsV: "", dsR: "", sc: "", scV: "", scR: "", lib: "", libV: "", libR: "", findings: [], history: "" }, refreshMinutes: 60,
  async load(ctx) {
    const d = storage.get("data", null), at = Date.parse((d && (text(d.checked_at) || text(d.at))) || ""), s = ctx.state;
    s.at = isNaN(at) ? 0 : at;
    s.status = d && STATES[d.status] && d.status !== "none" ? d.status : "";
    s.headline = d ? text(d.headline) : "";
    const set = k => (d ? [text(d[k]), text(d[k + "Simulated"]) || text(d[k + "Verified"]), text(d[k + "RobotTested"])] : ["", "", ""]);
    [s.ds, s.dsV, s.dsR] = set("ds"); [s.sc, s.scV, s.scR] = set("systemcore"); [s.lib, s.libV, s.libR] = set("mrclib");
    s.findings = (d && Array.isArray(d.findings) ? d.findings : []).filter(f => f && text(f.text)).slice(0, 5).map(f => ({ level: LEVELS.includes(f.level) ? f.level : "info", text: text(f.text) }));
    s.history = (d && Array.isArray(d.history) ? d.history : []).map(x => { const c = typeof x === "string" ? x.charAt(0) : ""; return LETTERS[c] ? c : ""; }).join("").slice(-30);
  },
  // Turns to "Outdated" at that moment, even when nothing reloads the widget.
  timeline(ctx) { const t = ctx.state.at + STALE_HOURS * 3600000 + 60000; return ctx.state.at && t > ctx.now ? [{ at: t, state: {} }] : []; },
  render(ctx) {
    const s = ctx.state, f = ctx.family, W = ctx.width - 40, base = { ...root, spacing: 0, align: "leading" };
    const old = isStale(s.at, ctx.now);
    const day = s.at ? new Intl.DateTimeFormat(ctx.locale, { month: "short", day: "numeric", timeZone: ctx.timeZone }).format(new Date(s.at)) : "";
    const when = (z, name = "Fether protocol") => old ? HStack({ spacing: 4, ...LEFT }, second(name + ",", z, { fixedSize: true }), Text({ date: s.at, style: "relative", font: z, color: muted, lineLimit: 1, ...LEFT }))
      : second(day ? name + " · " + day : name, z, LEFT);
    const head = old ? "No new check for over " + STALE_HOURS + " hours" : s.headline || "First check runs tomorrow";
    const items = s.findings.length ? s.findings : [{ level: "info", text: s.at ? "Nothing new since the last check" : "Watching DS and Systemcore releases" }];
    if (f === "small") return VStack({ ...base, padding: { horizontal: 4, bottom: 4 }, spacing: 8 },
      HStack({ spacing: 8 }, lamp(s, ctx.now, 36, 17), VStack({ align: "leading", spacing: 4, ...LEFT }, verdict(s, ctx.now, 15),
        old ? Text({ date: s.at, style: "relative", font: 13, color: muted, lineLimit: 1, minScale: 0.7, ...LEFT }) : second("Fether", 13, LEFT))),
      List({ id: "findings", spacing: 0 }, items.map(x => opens(x, t(x.text, 13, x.level === "info" ? "regular" : "semibold", { lineLimit: 3, height: 54, ...LEFT, frameAlign: "topLeading" })))));
    const top = (d, z) => HStack({ spacing: 14 }, lamp(s, ctx.now, d, 28), VStack({ align: "leading", spacing: 2, ...LEFT }, when(15), verdict(s, ctx.now, z)));
    const vers = (lib, lw = 82) => VStack({ align: "leading", spacing: 4 }, ver("DS", s.ds, s.dsV, s.dsR, 13, lw), ver("Systemcore", s.sc, s.scV, s.scR, 13, lw), lib ? ver("mrclib", s.lib, s.libV, s.libR, 13, lw) : null);
    const list = () => List({ id: "findings", spacing: 0 }, Header({ height: 32 }, t(head, 15, "semibold", { minScale: 0.9, ...LEFT })), items.map(x => finding(x, 32)));
    if (f === "medium") return VStack({ ...base, padding: { horizontal: 4, bottom: 4 }, spacing: 8 }, top(48, 28), list());
    const hist = w => VStack({ align: "leading", spacing: 6 }, t("Last 30 checks", 15, "semibold"), histDots(s.history, w),
      second(s.history.length ? count(s.history.length) + ", newest at the right" : "No checks yet", 13, LEFT));
    if (f === "extraWide") { const cw = (W - 32) / 2;
      return HStack({ ...base, spacing: 32, align: "top", padding: { horizontal: 4, bottom: 4 } },
        VStack({ align: "leading", spacing: 16, width: cw, maxHeight: "infinity", frameAlign: "topLeading" }, top(64, 34), vers(true), Spacer({ minLength: 0 }), hist(cw)),
        VStack({ width: cw, maxHeight: "infinity" }, list())); }
    if (f === "extraLarge") return VStack({ ...base, spacing: 16, padding: { horizontal: 4, bottom: 4 } }, top(64, 34), vers(true), hist(W), list());
    return VStack({ ...base, spacing: 12, padding: { horizontal: 4, bottom: 4 } }, top(64, 34), vers(false), list());
  },
  lockScreen: {
    circular: ctx => VStack({ spacing: 0 }, Icon(ST(ctx.state, ctx.now).icon, { font: 20, weight: "bold", label: ST(ctx.state, ctx.now).word }), Text("Fether", { font: 13, lineLimit: 1, minScale: 0.6, color: "secondary" })),
    rectangular: ctx => VStack({ align: "leading", spacing: 0, ...LEFT },
      Text("Fether protocol", { font: 15, weight: "semibold", lineLimit: 1 }), Text(ST(ctx.state, ctx.now).word, { font: 15, lineLimit: 1, minScale: 0.6 }),
      Text(issues(ctx.state, ctx.now), { font: 15, lineLimit: 1, minScale: 0.6, color: "secondary" })),
    inline: ctx => Text("Fether: " + ST(ctx.state, ctx.now).word),
  },
  extraWide: ctx => widget.render(ctx),
};
function count(n) { return n + (n === 1 ? " check" : " checks"); }
function issues(s, now) {
  if (!s.status) return "First check soon";
  if (isStale(s.at, now ?? Date.now())) return "No recent check";
  if (s.status === "yellow") return "PR ready to merge";
  if (s.status === "orange") return "PR needs robot test";
  if (s.status === "blue") return "Fix waiting for App Store";
  if (s.status === "attention") return "App Store release stuck";
  if (s.status === "unknown") return "Check could not run";
  if (s.status === "green") return "Works with latest";
  const n = s.findings.filter(f => f.level === "red" || f.level === "orange").length;
  return n ? n + " to fix, no PR" : "No fix PR yet";
}
