const http = require("http");
const fs = require("fs");
const path = require("path");
const crypto = require("crypto");
const { hashPassword, verifyPassword, loadDb, saveDb } = require("./db.js");
const { getCorrectAnswer, isAnswerCorrect } = require("./studingo-core.js");

const PORT = process.env.STUDINGO_PORT || 4175;
const ROOT = __dirname;

const MIME = {
  ".html": "text/html; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".js": "application/javascript; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".webmanifest": "application/manifest+json; charset=utf-8",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
};

const NO_CACHE_HEADERS = {
  "Cache-Control": "no-store, no-cache, must-revalidate, max-age=0",
  "Pragma": "no-cache",
  "Expires": "0",
};

function sendJson(res, status, data) {
  res.writeHead(status, {
    "Content-Type": "application/json; charset=utf-8",
    ...NO_CACHE_HEADERS,
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Headers": "Content-Type, Authorization",
    "Access-Control-Allow-Methods": "GET, POST, PUT, PATCH, DELETE, OPTIONS",
  });
  res.end(JSON.stringify(data));
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    let raw = "";
    req.on("data", (chunk) => {
      raw += chunk;
      if (raw.length > 1e6) reject(new Error("Payload too large"));
    });
    req.on("end", () => {
      try {
        resolve(raw ? JSON.parse(raw) : {});
      } catch (e) {
        reject(new Error("Invalid JSON"));
      }
    });
  });
}

function sanitizeUser(u) {
  const { passwordHash, ...safe } = u;
  return safe;
}

function getAuthUser(req, db) {
  const auth = req.headers.authorization || "";
  const token = auth.startsWith("Bearer ") ? auth.slice(7).trim() : "";
  if (!token || !db.sessions[token]) return null;
  const userId = db.sessions[token];
  const user = db.users.find((u) => u.id === userId);
  return user ? { user, token } : null;
}

