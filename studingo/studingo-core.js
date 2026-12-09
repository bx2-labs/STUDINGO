/**
 * Studingo Core Engine
 * Sequential Learning Path, Hearts, Streak, XP, and Lesson Feedback.
 */

const STUDINGO_KEY = "studingo_state_v1";

function createInitialStudingoState() {
  return {
    streak: 5,
    xp: 120,
    hearts: 5,
    maxHearts: 5,
    units: [
      {
        id: "unit-1",
        title: "الوحدة ١: التحيات والأساسيات",
        subtitle: "تعلّم عبارات الترحيب والتعارف اليومية",
        lessons: [
          {
            id: "lesson-1",
            title: "التحيات",
            status: "completed", // completed | current | locked
            exercises: [
              {
                id: "ex-1",
                prompt: "اختر الترجمة الصحيحة لعبارة: «صباح الخير»",
                choices: ["Good morning", "Good night", "See you later", "Thank you"],
                correctIndex: 0,
              },
              {
                id: "ex-2",
                prompt: "اختر الترجمة الصحيحة لكلمة: «شكرًا»",
                choices: ["Please", "Sorry", "Thank you", "Hello"],
                correctIndex: 2,
              },
            ],
          },
          {
            id: "lesson-2",
            title: "التعارف",
            status: "current",
            exercises: [
              {
                id: "ex-3",
                prompt: "اختر الترجمة الصحيحة لعبارة: «ما اسمك؟»",
                choices: [
                  "Where are you from?",
                  "What is your name?",
                  "How old are you?",
                  "How are you?",
                ],
                correctIndex: 1,
              },
              {
                id: "ex-4",
                prompt: "اختر الترجمة الصحيحة لعبارة: «أنا طالب»",
                choices: [
                  "I am a teacher",
                  "I am a doctor",
                  "I am a student",
                  "I am at home",
                ],
                correctIndex: 2,
              },
            ],
          },
          {
            id: "lesson-3",
            title: "الأرقام",
            status: "locked",
            exercises: [
              {
                id: "ex-5",
                prompt: "اختر الترجمة الصحيحة للرقم: «ثلاثة»",
                choices: ["One", "Two", "Three", "Four"],
                correctIndex: 2,
              },
            ],
          },
        ],
      },
    ],
  };
}

function findLesson(state, lessonId) {
  for (const unit of state.units) {
    const lesson = unit.lessons.find((l) => l.id === lessonId);
    if (lesson) return { unit, lesson };
  }
  return null;
}

function checkExerciseAnswer(state, lessonId, exerciseIndex, selectedIndex) {
  const found = findLesson(state, lessonId);
  if (!found) return null;
  const exercise = found.lesson.exercises[exerciseIndex];
  if (!exercise) return null;

  const isCorrect = selectedIndex === exercise.correctIndex;
  if (isCorrect) {
    state.xp += 10;
  } else {
    state.hearts = Math.max(0, state.hearts - 1);
  }

  return {
    isCorrect,
    correctAnswer: exercise.choices[exercise.correctIndex],
    hearts: state.hearts,
    xp: state.xp,
  };
}

function completeLesson(state, lessonId) {
  const found = findLesson(state, lessonId);
  if (!found) return false;
  const { unit, lesson } = found;
  lesson.status = "completed";
  state.xp += 20;

  const idx = unit.lessons.findIndex((l) => l.id === lessonId);
  if (idx >= 0 && idx + 1 < unit.lessons.length) {
    if (unit.lessons[idx + 1].status === "locked") {
      unit.lessons[idx + 1].status = "current";
    }
  }
  return true;
}

if (typeof module !== "undefined" && module.exports) {
  module.exports = {
    STUDINGO_KEY,
    createInitialStudingoState,
    findLesson,
    checkExerciseAnswer,
    completeLesson,
  };
}
