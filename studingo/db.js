const fs = require("fs");
const path = require("path");
const crypto = require("crypto");

const DATA_DIR = path.join(__dirname, "data");
const DB_PATH = path.join(DATA_DIR, "db.json");

function hashPassword(password) {
  const salt = crypto.randomBytes(16).toString("hex");
  const derived = crypto.scryptSync(password, salt, 64).toString("hex");
  return `${salt}:${derived}`;
}

function verifyPassword(password, stored) {
  const [salt, key] = (stored || "").split(":");
  if (!salt || !key) return false;
  const derived = crypto.scryptSync(password, salt, 64).toString("hex");
  return crypto.timingSafeEqual(Buffer.from(key, "hex"), Buffer.from(derived, "hex"));
}

function createSeedData() {
  return {
    users: [
      {
        id: "user-admin",
        name: "مشرف المنصة",
        email: "admin@studingo.local",
        passwordHash: hashPassword("Admin123!"),
        role: "admin",
        provider: "local",
        dailyGoalMinutes: 15,
        selectedSubjectIds: ["subj-prog"],
        streak: 12,
        xp: 450,
        hearts: 5,
        maxHearts: 5,
      },
      {
        id: "user-student",
        name: "طالب تجريبي",
        email: "student@studingo.local",
        passwordHash: hashPassword("Student123!"),
        role: "student",
        provider: "local",
        dailyGoalMinutes: 10,
        selectedSubjectIds: ["subj-prog"],
        streak: 5,
        xp: 120,
        hearts: 5,
        maxHearts: 5,
      },
    ],
    sessions: {},
    subjects: [
      {
        id: "subj-prog",
        title: "أساسيات البرمجة",
        description: "المتغيرات، الشروط، الحلقات، والدوال خطوة بخطوة",
        status: "published",
        order: 1,
      },
    ],
    units: [
      {
        id: "unit-1",
        subjectId: "subj-prog",
        title: "الوحدة ١: مدخل إلى البرمجة",
        subtitle: "المتغيرات، الطباعة، وأنواع البيانات",
        order: 1,
        status: "published",
      },
    ],
    lessons: [
      {
        id: "lesson-1",
        unitId: "unit-1",
        title: "المتغيرات والطباعة",
        order: 1,
        status: "published",
        exercises: [
          {
            id: "ex-1",
            type: "mcq",
            prompt: "ما الكلمة المفتاحية لتعريف متغير ثابت في JavaScript؟",
            choices: ["let", "const", "var", "static"],
            correctAnswer: "const",
            correctMessage: "",
            wrongExplanation: "تُستخدم const لتعريف متغير لا تتغير قيمته.",
            explanation: "تُستخدم const لتعريف متغير لا تتغير قيمته.",
          },
          {
            id: "ex-2",
            type: "true_false",
            prompt: "الدالة console.log() تُستخدم لطباعة المخرجات في الطرفية.",
            choices: ["صح", "خطأ"],
            correctAnswer: "صح",
            correctMessage: "",
            wrongExplanation: "نعم، console.log() تطبع القيم في وحدة التحكم.",
            explanation: "نعم، console.log() تطبع القيم في وحدة التحكم.",
          },
        ],
      },
      {
        id: "lesson-2",
        unitId: "unit-1",
        title: "الشروط والحلقات",
        order: 2,
        status: "published",
        exercises: [
          {
            id: "ex-3",
            type: "mcq",
            prompt: "أي جملة تُستخدم لاتخاذ قرار شرطي في البرمجة؟",
            choices: ["for", "if", "while", "return"],
            correctAnswer: "if",
            correctMessage: "",
            wrongExplanation: "جملة if تتحقق من شرط وتنفذ الكود إذا كان صحيحًا.",
            explanation: "جملة if تتحقق من شرط وتنفذ الكود إذا كان صحيحًا.",
          },
        ],
      },
    ],
    progress: {
      "user-student": {
        completedLessonIds: ["lesson-1"],
        attempts: [],
      },
      "user-admin": {
        completedLessonIds: ["lesson-1"],
        attempts: [],
      },
    },
  };
}

function loadDb() {
  if (!fs.existsSync(DATA_DIR)) {
    fs.mkdirSync(DATA_DIR, { recursive: true });
  }
  if (!fs.existsSync(DB_PATH)) {
    const seed = createSeedData();
    fs.writeFileSync(DB_PATH, JSON.stringify(seed, null, 2), "utf8");
    return seed;
  }
  const db = JSON.parse(fs.readFileSync(DB_PATH, "utf8"));
  for (const lesson of db.lessons || []) {
    for (const exercise of lesson.exercises || []) {
      exercise.correctMessage = exercise.correctMessage || "";
      exercise.wrongExplanation = exercise.wrongExplanation ?? exercise.explanation ?? "";
    }
  }
  return db;
}

function saveDb(db) {
  if (!fs.existsSync(DATA_DIR)) {
    fs.mkdirSync(DATA_DIR, { recursive: true });
  }
  const tmp = `${DB_PATH}.tmp`;
  fs.writeFileSync(tmp, JSON.stringify(db, null, 2), "utf8");
  fs.renameSync(tmp, DB_PATH);
}

module.exports = {
  hashPassword,
  verifyPassword,
  loadDb,
  saveDb,
};