function createAppServer() {
  return http.createServer(async (req, res) => {
    const urlPath = (req.url || "/").split("?")[0];
    const method = req.method || "GET";

    // API Routes
    if (urlPath.startsWith("/api/")) {
      if (method === "OPTIONS") {
        return sendJson(res, 204, {});
      }
      const db = loadDb();
      try {
        // Signup
        if (urlPath === "/api/auth/signup" && method === "POST") {
          const { name, email, password } = await readBody(req);
          if (!name || !email || !password || password.length < 6) {
            return sendJson(res, 400, { error: "يرجى إدخال الاسم والبريد وكلمة مرور من 6 أحرف على الأقل." });
          }
          const normEmail = email.trim().toLowerCase();
          if (db.users.some((u) => u.email === normEmail)) {
            return sendJson(res, 409, { error: "البريد الإلكتروني مسجل مسبقًا." });
          }
          const user = {
            id: `user-${crypto.randomUUID().slice(0, 8)}`,
            name: name.trim(),
            email: normEmail,
            passwordHash: hashPassword(password),
            role: "student",
            provider: "local",
            dailyGoalMinutes: 10,
            selectedSubjectIds: db.subjects.filter((s) => s.status === "published").slice(0, 1).map((s) => s.id),
            streak: 1,
            xp: 0,
            hearts: 5,
            maxHearts: 5,
          };
          db.users.push(user);
          db.progress[user.id] = { completedLessonIds: [], attempts: [] };
          const token = crypto.randomBytes(24).toString("hex");
          db.sessions[token] = user.id;
          saveDb(db);
          return sendJson(res, 201, { token, user: sanitizeUser(user) });
        }

        // Login
        if (urlPath === "/api/auth/login" && method === "POST") {
          const { email, password } = await readBody(req);
          const normEmail = (email || "").trim().toLowerCase();
          const user = db.users.find((u) => u.email === normEmail);
          if (!user || !verifyPassword(password || "", user.passwordHash)) {
            return sendJson(res, 401, { error: "بيانات الدخول غير صحيحة." });
          }
          const token = crypto.randomBytes(24).toString("hex");
          db.sessions[token] = user.id;
          saveDb(db);
          return sendJson(res, 200, { token, user: sanitizeUser(user) });
        }

        // Google Sign-In / Quick Create
        if (urlPath === "/api/auth/google" && method === "POST") {
          const { email, name } = await readBody(req);
          const normEmail = (email || "").trim().toLowerCase();
          if (!normEmail || !normEmail.includes("@")) {
            return sendJson(res, 400, { error: "بريد Google غير صالح." });
          }
          let user = db.users.find((u) => u.email === normEmail);
          if (!user) {
            user = {
              id: `user-${crypto.randomUUID().slice(0, 8)}`,
              name: (name || normEmail.split("@")[0]).trim(),
              email: normEmail,
              passwordHash: "",
              role: "student",
              provider: "google",
              dailyGoalMinutes: 10,
              selectedSubjectIds: db.subjects.filter((s) => s.status === "published").slice(0, 1).map((s) => s.id),
              streak: 1,
              xp: 0,
              hearts: 5,
              maxHearts: 5,
            };
            db.users.push(user);
            db.progress[user.id] = { completedLessonIds: [], attempts: [] };
          }
          const token = crypto.randomBytes(24).toString("hex");
          db.sessions[token] = user.id;
          saveDb(db);
          return sendJson(res, 200, { token, user: sanitizeUser(user) });
        }

        // Auth required below
        const authCtx = getAuthUser(req, db);
        if (!authCtx) {
          return sendJson(res, 401, { error: "يجب تسجيل الدخول أولًا." });
        }
        const { user, token } = authCtx;

        if (urlPath === "/api/auth/logout" && method === "POST") {
          delete db.sessions[token];
          saveDb(db);
          return sendJson(res, 200, { ok: true });
        }

        if (urlPath === "/api/me" && method === "GET") {
          return sendJson(res, 200, {
            user: sanitizeUser(user),
            progress: db.progress[user.id] || { completedLessonIds: [], attempts: [] },
          });
        }

        if (urlPath === "/api/me/plan" && method === "PUT") {
          const { dailyGoalMinutes, selectedSubjectIds } = await readBody(req);
          if (typeof dailyGoalMinutes === "number") {
            user.dailyGoalMinutes = dailyGoalMinutes;
          }
          if (Array.isArray(selectedSubjectIds)) {
            user.selectedSubjectIds = selectedSubjectIds;
          }
          saveDb(db);
          return sendJson(res, 200, { user: sanitizeUser(user) });
        }

        if (urlPath === "/api/curriculum" && method === "GET") {
          const subjects = db.subjects.filter((s) => s.status === "published").sort((a, b) => a.order - b.order);
          const units = db.units.filter((u) => u.status === "published").sort((a, b) => a.order - b.order);
          const lessons = db.lessons.filter((l) => l.status === "published").sort((a, b) => a.order - b.order);
          return sendJson(res, 200, { subjects, units, lessons });
        }

        if (urlPath === "/api/progress/answer" && method === "POST") {
          const { lessonId, exerciseId, answer } = await readBody(req);
          const lesson = db.lessons.find((l) => l.id === lessonId);
          const ex = lesson && lesson.exercises.find((e) => e.id === exerciseId);
          if (!ex) return sendJson(res, 404, { error: "السؤال غير موجود." });

          const isCorrect = isAnswerCorrect(ex, answer);

          if (isCorrect) user.xp += 10;
          else user.hearts = Math.max(0, user.hearts - 1);

          if (!db.progress[user.id]) db.progress[user.id] = { completedLessonIds: [], attempts: [] };
          db.progress[user.id].attempts.push({
            lessonId,
            exerciseId,
            isCorrect,
            timestamp: Date.now(),
          });
          saveDb(db);
          return sendJson(res, 200, {
            isCorrect,
            correctAnswer: getCorrectAnswer(ex),
            correctMessage: ex.correctMessage || "",
            wrongExplanation: ex.wrongExplanation ?? ex.explanation ?? "",
            explanation: ex.wrongExplanation ?? ex.explanation ?? "",
            xp: user.xp,
            hearts: user.hearts,
          });
        }

        if (urlPath === "/api/progress/complete" && method === "POST") {
          const { lessonId } = await readBody(req);
          if (!db.progress[user.id]) db.progress[user.id] = { completedLessonIds: [], attempts: [] };
          if (!db.progress[user.id].completedLessonIds.includes(lessonId)) {
            db.progress[user.id].completedLessonIds.push(lessonId);
            user.xp += 20;
          }
          saveDb(db);
          return sendJson(res, 200, {
            user: sanitizeUser(user),
            progress: db.progress[user.id],
          });
        }

        // Admin RBAC Routes
        if (urlPath.startsWith("/api/admin/")) {
          if (user.role !== "admin") {
            return sendJson(res, 403, { error: "غير مصرح: هذه الصفحة للمشرفين فقط." });
          }

          if (urlPath === "/api/admin/content" && method === "GET") {
            return sendJson(res, 200, {
              subjects: db.subjects,
              units: db.units,
              lessons: db.lessons,
            });
          }

          if (urlPath === "/api/admin/subjects" && method === "POST") {
            const { title, description, status } = await readBody(req);
            if (!title) return sendJson(res, 400, { error: "عنوان المادة مطلوب." });
            const subj = {
              id: `subj-${crypto.randomUUID().slice(0, 6)}`,
              title: title.trim(),
              description: (description || "").trim(),
              status: status === "draft" ? "draft" : "published",
              order: db.subjects.length + 1,
            };
            db.subjects.push(subj);
            saveDb(db);
            return sendJson(res, 201, subj);
          }

          if (urlPath.startsWith("/api/admin/subjects/") && method === "PATCH") {
            const id = urlPath.split("/").pop();
            const subj = db.subjects.find((s) => s.id === id);
            if (!subj) return sendJson(res, 404, { error: "المادة غير موجودة." });
            const body = await readBody(req);
            if (body.status) subj.status = body.status;
            if (body.title) subj.title = body.title;
            saveDb(db);
            return sendJson(res, 200, subj);
          }

          if (urlPath.startsWith("/api/admin/subjects/") && method === "DELETE") {
            const id = urlPath.split("/").pop();
            db.subjects = db.subjects.filter((s) => s.id !== id);
            saveDb(db);
            return sendJson(res, 200, { ok: true });
          }

          if (urlPath === "/api/admin/units" && method === "POST") {
            const { subjectId, title, subtitle } = await readBody(req);
            if (!subjectId || !title) return sendJson(res, 400, { error: "بيانات الوحدة ناقصة." });
            const unit = {
              id: `unit-${crypto.randomUUID().slice(0, 6)}`,
              subjectId,
              title: title.trim(),
              subtitle: (subtitle || "").trim(),
              order: db.units.length + 1,
              status: "published",
            };
            db.units.push(unit);
            saveDb(db);
            return sendJson(res, 201, unit);
          }

          if (urlPath === "/api/admin/lessons" && method === "POST") {
            const { unitId, title } = await readBody(req);
            if (!unitId || !title) return sendJson(res, 400, { error: "بيانات الدرس ناقصة." });
            const lesson = {
              id: `lesson-${crypto.randomUUID().slice(0, 6)}`,
              unitId,
              title: title.trim(),
              order: db.lessons.length + 1,
              status: "published",
              exercises: [],
            };
            db.lessons.push(lesson);
            saveDb(db);
            return sendJson(res, 201, lesson);
          }

          if (urlPath === "/api/admin/exercises" && method === "POST") {
            const { lessonId, type, prompt, choices, correctAnswer, correctAnswers, correctMessage, wrongExplanation, explanation } = await readBody(req);
            const lesson = db.lessons.find((l) => l.id === lessonId);
            const hasCorrectAnswer =
              correctAnswer !== null &&
              correctAnswer !== undefined &&
              String(correctAnswer).trim() !== "";
            if (!lesson || !prompt || !hasCorrectAnswer) {
              return sendJson(res, 400, { error: "بيانات السؤال غير مكتملة." });
            }
            const ex = {
              id: `ex-${crypto.randomUUID().slice(0, 6)}`,
              type: type || "mcq",
              prompt: prompt.trim(),
              choices: Array.isArray(choices) ? choices : [],
              correctAnswer: String(correctAnswer).trim(),
              correctAnswers: Array.isArray(correctAnswers)
                ? correctAnswers.map((answer) => String(answer).trim()).filter(Boolean)
                : [],
              correctMessage: (correctMessage || "").trim(),
              wrongExplanation: (wrongExplanation ?? explanation ?? "").trim(),
              explanation: (wrongExplanation ?? explanation ?? "").trim(),
            };
            lesson.exercises.push(ex);
            saveDb(db);
            return sendJson(res, 201, ex);
          }
        }

        return sendJson(res, 404, { error: "المسار غير موجود." });
      } catch (err) {
        return sendJson(res, 500, { error: err.message || "خطأ في الخادم" });
      }
    }

    // Static files
    const relPath = urlPath === "/" ? "index.html" : urlPath.replace(/^\/+/, "");
    const filePath = path.join(ROOT, relPath);
    if (!filePath.startsWith(ROOT)) {
      res.writeHead(403, NO_CACHE_HEADERS);
      return res.end("Forbidden");
    }
    fs.readFile(filePath, (err, data) => {
      if (err) {
        res.writeHead(404, NO_CACHE_HEADERS);
        return res.end("Not Found");
      }
      const ext = path.extname(filePath);
      res.writeHead(200, {
        "Content-Type": MIME[ext] || "application/octet-stream",
        ...NO_CACHE_HEADERS,
      });
      res.end(data);
    });
  });
}

if (require.main === module) {
  const server = createAppServer();
  server.listen(PORT, "0.0.0.0", () => {
    console.log(`Studingo server running at http://localhost:${PORT}`);
  });
}

module.exports = { createAppServer };
