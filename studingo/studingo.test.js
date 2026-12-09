const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { createAppServer } = require("./server.js");

let server;
let baseUrl;

test.before(async () => {
  server = createAppServer();
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const addr = server.address();
  baseUrl = `http://127.0.0.1:${addr.port}`;
});

test.after(async () => {
  await new Promise((resolve) => server.close(resolve));
});

async function req(path, options = {}) {
  const res = await fetch(`${baseUrl}${path}`, {
    ...options,
    headers: { "Content-Type": "application/json", ...(options.headers || {}) },
  });
  const data = await res.json().catch(() => ({}));
  return { status: res.status, data };
}

test("admin route leads to the authenticated dashboard and logo is served", async () => {
  const home = await fetch(`${baseUrl}/`);
  assert.equal(home.status, 200);
  assert.match(await home.text(), /Studingo/);

  const dashboard = await fetch(`${baseUrl}/studach.html`);
  assert.equal(dashboard.status, 200);
  assert.match(await dashboard.text(), /index\.html\?view=admin/);

  const rootIndex = fs.readFileSync(path.join(__dirname, "..", "index.html"), "utf8");
  assert.match(rootIndex, /url=\/studingo\/index\.html/);
  assert.match(rootIndex, /location\.replace\("\/studingo\/index\.html"\)/);

  const rootRoute = fs.readFileSync(path.join(__dirname, "..", "studach.html"), "utf8");
  assert.match(rootRoute, /studingo\/studach\.html/);
  assert.match(rootRoute, /window\.location\.replace/);

  const vercelConfig = JSON.parse(fs.readFileSync(path.join(__dirname, "vercel.json"), "utf8"));
  assert.equal(vercelConfig.cleanUrls, true);
  assert.equal(vercelConfig.public, undefined);

  const dashboardRoute = fs.readFileSync(path.join(__dirname, "studach.html"), "utf8");
  assert.match(dashboardRoute, /profile\.role !== "admin"/);
  assert.match(dashboardRoute, /window\.location\.replace\("index\.html"\)/);

  const app = fs.readFileSync(path.join(__dirname, "app.js"), "utf8");
  assert.doesNotMatch(app, /showAlert\([^)]*المشرف/);
  const index = fs.readFileSync(path.join(__dirname, "index.html"), "utf8");
  assert.match(index, /id="admin-tab-btn" class="nav-pill hidden"/);
  assert.match(index, /id="admin-view" class="hidden"/);

  const logo = await fetch(`${baseUrl}/images/logo.png`);
  assert.equal(logo.status, 200);
  assert.match(logo.headers.get("content-type"), /image\/png/);
  assert.ok((await logo.arrayBuffer()).byteLength > 0);
});

test("signup, google login, plan update, and quiz flow", async () => {
  const email = `test.${Date.now()}@studingo.local`;
  const signup = await req("/api/auth/signup", {
    method: "POST",
    body: JSON.stringify({ name: "طالب اختبار", email, password: "Password123!" }),
  });
  assert.equal(signup.status, 201);
  const token = signup.data.token;

  const plan = await req("/api/me/plan", {
    method: "PUT",
    headers: { Authorization: `Bearer ${token}` },
    body: JSON.stringify({ dailyGoalMinutes: 20, selectedSubjectIds: ["subj-prog"] }),
  });
  assert.equal(plan.status, 200);
  assert.equal(plan.data.user.dailyGoalMinutes, 20);

  const ans = await req("/api/progress/answer", {
    method: "POST",
    headers: { Authorization: `Bearer ${token}` },
    body: JSON.stringify({ lessonId: "lesson-1", exerciseId: "ex-1", answer: "const" }),
  });
  assert.equal(ans.status, 200);
  assert.equal(ans.data.isCorrect, true);

  const comp = await req("/api/progress/complete", {
    method: "POST",
    headers: { Authorization: `Bearer ${token}` },
    body: JSON.stringify({ lessonId: "lesson-1" }),
  });
  assert.equal(comp.status, 200);
  assert.ok(comp.data.progress.completedLessonIds.includes("lesson-1"));

  const gLogin = await req("/api/auth/google", {
    method: "POST",
    body: JSON.stringify({ email: `g.${Date.now()}@gmail.com`, name: "Google User" }),
  });
  assert.equal(gLogin.status, 200);
  assert.ok(gLogin.data.token);
});

test("enforces server-side RBAC for admin routes", async () => {
  const studentLogin = await req("/api/auth/login", {
    method: "POST",
    body: JSON.stringify({ email: "student@studingo.local", password: "Student123!" }),
  });
  assert.equal(studentLogin.status, 200);

  const forbidden = await req("/api/admin/content", {
    headers: { Authorization: `Bearer ${studentLogin.data.token}` },
  });
  assert.equal(forbidden.status, 403);

  const adminLogin = await req("/api/auth/login", {
    method: "POST",
    body: JSON.stringify({ email: "admin@studingo.local", password: "Admin123!" }),
  });
  assert.equal(adminLogin.status, 200);

  const allowed = await req("/api/admin/content", {
    headers: { Authorization: `Bearer ${adminLogin.data.token}` },
  });
  assert.equal(allowed.status, 200);
  assert.ok(Array.isArray(allowed.data.subjects));
});
