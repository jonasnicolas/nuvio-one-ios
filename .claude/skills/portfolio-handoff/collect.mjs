#!/usr/bin/env node
// Portfolio handoff collector.
//
// Walks every git checkout under a root directory (default: the parent of
// this repo, which in a cloud session is /home/user) and prints a FACTS
// DIGEST in Markdown: remote, history span, stack, recent merges, the
// "read before you touch" index out of CLAUDE.md / AGENTS.md, the docs
// inventory, open-item headings and load-bearing rule headlines.
//
// It writes nothing but stdout (or --out). It never reads .env files, and
// every line goes through redact() before it is printed, because the digest
// is meant to be handed to an OUTSIDE assistant.
//
// Usage:
//   node collect.mjs [--root /home/user] [--out file.md] [--only a,b]
//   node collect.mjs --self-test
//
// No dependencies: node >= 18 and git on PATH.

import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, readdirSync, statSync, writeFileSync } from "node:fs";
import { basename, dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));

// ---------------------------------------------------------------- redaction
// Ordered: the specific shapes first, so a generic rule does not eat a
// token's prefix and leave the rest readable.
const REDACTIONS = [
  [/-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----/g, "[redacted:private-key]"],
  [/\b(?:sk|pk|rk)[-_](?:live|test|proj|or)?[-_]?[A-Za-z0-9_-]{16,}\b/g, "[redacted:api-key]"],
  [/\bgh[pousr]_[A-Za-z0-9]{20,}\b/g, "[redacted:github-token]"],
  [/\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/g, "[redacted:jwt]"],
  [/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g, "[redacted:email]"],
  [/\b(?:\d{1,3}\.){3}\d{1,3}\b/g, "[redacted:ip]"],
  [/\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b/gi, "[redacted:uuid]"],
  // Apple team / key ids and similar: 10 upper-alnum chars with BOTH a
  // digit and a letter, so ordinary SHOUTED words survive.
  [/\b(?=[A-Z0-9]{10}\b)(?=[A-Z0-9]*\d)(?=[A-Z0-9]*[A-Z])[A-Z0-9]{10}\b/g, "[redacted:id]"],
  // No "/" or "-" in the class: branch slugs and paths are made of those
  // and are exactly what the digest is for. A real secret this misses is
  // still caught by the prefix rules above or the key=value rule below.
  [/\b[A-Za-z0-9+_]{32,}={0,2}/g, "[redacted:long-token]"],
  [/((?:password|passwd|secret|token|api[_-]?key)\s*[:=]\s*)\S+/gi, "$1[redacted]"],
];

export function redact(text) {
  let out = text;
  for (const [re, rep] of REDACTIONS) out = out.replace(re, rep);
  return out;
}

