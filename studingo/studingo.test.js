const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { createAppServer } = require("./server.js");
const { formatOrderedTokens, getCorrectAnswer, getExerciseFeedback, isAnswerCorrect } = require("./studingo-core.js");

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
  return { status: res.status, data, headers: res.headers };
}

test("quiz answer matching accepts index, Arabic letter, and trimmed choice text", () => {
  const choices = ["الخيار الأول", "الخيار الثاني", "الخيار الثالث", "الخيار الرابع"];
  for (const correctAnswer of [1, "1", "ب", " الخيار الثاني "]) {
    const exercise = { choices, correctAnswer };
    assert.equal(getCorrectAnswer(exercise), "الخيار الثاني");
    assert.equal(isAnswerCorrect(exercise, " الخيار الثاني "), true);
  }
  assert.equal(isAnswerCorrect({ choices, correctAnswer: 0 }, "الخيار الأول"), true);
  assert.equal(isAnswerCorrect({ choices, correctAnswer: "3" }, "الخيار الرابع"), true);
  assert.equal(isAnswerCorrect({ choices, correctAnswer: "ج" }, 2), true);
  assert.equal(isAnswerCorrect({ choices, correctAnswer: 1 }, "الخيار الأول"), false);
});

test("order answers preserve token order and accept alternate correct phrasing", () => {
  const answer = formatOrderedTokens(["if", "(", "age", "=", "0", ")"]);
  const exercise = {
    type: "order",
    choices: ["if", "(", "age", "=", "0", ")"],
    correctAnswer: "if ( age = 0 )",
    correctAnswers: ["if(age = 0)"],
  };

  assert.equal(answer, "if ( age = 0)");
  assert.equal(isAnswerCorrect(exercise, answer), true);
  assert.equal(isAnswerCorrect({ ...exercise, correctAnswers: ["si ( age = 0)"] }, "si ( age = 0)"), true);
  assert.equal(isAnswerCorrect({ ...exercise, correctAnswers: [""] }, "other"), false);
});

test("answer comparison adapts to Arabic, French, and code expressions", () => {
  assert.equal(isAnswerCorrect({
    type: "text",
    correctAnswer: "أُحِبُّ اللغة العربية",
  }, "احب  اللغة العربية"), true);

  assert.equal(isAnswerCorrect({
    type: "text",
    correctAnswer: "Bonjour, le monde!",
    correctAnswers: ["Salut, tout le monde!"],
  }, "  BONJOUR ,  le monde !  "), true);
  assert.equal(isAnswerCorrect({
    type: "text",
    correctAnswer: "élève",
  }, "eleve"), false);

  const codeExercise = {
    type: "order",
    choices: ["if", "(", "age", "=", "0", ")"],
    correctAnswer: "if(age=0)",
    correctAnswers: ["if ( age = 0 )"],
  };
  assert.equal(isAnswerCorrect(codeExercise, "if ( age = 0 )"), true);
  assert.equal(isAnswerCorrect(codeExercise, "if(age=1)"), false);
  assert.equal(isAnswerCorrect(codeExercise, "IF(age=0)"), false);
  assert.equal(isAnswerCorrect({
    type: "order",
    choices: ["a", "+", "b"],
    correctAnswer: "a+b",
  }, "a + b"), true);
  assert.equal(isAnswerCorrect({
    type: "order",
    choices: ["a", "+", "b"],
    correctAnswer: "a+b",
  }, "a - b"), false);
});

test("quiz feedback keeps success and wrong-answer messages separate", () => {
  const exercise = {
    choices: ["الخيار الأول", "الخيار الثاني"],
    correctAnswer: "ب",
    correctMessage: "أحسنت! إجابة موفقة.",
    wrongExplanation: "راجع الفرق بين الخيارين.",
    explanation: "راجع الفرق بين الخيارين.",
  };

  assert.deepEqual(getExerciseFeedback(exercise, true), {
    text: "أحسنت! إجابة موفقة.",
    explanation: "",
  });
  assert.deepEqual(getExerciseFeedback(exercise, false), {
    text: "إجابة غير صحيحة. الصحيح: الخيار الثاني",
    explanation: "راجع الفرق بين الخيارين.",
  });
  assert.deepEqual(getExerciseFeedback({ ...exercise, wrongExplanation: undefined }, false, {
    explanation: "توضيح قديم",
  }), {
    text: "إجابة غير صحيحة. الصحيح: الخيار الثاني",
    explanation: "توضيح قديم",
  });
  assert.deepEqual(getExerciseFeedback(exercise, true, { correct_message: "" }), {
    text: "أحسنت! إجابة موفقة.",
    explanation: "",
  });
  assert.deepEqual(getExerciseFeedback(exercise, false, {
    wrong_explanation: "",
    explanation: "",
  }), {
    text: "إجابة غير صحيحة. الصحيح: الخيار الثاني",
    explanation: "راجع الفرق بين الخيارين.",
  });
});

