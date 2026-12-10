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

function getCorrectAnswer(exercise) {
  const choices = Array.isArray(exercise.choices) ? exercise.choices : [];
  return getChoiceAnswer(exercise.correctIndex ?? exercise.correctAnswer, choices);
}

function getChoiceAnswer(value, choices) {
  const answer = String(value ?? "").trim();
  const letterIndexes = { "أ": 0, "ب": 1, "ج": 2, "د": 3 };
  const index = /^\d+$/.test(answer) ? Number(answer) : letterIndexes[answer];

  if (Number.isInteger(index) && index >= 0 && index < choices.length) {
    return String(choices[index]).trim();
  }
  const matchingChoice = choices.find(
    (choice) => String(choice).trim().toLowerCase() === answer.toLowerCase()
  );
  return matchingChoice === undefined ? answer : String(matchingChoice).trim();
}

function isAnswerCorrect(exercise, answer) {
  const choices = Array.isArray(exercise.choices) ? exercise.choices : [];
  const correctAnswers = [
    exercise.correctIndex ?? exercise.correctAnswer,
    ...(Array.isArray(exercise.correctAnswers) ? exercise.correctAnswers : []),
  ];
  const answers = [getChoiceAnswer(answer, choices), ...correctAnswers.map((value) => getChoiceAnswer(value, choices))];
  const normalize = isCodeLikeAnswer(exercise, answers) ? normalizeCodeAnswer : normalizeTextAnswer;
  const submittedAnswer = normalize(answers[0]);
  return correctAnswers.some((correctAnswer) => {
    const normalizedCorrect = normalize(getChoiceAnswer(correctAnswer, choices));
    return normalizedCorrect !== "" && submittedAnswer === normalizedCorrect;
  });
}

function isCodeLikeAnswer(exercise, answers) {
  if (exercise.codeLang && exercise.codeLang !== "none") return true;
  const choices = Array.isArray(exercise.choices) ? exercise.choices : [];
  const combined = [...answers, ...choices].join(" ");
  if (/[=<>]/.test(combined) || /&&|\|\||\+\+|--/.test(combined)) return true;
  if (exercise.type === "order" && choices.some((choice) =>
    ["+", "-", "*", "/", "%", "&&", "||", "==", "===", "!=", "<=", ">=", "=", "<", ">"].includes(String(choice).trim())
  )) return true;
  return exercise.type === "order" &&
    /\b(?:if|for|while|switch|function|return|const|let|var|def|class)\b/i.test(combined) &&
    /[()[\]{}]/.test(combined);
}

function normalizeTextAnswer(answer) {
  return String(answer ?? "")
    .normalize("NFKC")
    .replace(/[\u0640\u064B-\u065F\u0670\u06D6-\u06ED]/g, "")
    .replace(/[أإآٱ]/g, "ا")
    .trim()
    .replace(/\s+([)\]}])/g, "$1")
    .replace(/\s*([,.;:!?،؛؟])\s*/g, "$1")
    .replace(/\s+/g, " ")
    .toLowerCase();
}

function normalizeCodeAnswer(answer) {
  const tokens = String(answer ?? "").normalize("NFKC").match(
    /"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`|[A-Za-z_$][A-Za-z0-9_$]*|\d+(?:\.\d+)?|>>>=|===|!==|<<=|>>=|\*\*=|&&=|\|\|=|\?\?=|=>|==|!=|<=|>=|&&|\|\||\+\+|--|\+=|-=|\*=|\/=|%=|\*\*|\?\.|\?\?|::|[^\s]/gu
  ) || [];
  return tokens.join("\u001f");
}

function formatOrderedTokens(tokens) {
  return tokens.reduce((answer, value) => {
    const token = String(value ?? "").trim();
    if (!token) return answer;
    if (!answer) return token;
    return /^[)\]}]/.test(token) ? `${answer}${token}` : `${answer} ${token}`;
  }, "");
}

function getExerciseFeedback(exercise, isCorrect, result) {
  const correctAnswer = result && result.correct_answer !== undefined
    ? getCorrectAnswer({ choices: exercise.choices, correctAnswer: result.correct_answer })
    : getCorrectAnswer(exercise);
  const correctMessage = result?.correct_message || exercise.correctMessage || "";
  const wrongExplanation =
    result?.wrong_explanation || result?.explanation || exercise.wrongExplanation || exercise.explanation || "";
  return {
    text: isCorrect
      ? correctMessage
      : `إجابة غير صحيحة. الصحيح: ${correctAnswer}`,
    explanation: isCorrect
      ? ""
      : wrongExplanation,
  };
}

function checkExerciseAnswer(state, lessonId, exerciseIndex, selectedIndex) {
  const found = findLesson(state, lessonId);
  if (!found) return null;
  const exercise = found.lesson.exercises[exerciseIndex];
  if (!exercise) return null;

  const isCorrect = isAnswerCorrect(exercise, selectedIndex);
  if (isCorrect) {
    state.xp += 10;
  } else {
    state.hearts = Math.max(0, state.hearts - 1);
  }

  return {
    isCorrect,
    correctAnswer: getCorrectAnswer(exercise),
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
    getCorrectAnswer,
    isAnswerCorrect,
    formatOrderedTokens,
    getExerciseFeedback,
    checkExerciseAnswer,
    completeLesson,
  };
}

if (typeof window !== "undefined") {
  window.STUDINGO_CORE = { getCorrectAnswer, isAnswerCorrect, formatOrderedTokens, getExerciseFeedback };
}