// ------------------------------------------------------------------ helpers
function git(repo, args) {
  try {
    return execFileSync("git", ["-C", repo, ...args], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }).trim();
  } catch {
    return "";
  }
}
const read = (p) => (existsSync(p) ? readFileSync(p, "utf8") : "");
const firstHeading = (md) => (md.match(/^#\s+(.+)$/m) || [])[1]?.trim() || "";

/** Text of a `## ...` section whose heading matches re, up to the next `## `. */
export function section(md, re) {
  const lines = md.split("\n");
  const start = lines.findIndex((l) => /^##\s/.test(l) && re.test(l));
  if (start < 0) return "";
  let end = lines.findIndex((l, i) => i > start && /^##\s/.test(l));
  if (end < 0) end = lines.length;
  return lines.slice(start + 1, end).join("\n");
}

/** First column of every markdown table row in a block (header + rule skipped). */
export function tableFirstColumn(block) {
  const rows = block.split("\n").filter((l) => /^\s*\|/.test(l));
  return rows
    .slice(2)
    .map((r) => r.split("|")[1]?.trim())
    .filter(Boolean)
    .map((c) => c.replace(/\s+/g, " "));
}

/** Bold lead of each top-level bullet: "- **Thing.** rest" -> "Thing." */
export function bulletHeadlines(block) {
  return block
    .split("\n")
    .filter((l) => /^- \*\*/.test(l))
    .map((l) => (l.match(/^- \*\*(.+?)\*\*/) || [])[1])
    .filter(Boolean);
}

function stackOf(repo) {
  const tags = [];
  const pkg = read(join(repo, "package.json"));
  const fePkg = read(join(repo, "frontend", "package.json"));
  for (const raw of [pkg, fePkg]) {
    if (!raw) continue;
    let j;
    try { j = JSON.parse(raw); } catch { continue; }
    const d = { ...j.dependencies, ...j.devDependencies };
    const pick = [
      ["next", "Next.js"], ["react", "React"], ["vite", "Vite"], ["tailwindcss", "Tailwind"],
      ["prisma", "Prisma"], ["@supabase/supabase-js", "Supabase"], ["@tanstack/react-query", "TanStack Query"],
      ["@capacitor/core", "Capacitor"], ["@fullcalendar/react", "FullCalendar"], ["playwright", "Playwright"],
      ["vitest", "Vitest"],
    ];
    for (const [k, name] of pick) if (d[k]) tags.push(`${name} ${String(d[k]).replace(/^[\^~]/, "")}`);
  }
  const req = read(join(repo, "requirements.txt")) + read(join(repo, "backend", "requirements.txt"));
  if (/fastapi/i.test(req)) tags.push("FastAPI");
  if (existsSync(join(repo, "project.yml"))) tags.push("XcodeGen / Swift");
  if (existsSync(join(repo, "docker-compose.yml"))) tags.push("Docker Compose");
  if (existsSync(join(repo, "vercel.json"))) tags.push("Vercel");
  if (existsSync(join(repo, "supabase"))) tags.push("Supabase functions/migrations");
  return [...new Set(tags)];
}

function docsInventory(repo) {
  const out = [];
  for (const f of readdirSync(repo)) {
    if (f.endsWith(".md") && statSync(join(repo, f)).isFile()) out.push(f);
  }
  const docs = join(repo, "docs");
  if (existsSync(docs)) for (const f of readdirSync(docs)) if (f.endsWith(".md")) out.push(`docs/${f}`);
  const skills = join(repo, ".claude", "skills");
  if (existsSync(skills)) for (const f of readdirSync(skills)) out.push(`.claude/skills/${f}/`);
  return out.sort().map((p) => {
    const h = p.endsWith("/") ? "" : firstHeading(read(join(repo, p)));
    return h ? `${p} — ${h}` : p;
  });
}

function openItems(repo) {
  const md = read(join(repo, "docs", "OPEN_ITEMS.md")) || read(join(repo, "docs", "KNOWN_ISSUES.md"));
  if (!md) return [];
  return md
    .split("\n")
    .filter((l) => /^##\s/.test(l))
    .map((l) => l.replace(/^##\s+/, "").trim());
}

function collectRepo(repo) {
  const name = basename(repo);
  const instructions = read(join(repo, "CLAUDE.md")) + "\n" + read(join(repo, "AGENTS.md"));
  const readFirst = tableFirstColumn(section(instructions, /read the doc/i));
  const rules = [
    ...bulletHeadlines(section(instructions, /facts that have caught|load-bearing|rules/i)),
  ];
  const readme = read(join(repo, "README.md"));
  const readmeLead = readme.split("\n\n").find((p) => p.trim() && !p.startsWith("#") && !p.startsWith("[!")) || "";
  const count = git(repo, ["rev-list", "--count", "HEAD"]);
  const first = git(repo, ["log", "--reverse", "--format=%ad", "--date=short"]).split("\n")[0];
  const last = git(repo, ["log", "-1", "--format=%ad", "--date=short"]);
  // A GitHub merge's subject is "Merge pull request #N from <branch>"; the
  // PR title is the first body line, which says what actually shipped.
  const merges = git(repo, ["log", "--merges", "--first-parent", "-12", "--format=%ad%x09%s%x09%b%x1e", "--date=short"])
    .split("\x1e").map((e) => e.trim()).filter(Boolean)
    .map((e) => {
      const [date, subj, body = ""] = e.split("\t");
      const pr = (subj.match(/#\d+/) || [""])[0];
      const title = body.split("\n").find((l) => l.trim()) || subj;
      return `${date} ${pr ? pr + " " : ""}${title.trim()}`;
    });
  const recent = merges.length ? merges
    : git(repo, ["log", "-12", "--format=%ad %s", "--date=short"]).split("\n").filter(Boolean);
  return {
    name,
    remote: git(repo, ["remote", "get-url", "origin"]).replace(/^https:\/\/[^@]+@/, "https://"),
    branch: git(repo, ["branch", "--show-current"]),
    count, first, last,
    title: firstHeading(readme) || firstHeading(instructions),
    readmeLead: readmeLead.replace(/\s+/g, " ").slice(0, 600),
    stack: stackOf(repo),
    readFirst, rules,
    docs: docsInventory(repo),
    open: openItems(repo),
    recent,
  };
}

function render(repos, root) {
  const L = [];
  L.push(`# Portfolio facts digest`);
  L.push("");
  L.push(`Generated ${new Date().toISOString().slice(0, 10)} by collect.mjs from ${repos.length} checkout(s) under \`${root}\`.`);
  L.push("This is RAW MATERIAL for the handoff document, not the document itself.");
  L.push("");
  for (const r of repos) {
    L.push(`## ${r.name}`);
    L.push("");
    if (r.title) L.push(`- **Title:** ${r.title}`);
    L.push(`- **Remote:** ${r.remote || "(none)"} — checked out on \`${r.branch || "?"}\``);
    L.push(`- **History:** ${r.count || "?"} commits, ${r.first || "?"} → ${r.last || "?"}`);
    if (r.stack.length) L.push(`- **Stack:** ${r.stack.join(", ")}`);
    if (r.readmeLead) L.push(`- **README lead:** ${r.readmeLead}`);
    L.push("");
    const list = (title, items, cap) => {
      if (!items.length) return;
      L.push(`### ${title} (${items.length})`);
      L.push("");
      for (const i of items.slice(0, cap)) L.push(`- ${i}`);
      if (items.length > cap) L.push(`- …and ${items.length - cap} more`);
      L.push("");
    };
    list("Read-before-you-touch index (from CLAUDE.md / AGENTS.md)", r.readFirst, 80);
    list("Load-bearing rule headlines", r.rules, 80);
    list("Recent merges", r.recent, 12);
    list("Open items / known issues (headings)", r.open, 60);
    list("Docs and skills", r.docs, 60);
  }
  return redact(L.join("\n"));
}

// ---------------------------------------------------------------- self-test
function selfTest() {
  let fail = 0;
  const ok = (c, m) => { console.log(`${c ? "PASS" : "FAIL"} ${m}`); if (!c) fail++; };
  // Must redact
  // [sample, the secret inside it that must not survive, label]
  const must = [
    ["mail someone@example.com today", "someone@example.com", "email"],
    ["host 203.0.113.7 on :443", "203.0.113.7", "ip"],
    ["Team ID VB6ABYSFQ3 here", "VB6ABYSFQ3", "10-char id"],
    ["key sk-or-v1-abcdefabcdefabcdefabcdef", "abcdefabcdefabcdefabcdef", "api key"],
    ["ghp_abcdefghijklmnopqrstuvwxyz0123", "ghp_abcdefghijklmnopqrstuvwxyz0123", "github token"],
    ["eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTYifQ.abcdefghijklmnop", "eyJhbGciOiJIUzI1NiJ9", "jwt"],
    ["id 41470835-ef6b-448b-87ab-f58eb2929660", "41470835-ef6b", "uuid"],
    ["password: hunter2hunter2", "hunter2hunter2", "password"],
  ];
  for (const [s, secret, what] of must) {
    const r = redact(s);
    ok(!r.includes(secret) && r.includes("[redacted"), `redacts ${what}`);
  }
  // Must NOT redact (the plant: an over-broad rule makes the digest useless)
  const keep = [
    "IMPORTANT read the doc first",
    "HIERARCHY.md §7 badges",
    "Next.js 16 App Router, React 19",
    "commit e695a55 merged PR #283",
    "W-14 CON HEALY, J.J. #8",
    "Fixes-Report: fb-17",
    "from jonasnicolas/claude/drivelogix-context-handoff-fdt3ik",
  ];
  for (const s of keep) ok(redact(s) === s, `keeps "${s}"`);
  // Parsers
  const md = "# T\n\n## Read the docs\n\n| Before | Read |\n|---|---|\n| touch A | a.md |\n| touch B | b.md |\n\n## Facts\n\n- **Rule one.** body\n  - **not top level** x\n- **Rule two** body\n\n## Next\n";
  ok(JSON.stringify(tableFirstColumn(section(md, /read the doc/i))) === '["touch A","touch B"]', "table first column");
  ok(JSON.stringify(bulletHeadlines(section(md, /facts/i))) === '["Rule one.","Rule two"]', "bullet headlines, top level only");
  ok(section(md, /nope/) === "", "missing section is empty, not a throw");
  console.log(fail ? `FAIL ${fail} check(s)` : "PASS all checks");
  process.exit(fail ? 1 : 0);
}

// -------------------------------------------------------------------- main
if (import.meta.url === `file://${process.argv[1]}` || resolve(process.argv[1] || "") === fileURLToPath(import.meta.url)) {
  const args = process.argv.slice(2);
  if (args.includes("--self-test")) selfTest();
  const opt = (k) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : undefined; };
  // Default root: two levels above the repo holding this skill's .claude dir.
  const root = resolve(opt("--root") || join(HERE, "..", "..", "..", ".."));
  const only = opt("--only")?.split(",").map((s) => s.trim().toLowerCase());
  const repos = readdirSync(root)
    .map((d) => join(root, d))
    .filter((p) => statSync(p).isDirectory() && existsSync(join(p, ".git")))
    .filter((p) => !only || only.includes(basename(p).toLowerCase()))
    .sort()
    .map(collectRepo);
  if (!repos.length) {
    console.error(`No git checkouts found under ${root}. Pass --root.`);
    process.exit(2);
  }
  const out = render(repos, root);
  const file = opt("--out");
  if (file) { writeFileSync(file, out); console.error(`Wrote ${file} (${out.length} chars, ${repos.length} repos)`); }
  else process.stdout.write(out + "\n");
}