test("admin route leads to the authenticated dashboard and logo is served", async () => {
  const home = await fetch(`${baseUrl}/`);
  assert.equal(home.status, 200);
  assert.match(home.headers.get("cache-control"), /no-store/);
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
  const rootVercelConfig = JSON.parse(fs.readFileSync(path.join(__dirname, "..", "vercel.json"), "utf8"));
  for (const config of [vercelConfig, rootVercelConfig]) {
    const cacheHeader = config.headers[0].headers.find((header) => header.key === "Cache-Control");
    assert.match(cacheHeader.value, /no-store/);
  }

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

  const manifestResponse = await fetch(`${baseUrl}/manifest.webmanifest`);
  assert.equal(manifestResponse.status, 200);
  assert.match(manifestResponse.headers.get("content-type"), /application\/manifest\+json/);
  const manifest = await manifestResponse.json();
  assert.equal(manifest.display, "standalone");
  assert.equal(manifest.name, "Studingo");
  assert.equal(manifest.background_color, "#50a969");
  assert.equal(manifest.start_url, "./index.html");
  assert.ok(manifest.icons.some((icon) => icon.src === "./images/icon-512.png" && icon.sizes === "512x512"));

  for (const iconPath of ["/images/icon-192.png", "/images/icon-512.png"]) {
    const icon = await fetch(`${baseUrl}${iconPath}`);
    assert.equal(icon.status, 200);
    assert.match(icon.headers.get("content-type"), /image\/png/);
  }

  const serviceWorker = await fetch(`${baseUrl}/service-worker.js`);
  assert.equal(serviceWorker.status, 200);
  assert.match(serviceWorker.headers.get("content-type"), /javascript/);
  const serviceWorkerSource = await serviceWorker.text();
  assert.match(serviceWorkerSource, /cache:\s*"no-store"/);
  assert.doesNotMatch(serviceWorkerSource, /cache\.(?:put|addAll)\(/);

  const supabaseConfig = fs.readFileSync(path.join(__dirname, "supabase-config.js"), "utf8");
  assert.match(supabaseConfig, /cache:\s*"no-store"/);

  const pwaScript = fs.readFileSync(path.join(__dirname, "pwa.js"), "utf8");
  assert.match(pwaScript, /updateViaCache:\s*"none"/);
  assert.match(pwaScript, /registration\.update\(\)/);
});

test("materials preview uses flat subject expansion and routes question edits to the full form", () => {
  const preview = fs.readFileSync(path.join(__dirname, "materials-preview.html"), "utf8");
  assert.match(preview, /data-toggle-subject/);
  assert.match(preview, /preview-subjects/);
  assert.match(preview, /index\.html\?view=admin&editExercise=/);
  assert.doesNotMatch(preview, /data-save-exercise/);
  assert.doesNotMatch(preview, /data-edit-form="exercise"/);

  const app = fs.readFileSync(path.join(__dirname, "app.js"), "utf8");
  assert.match(app, /const editExerciseId/);
  assert.match(app, /function loadExerciseForEditing/);
  assert.match(app, /adm-ex-correct-message/);
  assert.match(app, /adm-ex-wrong-explanation/);
});

test("signup, google login, plan update, and quiz flow", async () => {
  const email = `test.${Date.now()}@studingo.local`;
  const signup = await req("/api/auth/signup", {
    method: "POST",
    body: JSON.stringify({ name: "طالب اختبار", email, password: "Password123!" }),
  });
  assert.equal(signup.status, 201);
  assert.match(signup.headers.get("cache-control"), /no-store/);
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

  const exercise = await req("/api/admin/exercises", {
    method: "POST",
    headers: { Authorization: `Bearer ${adminLogin.data.token}` },
    body: JSON.stringify({
      lessonId: "lesson-1",
      type: "text",
      prompt: "اكتب التحية بالفرنسية",
      choices: [],
      correctAnswer: "bonjour",
      correctAnswers: ["salut"],
    }),
  });
  assert.equal(exercise.status, 201);
  assert.deepEqual(exercise.data.correctAnswers, ["salut"]);
  const alternateAnswer = await req("/api/progress/answer", {
    method: "POST",
    headers: { Authorization: `Bearer ${adminLogin.data.token}` },
    body: JSON.stringify({
      lessonId: "lesson-1",
      exerciseId: exercise.data.id,
      answer: "salut",
    }),
  });
  assert.equal(alternateAnswer.status, 200);
  assert.equal(alternateAnswer.data.isCorrect, true);
});
