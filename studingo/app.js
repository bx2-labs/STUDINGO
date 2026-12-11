(function () {
  const supabase = window.STUDINGO_SUPABASE;
  const editExerciseId =
    new URLSearchParams(window.location.search).get("editExercise") || "";
  const adminViewRequested =
    window.STUDINGO_ADMIN_VIEW_REQUESTED === true ||
    new URLSearchParams(window.location.search).get("view") === "admin";
  if (new URLSearchParams(window.location.search).get("view") === "admin") {
    const url = new URL(window.location.href);
    url.searchParams.delete("view");
    url.searchParams.delete("editExercise");
    window.history.replaceState(window.history.state, "", `${url.pathname}${url.search}${url.hash}`);
  }

  function todayStr() {
    return new Date().toISOString().slice(0, 10);
  }

  function clone(value) {
    return JSON.parse(JSON.stringify(value));
  }

  function escapeHtml(value) {
    return String(value ?? "").replace(/[&<>"']/g, (character) => ({
      "&": "&amp;",
      "<": "&lt;",
      ">": "&gt;",
      '"': "&quot;",
      "'": "&#39;",
    })[character]);
  }

  function failOnError(result) {
    if (result.error) throw result.error;
    return result.data;
  }

  function mapProfile(profile, seenPopupIds = []) {
    return {
      id: profile.id,
      name: profile.name,
      email: profile.email,
      role: profile.role,
      provider: profile.provider,
      nameChangedAt: profile.name_changed_at,
      dailyGoalMinutes: profile.daily_goal_minutes,
      selectedSubjectIds: profile.selected_subject_ids || [],
      selectedEducationYearId: profile.selected_education_year_id || "",
      streak: profile.streak,
      xp: profile.xp,
      diamonds: profile.diamonds,
      hearts: profile.hearts,
      maxHearts: profile.max_hearts,
      dailyChallengesDone: profile.daily_challenges_done,
      lastActiveDate: profile.last_active_date,
      avatar: profile.avatar,
      seenPopupIds,
    };
  }

  let db = { settings: { dailyChallengeLimit: 5 }, users: [], years: [], subjects: [], units: [], lessons: [], progress: {}, popups: [] };
  let remoteSnapshot = null;
  let saveQueue = Promise.resolve();
  let currentUser = null;
  let passwordRecoveryPending = false;
  let authMode = "login";
  let activeTab = null;
  const tabHistory = [];
  let activeLesson = null;
  let isPreviewMode = false;
  let exerciseIdx = 0;
  let currentAnswer = "";
  let orderedTokens = [];
  let currentExerciseCorrect = false;
  let deleteConfirmationResolver = null;

  const el = (id) => document.getElementById(id);

  async function loadRemoteData(authUser) {
    const dailyState = failOnError(await supabase.rpc("studingo_sync_daily_state"));
    const results = await Promise.all([
      supabase.from("profiles").select("*").eq("id", authUser.id).single(),
      supabase.from("leaderboard_profiles").select("*").order("xp", { ascending: false }),
      supabase.from("subjects").select("*").order("sort_order"),
      supabase.from("units").select("*").order("sort_order"),
      supabase.from("lessons").select("*").order("sort_order"),
      supabase.from("exercise_questions").select("*").order("sort_order"),
      supabase.from("user_progress").select("*").eq("user_id", authUser.id),
      supabase.from("popups").select("*").order("created_at", { ascending: false }),
      supabase.from("popup_reads").select("popup_id").eq("user_id", authUser.id),
      supabase.from("app_settings").select("*").eq("id", "global").maybeSingle(),
      supabase.from("education_years").select("*").order("sort_order"),
      supabase.from("subject_year_links").select("*"),
    ]);
    const [profile, leaderboard, subjects, units, lessons, publicExercises, progressRows, popups, popupReads, settings, years, subjectYearLinks] = results.map(failOnError);

    const seenPopupIds = popupReads.map((read) => read.popup_id);
    db.users = leaderboard.map((row) => ({
      id: row.id,
      name: row.name,
      role: "student",
      avatar: row.avatar,
      selectedSubjectIds: row.selected_subject_ids || [],
      streak: row.streak,
      xp: row.xp,
    }));
    currentUser = mapProfile(profile, seenPopupIds);
    const ownIndex = db.users.findIndex((user) => user.id === currentUser.id);
    if (ownIndex === -1) db.users.push(currentUser);
    else db.users[ownIndex] = currentUser;
    let exercises = publicExercises;
    if (currentUser.role === "admin") {
      exercises = failOnError(await supabase.rpc("studingo_admin_exercises"));
    }

    db.subjects = subjects.map((subject) => ({
      id: subject.id,
      title: subject.title,
      description: subject.description,
      status: subject.status,
      order: subject.sort_order,
      yearIds: subjectYearLinks.filter((link) => link.subject_id === subject.id).map((link) => link.year_id),
    }));
    db.years = years.map((year) => ({
      id: year.id,
      title: year.title,
      order: year.sort_order,
    }));
    db.units = units.map((unit) => ({
      id: unit.id,
      subjectId: unit.subject_id,
      title: unit.title,
      subtitle: unit.subtitle,
      status: unit.status,
      order: unit.sort_order,
    }));
    db.lessons = lessons.map((lesson) => ({
      id: lesson.id,
      unitId: lesson.unit_id,
      title: lesson.title,
      status: lesson.status,
      order: lesson.sort_order,
      exercises: exercises
        .filter((exercise) => exercise.lesson_id === lesson.id)
        .map((exercise) => ({
          id: exercise.id,
          type: exercise.type,
          prompt: exercise.prompt,
          codeLang: exercise.code_lang,
          codeSnippet: exercise.code_snippet,
          choices: exercise.choices,
          correctAnswer: exercise.correct_answer,
          correctAnswers: Array.isArray(exercise.correct_answers) ? exercise.correct_answers : [],
          correctMessage: exercise.correct_message || "",
          wrongExplanation: exercise.wrong_explanation ?? exercise.explanation ?? "",
          explanation: exercise.explanation || "",
          order: exercise.sort_order,
        })),
    }));
    db.progress = {
      [currentUser.id]: {
        completedLessonIds: progressRows.filter((row) => row.completed).map((row) => row.lesson_id),
        attempts: [],
      },
    };
    db.popups = popups.map((popup) => ({
      id: popup.id,
      title: popup.title,
      body: popup.body,
      isActive: popup.is_active,
    }));
    db.settings.dailyChallengeLimit = settings ? settings.daily_challenge_limit : 5;
    currentUser.streak = dailyState.streak;
    currentUser.hearts = dailyState.hearts;
    currentUser.dailyChallengesDone = dailyState.daily_challenges_done;
    currentUser.lastActiveDate = dailyState.last_active_date;
    remoteSnapshot = clone(db);
  }

  function toYearRow(year) {
    return { id: year.id, title: year.title, sort_order: year.order || 0 };
  }

  function toSubjectRow(subject) {
    return { id: subject.id, title: subject.title, description: subject.description || "", status: subject.status, sort_order: subject.order || 0 };
  }

  function toUnitRow(unit) {
    return { id: unit.id, subject_id: unit.subjectId, title: unit.title, subtitle: unit.subtitle || "", status: unit.status, sort_order: unit.order || 0 };
  }

  function toLessonRow(lesson) {
    return { id: lesson.id, unit_id: lesson.unitId, title: lesson.title, status: lesson.status, sort_order: lesson.order || 0 };
  }

  function toExerciseRows(lessons) {
    return lessons.flatMap((lesson) => (lesson.exercises || []).map((exercise, index) => ({
      id: exercise.id,
      lesson_id: lesson.id,
      type: exercise.type,
      prompt: exercise.prompt,
      code_lang: exercise.codeLang || "none",
      code_snippet: exercise.codeSnippet || "",
      choices: exercise.choices || [],
      correct_answer: exercise.correctAnswer,
      correct_answers: Array.isArray(exercise.correctAnswers) ? exercise.correctAnswers : [],
      correct_message: exercise.correctMessage || "",
      wrong_explanation: exercise.wrongExplanation ?? exercise.explanation ?? "",
      explanation: exercise.wrongExplanation ?? exercise.explanation ?? "",
      sort_order: exercise.order || index,
    })));
  }

  function toSubjectYearRows(subjects) {
    return subjects.flatMap((subject) =>
      (subject.yearIds || []).map((yearId) => ({ subject_id: subject.id, year_id: yearId }))
    );
  }

  async function removeMissingRows(table, key, before, after) {
    const remaining = new Set(after.map((row) => row[key]));
    const removed = before.filter((row) => !remaining.has(row[key])).map((row) => row[key]);
    if (removed.length) failOnError(await supabase.from(table).delete().in(key, removed));
  }

  async function upsertChangedRows(table, before, after, mapper, key = "id") {
    const previous = new Map(before.map((row) => [row.id, JSON.stringify(mapper(row))]));
    const changed = after.filter((row) => previous.get(row.id) !== JSON.stringify(mapper(row))).map(mapper);
    if (changed.length) failOnError(await supabase.from(table).upsert(changed, { onConflict: key }));
  }

  async function persistSnapshot(previous, next) {
    const previousUser = previous.users.find((user) => user.id === currentUser.id);
    const nextUser = next.users.find((user) => user.id === currentUser.id);
    const profileSettings = (user) => ({
      dailyGoalMinutes: user.dailyGoalMinutes,
      selectedSubjectIds: user.selectedSubjectIds,
      selectedEducationYearId: user.selectedEducationYearId,
      avatar: user.avatar,
    });
    if (JSON.stringify(profileSettings(previousUser)) !== JSON.stringify(profileSettings(nextUser))) {
      failOnError(await supabase.from("profiles").update({
        daily_goal_minutes: nextUser.dailyGoalMinutes,
        selected_subject_ids: nextUser.selectedSubjectIds,
        selected_education_year_id: nextUser.selectedEducationYearId || null,
        avatar: nextUser.avatar || null,
      }).eq("id", currentUser.id).select("id").single());
    }

    await removeMissingRows("exercises", "id", toExerciseRows(previous.lessons), toExerciseRows(next.lessons));
    await removeMissingRows("lessons", "id", previous.lessons.map(toLessonRow), next.lessons.map(toLessonRow));
    await removeMissingRows("units", "id", previous.units.map(toUnitRow), next.units.map(toUnitRow));
    await removeMissingRows("subjects", "id", previous.subjects.map(toSubjectRow), next.subjects.map(toSubjectRow));
    await removeMissingRows("education_years", "id", previous.years.map(toYearRow), next.years.map(toYearRow));

    if (currentUser.role === "admin") {
      await upsertChangedRows("education_years", previous.years, next.years, toYearRow);
      await upsertChangedRows("subjects", previous.subjects, next.subjects, toSubjectRow);
      await upsertChangedRows("units", previous.units, next.units, toUnitRow);
      await upsertChangedRows("lessons", previous.lessons, next.lessons, toLessonRow);
      await upsertChangedRows("exercises", toExerciseRows(previous.lessons), toExerciseRows(next.lessons), (row) => row);

      const previousLinks = new Map(previous.subjects.map((subject) => [
        subject.id,
        [...(subject.yearIds || [])].sort().join("|"),
      ]));
      const changedSubjectIds = next.subjects
        .filter((subject) => previousLinks.get(subject.id) !== [...(subject.yearIds || [])].sort().join("|"))
        .map((subject) => subject.id);
      if (changedSubjectIds.length) {
        failOnError(await supabase.from("subject_year_links").delete().in("subject_id", changedSubjectIds));
        const rows = toSubjectYearRows(next.subjects.filter((subject) => changedSubjectIds.includes(subject.id)));
        if (rows.length) failOnError(await supabase.from("subject_year_links").upsert(rows, { onConflict: "subject_id,year_id" }));
      }

      const popupRow = (popup) => ({ id: popup.id, title: popup.title, body: popup.body, is_active: popup.isActive, created_by: currentUser.id });
      await removeMissingRows("popups", "id", previous.popups, next.popups);
      await upsertChangedRows("popups", previous.popups, next.popups, popupRow);
      if (previous.settings.dailyChallengeLimit !== next.settings.dailyChallengeLimit) {
        failOnError(await supabase.from("app_settings").upsert(
          { id: "global", daily_challenge_limit: next.settings.dailyChallengeLimit },
          { onConflict: "id" }
        ));
      }
    }

    const oldReads = previousUser.seenPopupIds || [];
    const newReads = nextUser.seenPopupIds || [];
    const readsToAdd = newReads.filter((id) => !oldReads.includes(id)).map((popup_id) => ({ user_id: currentUser.id, popup_id }));
    const readsToRemove = oldReads.filter((id) => !newReads.includes(id));
    if (readsToAdd.length) failOnError(await supabase.from("popup_reads").insert(readsToAdd));
    if (readsToRemove.length) failOnError(await supabase.from("popup_reads").delete().eq("user_id", currentUser.id).in("popup_id", readsToRemove));
  }

  function saveDb() {
    if (!remoteSnapshot || !currentUser) return Promise.resolve(false);
    const snapshot = clone(db);
    saveQueue = saveQueue
      .then(() => persistSnapshot(remoteSnapshot, snapshot))
      .then(() => {
        remoteSnapshot = snapshot;
        return true;
      })
      .catch((error) => {
        showAlert(`تعذر حفظ التغييرات في Supabase: ${error.message}`);
        return false;
      });
    return saveQueue;
  }

  function showAlert(msg) {
    const box = el("global-alert");
    if (!msg) {
      box.classList.add("hidden");
      box.textContent = "";
      return;
    }
    box.textContent = msg;
    box.classList.remove("hidden");
  }

  function confirmDeletion(message) {
    if (deleteConfirmationResolver) return Promise.resolve(false);
    el("delete-confirm-message").textContent = message;
    el("delete-confirm-modal").classList.remove("hidden");
    return new Promise((resolve) => {
      deleteConfirmationResolver = resolve;
      el("delete-confirm-cancel-btn").focus();
    });
  }

  function finishDeleteConfirmation(confirmed) {
    if (!deleteConfirmationResolver) return;
    const resolve = deleteConfirmationResolver;
    deleteConfirmationResolver = null;
    el("delete-confirm-modal").classList.add("hidden");
    resolve(confirmed);
  }

  el("delete-confirm-confirm-btn").addEventListener("click", () => finishDeleteConfirmation(true));
  el("delete-confirm-cancel-btn").addEventListener("click", () => finishDeleteConfirmation(false));
  el("delete-confirm-modal").addEventListener("click", (event) => {
    if (event.target === event.currentTarget) finishDeleteConfirmation(false);
  });
  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape") finishDeleteConfirmation(false);
  });

  function openDrawer() {
    el("side-drawer").classList.add("open");
    el("drawer-backdrop").classList.remove("hidden");
  }

  function closeDrawer() {
    el("side-drawer").classList.remove("open");
    el("drawer-backdrop").classList.add("hidden");
  }

  el("drawer-open-btn").addEventListener("click", openDrawer);
  el("drawer-close-btn").addEventListener("click", closeDrawer);
  el("drawer-backdrop").addEventListener("click", closeDrawer);

  function switchTab(tabName, fromBack = false) {
    if (tabName === "admin" && (!currentUser || currentUser.role !== "admin")) {
      tabName = "path";
    }
    if (!fromBack && activeTab && activeTab !== tabName) tabHistory.push(activeTab);
    activeTab = tabName;
    closeDrawer();
    document.querySelectorAll("#main-nav .nav-pill").forEach((b) => {
      b.classList.toggle("active", b.dataset.tab === tabName);
    });
    ["path-view", "subjects-view", "leaderboard-view", "profile-view", "admin-view"].forEach((id) =>
      el(id).classList.add("hidden")
    );
    el("lesson-view").classList.remove("active");
    el(`${tabName}-view`).classList.remove("hidden");
    if (tabName === "path") renderPath();
    if (tabName === "subjects") renderSubjects();
    if (tabName === "leaderboard") renderLeaderboard();
    if (tabName === "profile") renderProfile();
  }

  function navigateBack() {
    if (el("side-drawer").classList.contains("open")) {
      closeDrawer();
      return;
    }
    if (!el("exit-modal").classList.contains("hidden")) {
      el("exit-modal").classList.add("hidden");
      return;
    }
    if (el("lesson-view").classList.contains("active")) {
      if (isPreviewMode) {
        switchTab("admin");
      } else {
        el("exit-modal").classList.remove("hidden");
      }
      return;
    }
    if (tabHistory.length) {
      switchTab(tabHistory.pop(), true);
      return;
    }
    if (currentUser && activeTab && activeTab !== "path") {
      switchTab("path", true);
      return;
    }
    if (window.history.length > 1) {
      window.history.back();
    }
  }

  el("back-btn").addEventListener("click", navigateBack);

  function renderHeader() {
    if (!currentUser) {
      el("drawer-open-btn").classList.add("hidden");
      el("stats-bar").classList.add("hidden");
      el("admin-tab-btn").classList.add("hidden");
      el("admin-view").classList.add("hidden");
      el("auth-view").classList.remove("hidden");
      ["path-view", "subjects-view", "leaderboard-view", "profile-view", "admin-view"].forEach((id) =>
        el(id).classList.add("hidden")
      );
      return;
    }
    el("auth-view").classList.add("hidden");
    el("drawer-open-btn").classList.remove("hidden");
    el("stats-bar").classList.remove("hidden");
    el("stat-streak").textContent = currentUser.streak;
    el("stat-diamonds").textContent = currentUser.diamonds ?? 0;
    el("stat-xp").textContent = currentUser.xp;
    el("stat-hearts").textContent = currentUser.hearts;
    el("admin-tab-btn").classList.toggle("hidden", currentUser.role !== "admin");
    if (currentUser.role !== "admin") el("admin-view").classList.add("hidden");
  }

  function getUserProgress() {
    if (!db.progress[currentUser.id]) {
      db.progress[currentUser.id] = { completedLessonIds: [], attempts: [] };
    }
    return db.progress[currentUser.id];
  }

  function renderAvatarHtml(avatar) {
    const val = avatar || "🦉";
    if (/^data:image\/(?:png|jpeg|gif|webp);base64,[a-z0-9+/=]+$/i.test(val)) {
      return `<img src="${escapeHtml(val)}" alt="صورة المستخدم" />`;
    }
    return escapeHtml(val);
  }

  function renderProfile() {
    const prog = getUserProgress();
    const limit = db.settings?.dailyChallengeLimit || 5;
    const doneToday = currentUser.lastActiveDate === todayStr() ? currentUser.dailyChallengesDone || 0 : 0;
    const presets = ["🦉", "🦊", "🐼", "🦁", "🚀", "💻"];
    const badges = [];
    if (prog.completedLessonIds.length >= 1) badges.push("🏅 أول درس مكتمل");
    if (currentUser.streak >= 5) badges.push("🔥 شعلة 5 أيام");
    if ((currentUser.diamonds || 0) >= 50) badges.push("💎 جامع الدايموند");

    el("profile-card").innerHTML = `
      <div class="profile-hero">
        <div class="avatar-circle">${renderAvatarHtml(currentUser.avatar)}</div>
        <div>
          <h2>${escapeHtml(currentUser.name)}</h2>
          <div class="muted" style="margin:2px 0;">${escapeHtml(currentUser.email)} • ${currentUser.provider === "google" ? "Google" : "حساب إلكتروني"}</div>
          <div class="avatar-picker">
            ${presets
              .map(
                (a) =>
                  `<button type="button" class="avatar-opt ${currentUser.avatar === a ? "selected" : ""}" data-avatar="${a}">${a}</button>`
              )
              .join("")}
            <label class="btn-outline" style="cursor:pointer;">
              رفع صورة
              <input id="avatar-upload-input" type="file" accept="image/png,image/jpeg,image/gif,image/webp" class="hidden" />
            </label>
          </div>
        </div>
      </div>

      <h3>تعديل الاسم واللقب</h3>
      <form id="profile-name-form" class="stack-form" style="max-width:420px;margin-bottom:20px;">
        <input id="profile-name-input" class="duo-input" type="text" minlength="2" maxlength="60"
          value="${escapeHtml(currentUser.name)}" aria-label="الاسم واللقب" required />
        <div id="profile-name-status" class="muted" role="status"></div>
        <button id="profile-name-save" type="submit" class="btn-duo btn-blue">حفظ الاسم</button>
      </form>

      <h3>نظرة عامة</h3>
      <div class="overview-grid">
        <div class="overview-card"><strong>🔥 ${currentUser.streak}</strong><span>الشعلة اليومية</span></div>
        <div class="overview-card"><strong>💎 ${currentUser.diamonds ?? 0}</strong><span>الدايموند</span></div>
        <div class="overview-card"><strong>⚡ ${currentUser.xp}</strong><span>نقاط الخبرة</span></div>
        <div class="overview-card">
          <strong>❤️ ${currentUser.hearts}/5</strong>
          <span>القلوب</span>
          ${currentUser.hearts < 5 ? `<button id="buy-heart-btn" class="btn-outline" style="margin-top:6px;">استعادة (20 💎)</button>` : ""}
        </div>
        <div class="overview-card"><strong>${doneToday}/${limit}</strong><span>تحديات اليوم</span></div>
        <div class="overview-card"><strong>${prog.completedLessonIds.length}</strong><span>الدروس المكتملة</span></div>
      </div>

      <h3>الشارات والإنجازات</h3>
      ${
        badges.length === 0
          ? `<div class="empty-state">لا توجد شارات مكتسبة بعد. أكمل درسًا لفتح أول شارة!</div>`
          : `<div class="badges-grid">${badges.map((b) => `<div class="badge-card">${b}</div>`).join("")}</div>`
      }
    `;

    el("profile-card").querySelectorAll("[data-avatar]").forEach((btn) => {
      btn.addEventListener("click", () => {
        currentUser.avatar = btn.dataset.avatar;
        saveDb(db);
        renderProfile();
      });
    });

    const uploadInput = el("avatar-upload-input");
    if (uploadInput) {
      uploadInput.addEventListener("change", (e) => {
        const file = e.target.files && e.target.files[0];
        if (!file) return;
        if (!["image/png", "image/jpeg", "image/gif", "image/webp"].includes(file.type)) {
          return showAlert("اختر صورة بصيغة PNG أو JPEG أو GIF أو WebP.");
        }
        const reader = new FileReader();
        reader.onload = () => {
          currentUser.avatar = reader.result;
          saveDb(db);
          renderProfile();
        };
        reader.readAsDataURL(file);
      });
    }

    const nameForm = el("profile-name-form");
    const nameChangedAt = currentUser.nameChangedAt ? Date.parse(currentUser.nameChangedAt) : null;
    const nextNameChangeAt = nameChangedAt === null ? null : nameChangedAt + 30 * 24 * 60 * 60 * 1000;
    const canChangeName = nextNameChangeAt === null || !Number.isFinite(nextNameChangeAt) || Date.now() >= nextNameChangeAt;
    el("profile-name-status").textContent = canChangeName
      ? "يمكنك تغيير الاسم الآن. بعد الحفظ، سيكون التغيير التالي متاحًا بعد 30 يومًا."
      : `التغيير التالي متاح في ${new Date(nextNameChangeAt).toLocaleString("ar")}.`;
    el("profile-name-input").disabled = !canChangeName;
    el("profile-name-save").disabled = !canChangeName;
    nameForm.addEventListener("submit", async (event) => {
      event.preventDefault();
      const name = el("profile-name-input").value.trim();
      if (name.length < 2 || name.length > 60) {
        return showAlert("يجب أن يتراوح الاسم واللقب بين حرفين و60 حرفًا.");
      }
      if (name === currentUser.name) return;

      const saveButton = el("profile-name-save");
      saveButton.disabled = true;
      try {
        const result = failOnError(await supabase.rpc("studingo_update_profile_name", { p_name: name }));
        currentUser.name = result.name;
        currentUser.nameChangedAt = result.name_changed_at;
        remoteSnapshot = clone(db);
        renderHeader();
        renderProfile();
        showAlert("تم تحديث الاسم واللقب.");
      } catch (error) {
        showAlert(`تعذر تحديث الاسم واللقب: ${error.message}`);
        saveButton.disabled = false;
      }
    });

    const buyBtn = el("buy-heart-btn");
    if (buyBtn) {
      buyBtn.addEventListener("click", async () => {
        if ((currentUser.diamonds || 0) < 20) return showAlert("لا تملك دايموند كافٍ (تحتاج 20 💎).");
        buyBtn.disabled = true;
        try {
          const result = failOnError(await supabase.rpc("studingo_buy_heart"));
          currentUser.diamonds = result.diamonds;
          currentUser.hearts = result.hearts;
          remoteSnapshot = clone(db);
          renderHeader();
          renderProfile();
        } catch (error) {
          showAlert(`تعذر استعادة القلب: ${error.message}`);
          buyBtn.disabled = false;
        }
      });
    }
  }

  function renderLeaderboard() {
    const filter = el("lb-filter").value;
    const mySubjs = new Set(currentUser.selectedSubjectIds || []);
    let list = [...db.users];
    if (filter === "mine") {
      list = list.filter((u) => (u.selectedSubjectIds || []).some((id) => mySubjs.has(id)));
    }
    list.sort((a, b) => b.xp - a.xp);
    const top10 = list.slice(0, 10);
    if (top10.length === 0) {
      el("leaderboard-list").innerHTML = `<div class="empty-state">لا يوجد متصدرون بعد.</div>`;
      return;
    }
    el("leaderboard-list").innerHTML = top10
      .map(
        (u, idx) => `
        <div class="lb-row ${u.id === currentUser.id ? "me" : ""}">
          <span style="display:flex;align-items:center;gap:8px;">
            <span>#${idx + 1}</span>
            <span class="avatar-circle" style="width:32px;height:32px;font-size:1.1rem;border-width:2px;">${renderAvatarHtml(u.avatar)}</span>
            <span>${escapeHtml(u.name)}</span>
          </span>
          <span>⚡ ${u.xp} XP • 🔥 ${u.streak}</span>
        </div>`
      )
      .join("");
  }
  el("lb-filter").addEventListener("change", renderLeaderboard);

  function checkActivePopups() {
    const seen = new Set(currentUser.seenPopupIds || []);
    const active = (db.popups || []).find((p) => p.isActive && !seen.has(p.id));
    if (!active) return;
    el("ann-title").textContent = active.title;
    el("ann-body").textContent = active.body;
    el("announcement-modal").classList.remove("hidden");
    el("ann-close-btn").onclick = () => {
      if (!currentUser.seenPopupIds) currentUser.seenPopupIds = [];
      currentUser.seenPopupIds.push(active.id);
      saveDb(db);
      el("announcement-modal").classList.add("hidden");
    };
  }

  function renderPath() {
    const container = el("path-content");
    const prog = getUserProgress();
    const selectedIds = currentUser.selectedSubjectIds || [];
    const selectedYearId = currentUser.selectedEducationYearId;
    const activeSubjects = db.subjects.filter((subject) =>
      subject.status === "published" &&
      selectedIds.includes(subject.id) &&
      selectedYearId &&
      (subject.yearIds || []).includes(selectedYearId)
    );

    if (activeSubjects.length === 0) {
      container.innerHTML = `
        <div class="empty-state">
          <h3>لم تختر سنة تعليمية أو مواد بعد</h3>
          <p class="muted">انتقل إلى تبويب «المواد والخطة» لاختيار سنتك وموادك.</p>
        </div>`;
      return;
    }

    const renderSubject = (subject) => {
      const units = db.units.filter((unit) => unit.subjectId === subject.id && unit.status === "published");
      let html = `
        <details class="subject-accordion">
          <summary class="unit-banner">
            <h1>${escapeHtml(subject.title)}</h1>
            <span class="subject-accordion-arrow" aria-hidden="true">»</span>
          </summary>
          <div class="subject-units">
      `;
      if (units.length === 0) {
        html += `<div class="empty-state"><p>لا توجد وحدات منشورة بعد.</p></div>`;
      } else {
        for (const unit of units) {
          const lessons = db.lessons.filter((l) => l.unitId === unit.id && l.status === "published");
          html += `
            <div class="unit-divider"><span>${escapeHtml(unit.title)}</span></div>
            ${unit.subtitle ? `<p class="unit-subtitle">${escapeHtml(unit.subtitle)}</p>` : ""}
            <div class="path-list" style="margin-bottom:28px;">
          `;
          if (lessons.length === 0) {
            html += `<div class="empty-state">لا توجد دروس في هذه الوحدة بعد.</div>`;
          } else {
            let unlockedNext = true;
            lessons.forEach((lesson, idx) => {
              const isDone = prog.completedLessonIds.includes(lesson.id);
              let status = "locked";
              if (isDone) {
                status = "completed";
                unlockedNext = true;
              } else if (unlockedNext) {
                status = "current";
                unlockedNext = false;
              }
              const icon = `<span class="lesson-symbol" aria-hidden="true">&lt;/&gt;</span>`;
              const completeBadge = status === "completed"
                ? `<span class="lesson-complete-badge" aria-hidden="true">✓</span>`
                : "";
              const statusLabel = status === "completed" ? "مكتمل" : status === "current" ? "الدرس الحالي" : "مقفل";
              html += `
                <div class="lesson-node-wrap">
                  <button class="lesson-node ${status}" data-lesson-id="${escapeHtml(lesson.id)}" aria-label="الدرس ${escapeHtml(lesson.title)} - ${statusLabel}" ${status === "locked" ? "disabled" : ""}>${icon}${completeBadge}</button>
                  <span class="lesson-label">${idx + 1}. ${escapeHtml(lesson.title)}</span>
                </div>
              `;
            });
          }
          html += `</div>`;
        }
      }
      html += `
          </div>
        </details>
      `;
      return html;
    };

    const html = activeSubjects.map(renderSubject).join("");
    container.innerHTML = html;
    container.querySelectorAll(".lesson-node:not(:disabled)").forEach((btn) => {
      btn.addEventListener("click", () => startLesson(btn.dataset.lessonId, false));
    });
  }

  function renderSubjects() {
    document.querySelectorAll("#goal-options .choice-card").forEach((btn) => {
      btn.classList.toggle("selected", Number(btn.dataset.goal) === currentUser.dailyGoalMinutes);
      btn.onclick = () => {
        currentUser.dailyGoalMinutes = Number(btn.dataset.goal);
        saveDb(db);
        renderSubjects();
      };
    });

    const list = el("subjects-list");
    const published = db.subjects.filter((s) => s.status === "published");
    if (published.length === 0) {
      list.innerHTML = `<div class="empty-state">لا توجد مواد متاحة حاليًا.</div>`;
      return;
    }
    const renderSubjectChoice = (subject) => {
      const selected = (currentUser.selectedSubjectIds || []).includes(subject.id);
      return `
        <button class="subject-frame ${selected ? "selected" : ""}" data-subj="${escapeHtml(subject.id)}">
          <div>${escapeHtml(subject.title)}</div>
          <div class="muted" style="margin:4px 0 0;font-size:0.85rem;">${escapeHtml(subject.description)}</div>
        </button>
      `;
    };
    const yearHtml = db.years.map((year) => `
      <button class="year-choice-frame ${currentUser.selectedEducationYearId === year.id ? "selected" : ""}" data-year="${escapeHtml(year.id)}">
        <span>${escapeHtml(year.title)}</span>
        <span aria-hidden="true">»</span>
      </button>
    `).join("");
    const selectedYearId = currentUser.selectedEducationYearId;
    const subjects = selectedYearId
      ? published.filter((subject) => (subject.yearIds || []).includes(selectedYearId))
      : [];
    list.innerHTML = `
      <div class="year-choice-grid">${yearHtml}</div>
      ${selectedYearId
        ? `<div class="subject-frame-grid">${subjects.map(renderSubjectChoice).join("") || `<div class="empty-state">لا توجد مواد مرتبطة بهذه السنة.</div>`}</div>`
        : `<div class="empty-state">اختر السنة التعليمية لعرض المواد التابعة لها.</div>`}
    `;

    list.querySelectorAll("[data-year]").forEach((btn) => {
      btn.addEventListener("click", () => {
        currentUser.selectedEducationYearId = btn.dataset.year;
        saveDb(db);
        renderSubjects();
        renderPath();
      });
    });

    list.querySelectorAll("[data-subj]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const id = btn.dataset.subj;
        const set = new Set(currentUser.selectedSubjectIds || []);
        if (set.has(id)) set.delete(id);
        else set.add(id);
        currentUser.selectedSubjectIds = Array.from(set);
        saveDb(db);
        renderSubjects();
        renderPath();
      });
    });
  }

  async function startLesson(lessonId, preview = false) {
    if (!preview) {
      try {
        const dailyState = failOnError(await supabase.rpc("studingo_sync_daily_state"));
        currentUser.streak = dailyState.streak;
        currentUser.hearts = dailyState.hearts;
        currentUser.dailyChallengesDone = dailyState.daily_challenges_done;
        currentUser.lastActiveDate = dailyState.last_active_date;
        renderHeader();
      } catch (error) {
        return showAlert(`تعذر تحديث الحالة اليومية: ${error.message}`);
      }
      const limit = db.settings?.dailyChallengeLimit || 5;
      const doneToday = currentUser.lastActiveDate === todayStr() ? currentUser.dailyChallengesDone || 0 : 0;
      if (doneToday >= limit) {
        return showAlert(`لقد وصلت للحد اليومي للتحديات (${limit}). عد غدًا أو اطلب من المشرف زيادة الحد.`);
      }
      if (currentUser.hearts <= 0) {
        return showAlert("نفدت قلوبك! يمكنك استعادة قلب من صفحة البروفايل باستخدام الدايموند.");
      }
    }
    activeLesson = db.lessons.find((l) => l.id === lessonId);
    if (!activeLesson || !activeLesson.exercises || activeLesson.exercises.length === 0) {
      return showAlert("هذا الدرس لا يحتوي على أسئلة بعد.");
    }
    showAlert("");
    isPreviewMode = preview;
    el("preview-badge").classList.toggle("hidden", !preview);
    exerciseIdx = 0;
    ["path-view", "subjects-view", "leaderboard-view", "profile-view", "admin-view"].forEach((id) =>
      el(id).classList.add("hidden")
    );
    el("lesson-view").classList.add("active");
    renderExercise();
  }

  function renderExercise() {
    const ex = activeLesson.exercises[exerciseIdx];
    const pct = Math.round((exerciseIdx / activeLesson.exercises.length) * 100);
    el("progress-fill").style.width = `${pct}%`;
    el("lesson-hearts").textContent = currentUser.hearts;
    el("exercise-prompt").textContent = ex.prompt;

    const body = el("exercise-body");
    body.innerHTML = "";
    if (ex.codeSnippet && ex.codeLang && ex.codeLang !== "none") {
      const pre = document.createElement("pre");
      pre.className = "code-block";
      pre.textContent = ex.codeSnippet;
      body.appendChild(pre);
    }

    currentAnswer = "";
    orderedTokens = [];
    currentExerciseCorrect = false;
    el("check-btn").disabled = true;
    el("check-btn").style.display = "block";
    el("continue-btn").style.display = "";
    el("feedback-banner").className = "feedback-banner";

    if (ex.type === "mcq" || ex.type === "true_false" || ex.type === "match") {
      const grid = document.createElement("div");
      grid.className = "choices-grid";
      ex.choices.forEach((choice) => {
        const btn = document.createElement("button");
        btn.className = "choice-card";
        btn.textContent = choice;
        btn.addEventListener("click", () => {
          grid.querySelectorAll(".choice-card").forEach((c) => c.classList.remove("selected"));
          btn.classList.add("selected");
          currentAnswer = choice;
          el("check-btn").disabled = false;
        });
        grid.appendChild(btn);
      });
      body.appendChild(grid);
    } else if (ex.type === "order") {
      const orderDirection = ex.choices.some((token) => /[\u0600-\u06FF]/.test(String(token))) ? "rtl" : "ltr";
      const preview = document.createElement("div");
      preview.className = "order-preview";
      preview.dir = orderDirection;
      const bank = document.createElement("div");
      bank.className = "token-bank";
      bank.dir = orderDirection;
      const renderOrderedAnswer = () => {
        preview.replaceChildren();
        if (orderedTokens.length === 0) {
          preview.textContent = "اضغط على الكلمات بالترتيب...";
        } else {
          orderedTokens.forEach(({ token, index }) => {
            const selectedToken = document.createElement("button");
            selectedToken.type = "button";
            selectedToken.className = "token-btn";
            selectedToken.dir = orderDirection;
            selectedToken.textContent = token;
            selectedToken.addEventListener("click", () => {
              orderedTokens = orderedTokens.filter((item) => item.index !== index);
              const bankToken = bank.querySelector(`[data-token-index="${index}"]`);
              bankToken.disabled = false;
              bankToken.classList.remove("used");
              renderOrderedAnswer();
            });
            preview.appendChild(selectedToken);
          });
        }
        currentAnswer = window.STUDINGO_CORE.formatOrderedTokens(orderedTokens.map((item) => item.token));
        el("check-btn").disabled = orderedTokens.length === 0;
      };
      ex.choices.forEach((tok, index) => {
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "token-btn";
        btn.dir = orderDirection;
        btn.textContent = tok;
        btn.dataset.tokenIndex = String(index);
        btn.addEventListener("click", () => {
          btn.disabled = true;
          btn.classList.add("used");
          orderedTokens.push({ token: tok, index });
          renderOrderedAnswer();
        });
        bank.appendChild(btn);
      });
      renderOrderedAnswer();
      body.appendChild(preview);
      body.appendChild(bank);
    } else {
      const input = document.createElement("input");
      input.className = "duo-input";
      input.placeholder = "اكتب إجابتك هنا...";
      input.style.marginBottom = "16px";
      input.addEventListener("input", () => {
        currentAnswer = input.value;
        el("check-btn").disabled = !currentAnswer.trim();
      });
      body.appendChild(input);
    }
  }

  function resetCurrentExerciseInput() {
    currentAnswer = "";
    orderedTokens = [];
    const body = el("exercise-body");
    body.querySelectorAll(".choice-card").forEach((choice) => choice.classList.remove("selected"));
    body.querySelectorAll(".token-btn").forEach((token) => {
      token.disabled = false;
      token.classList.remove("used");
    });
    const preview = body.querySelector(".order-preview");
    if (preview) preview.textContent = "اضغط على الكلمات بالترتيب...";
    const input = body.querySelector("input");
    if (input) input.value = "";
    el("check-btn").disabled = true;
  }

  el("check-btn").addEventListener("click", async () => {
    const ex = activeLesson.exercises[exerciseIdx];
    let result;
    let isCorrect;
    el("feedback-banner").className = "feedback-banner";
    if (isPreviewMode) {
      isCorrect = window.STUDINGO_CORE.isAnswerCorrect(ex, currentAnswer);
    } else {
      el("check-btn").disabled = true;
      try {
        result = failOnError(await supabase.rpc("studingo_check_answer", {
          p_lesson_id: activeLesson.id,
          p_exercise_id: ex.id,
          p_answer: currentAnswer,
        }));
        isCorrect = result.is_correct;
        currentUser.xp = result.xp;
        currentUser.hearts = result.hearts;
        getUserProgress().attempts.push(result.attempt);
        remoteSnapshot = clone(db);
        renderHeader();
      } catch (error) {
        showAlert(`تعذر تسجيل الإجابة: ${error.message}`);
        el("check-btn").disabled = false;
        return;
      }
    }
    currentExerciseCorrect = isCorrect;
    el("lesson-hearts").textContent = currentUser.hearts;
    el("check-btn").style.display = isCorrect ? "none" : "block";
    el("continue-btn").style.display = isCorrect ? "" : "none";
    if (!isCorrect) resetCurrentExerciseInput();

    const banner = el("feedback-banner");
    banner.className = `feedback-banner ${isCorrect ? "correct" : "wrong"}`;
    const feedback = window.STUDINGO_CORE.getExerciseFeedback(ex, isCorrect, result);
    el("feedback-text").textContent = feedback.text;
    el("feedback-expl").textContent = feedback.explanation;
  });

  el("continue-btn").addEventListener("click", async () => {
    if (!currentExerciseCorrect) return;
    if (exerciseIdx + 1 < activeLesson.exercises.length) {
      exerciseIdx += 1;
      renderExercise();
    } else {
      if (isPreviewMode) {
        switchTab("admin");
        return;
      }
      try {
        const result = failOnError(await supabase.rpc("studingo_complete_lesson", {
          p_lesson_id: activeLesson.id,
        }));
        const prog = getUserProgress();
        if (result.completed && !prog.completedLessonIds.includes(activeLesson.id)) {
          prog.completedLessonIds.push(activeLesson.id);
        }
        currentUser.xp = result.xp;
        currentUser.diamonds = result.diamonds;
        currentUser.streak = result.streak;
        currentUser.dailyChallengesDone = result.daily_challenges_done;
        currentUser.lastActiveDate = result.last_active_date;
        remoteSnapshot = clone(db);
      } catch (error) {
        showAlert(`تعذر حفظ إكمال الدرس: ${error.message}`);
        return;
      }
      renderHeader();
      renderPath();
      switchTab("path");
    }
  });

  el("close-lesson-btn").addEventListener("click", () => el("exit-modal").classList.remove("hidden"));
  el("cancel-exit-btn").addEventListener("click", () => el("exit-modal").classList.add("hidden"));
  el("confirm-exit-btn").addEventListener("click", () => {
    el("exit-modal").classList.add("hidden");
    switchTab(isPreviewMode ? "admin" : "path");
  });

  // Admin Code Studio
  el("adm-ex-code-lang").addEventListener("change", () => {
    const show = el("adm-ex-code-lang").value !== "none";
    el("admin-code-studio").classList.toggle("hidden", !show);
  });
  el("adm-ex-code").addEventListener("input", () => {
    el("adm-code-preview").textContent = el("adm-ex-code").value;
  });
  el("adm-close-code-btn").addEventListener("click", () => {
    el("admin-code-studio").classList.add("hidden");
  });

  // Admin
  function resetYearForm() {
    el("admin-year-form").reset();
    el("adm-year-id").value = "";
    el("adm-year-select").value = "";
    el("adm-year-cancel-edit").classList.add("hidden");
    el("admin-year-form").querySelector("h3").textContent = "إضافة سنة تعليمية";
    el("admin-year-form").querySelector('button[type="submit"]').textContent = "إضافة السنة التعليمية";
  }

  function renderYearSubjectChoices(selectedIds = []) {
    el("adm-year-subjects").innerHTML = db.subjects.length
      ? db.subjects.map((subject) => `
        <label>
          <input type="checkbox" value="${escapeHtml(subject.id)}" ${selectedIds.includes(subject.id) ? "checked" : ""} />
          <span>${escapeHtml(subject.title)}</span>
        </label>
      `).join("")
      : `<div class="muted">لا توجد مواد متاحة للربط.</div>`;
  }

  function getSelectedYearSubjects() {
    return Array.from(el("adm-year-subjects").querySelectorAll('input[type="checkbox"]:checked')).map((input) => input.value);
  }

  function populateYearOptions(selectedId = "") {
    el("adm-year-select").innerHTML = `<option value="">إنشاء سنة تعليمية جديدة</option>` +
      db.years.map((year) => `<option value="${escapeHtml(year.id)}">${escapeHtml(year.title)}</option>`).join("");
    el("adm-subj-year").innerHTML = `<option value="">بدون سنة تعليمية</option>` +
      db.years.map((year) => `<option value="${escapeHtml(year.id)}">${escapeHtml(year.title)}</option>`).join("");
    if (selectedId) el("adm-year-select").value = selectedId;
  }

  function loadYearForEditing(yearId) {
    const year = db.years.find((item) => item.id === yearId);
    if (!year) return;
    el("adm-year-id").value = year.id;
    el("adm-year-select").value = year.id;
    el("adm-year-title").value = year.title;
    renderYearSubjectChoices(db.subjects.filter((subject) => (subject.yearIds || []).includes(year.id)).map((subject) => subject.id));
    el("adm-year-cancel-edit").classList.remove("hidden");
    el("admin-year-form").querySelector("h3").textContent = "تعديل سنة تعليمية";
    el("admin-year-form").querySelector('button[type="submit"]').textContent = "حفظ التعديلات";
  }

  function populateAdminSubjectOptions() {
    const options = db.subjects.map((subject) => `<option value="${escapeHtml(subject.id)}">${escapeHtml(subject.title)}</option>`).join("");
    el("adm-unit-subj").innerHTML = `<option value="" selected disabled>اختر المادة</option>${options}`;
    el("adm-lesson-subj").innerHTML = `<option value="" selected disabled>اختر المادة أولًا</option>${options}`;
    el("adm-ex-subj").innerHTML = `<option value="" selected disabled>اختر المادة أولًا</option>${options}`;
  }

  function populateAdminUnitOptions(subjectId, selectedId = "", target = "lesson") {
    const select = el(target === "lesson" ? "adm-lesson-unit" : "adm-ex-unit");
    const units = db.units.filter((unit) => unit.subjectId === subjectId);
    select.innerHTML = `<option value="" selected disabled>اختر الوحدة</option>` +
      units.map((unit) => `<option value="${escapeHtml(unit.id)}">${escapeHtml(unit.title)}</option>`).join("");
    if (selectedId && units.some((unit) => unit.id === selectedId)) select.value = selectedId;
  }

  function populateAdminLessonOptions(subjectId, unitId, selectedId = "") {
    const lessons = db.lessons.filter((lesson) => {
      const unit = db.units.find((item) => item.id === lesson.unitId);
      return unit && unit.subjectId === subjectId && lesson.unitId === unitId;
    });
    el("adm-ex-lesson").innerHTML = `<option value="" selected disabled>اختر الدرس</option>` +
      lessons.map((lesson) => `<option value="${escapeHtml(lesson.id)}">${escapeHtml(lesson.title)}</option>`).join("");
    if (selectedId && lessons.some((lesson) => lesson.id === selectedId)) el("adm-ex-lesson").value = selectedId;
  }

  function resetLessonForm() {
    el("admin-lesson-form").reset();
    populateAdminSubjectOptions();
    el("adm-lesson-unit").innerHTML = `<option value="" selected disabled>اختر الوحدة</option>`;
  }

  function resetExerciseForm() {
    el("admin-exercise-form").reset();
    el("adm-ex-id").value = "";
    el("adm-alternate-answers").innerHTML = "";
    el("adm-ex-correct-message").value = "";
    el("adm-ex-wrong-explanation").value = "";
    el("adm-ex-code-lang").value = "none";
    el("admin-code-studio").classList.add("hidden");
    el("adm-code-preview").textContent = "";
    el("adm-ex-cancel-edit").classList.add("hidden");
    el("admin-exercise-form").querySelector("h3").textContent = "إضافة سؤال لدرس";
    el("admin-exercise-form").querySelector('button[type="submit"]').textContent = "إضافة السؤال";
    populateAdminSubjectOptions();
    el("adm-ex-unit").innerHTML = `<option value="" selected disabled>اختر الوحدة</option>`;
    el("adm-ex-lesson").innerHTML = `<option value="" selected disabled>اختر الدرس</option>`;
    resetChoiceFields();
  }

  function loadExerciseForEditing(exerciseId) {
    const lesson = db.lessons.find((item) => item.exercises.some((exercise) => exercise.id === exerciseId));
    const exercise = lesson && lesson.exercises.find((item) => item.id === exerciseId);
    if (!exercise || !lesson) return;
    const unit = db.units.find((item) => item.id === lesson.unitId);
    const subjectId = unit?.subjectId || "";
    el("adm-ex-id").value = exercise.id;
    el("adm-ex-subj").value = subjectId;
    populateAdminUnitOptions(subjectId, lesson.unitId, "exercise");
    populateAdminLessonOptions(subjectId, lesson.unitId, lesson.id);
    el("adm-ex-type").value = exercise.type;
    el("adm-ex-prompt").value = exercise.prompt;
    el("adm-ex-code-lang").value = exercise.codeLang || "none";
    el("adm-ex-code").value = exercise.codeSnippet || "";
    el("adm-code-preview").textContent = exercise.codeSnippet || "";
    el("admin-code-studio").classList.toggle("hidden", !exercise.codeLang || exercise.codeLang === "none");
    el("adm-ex-answer").value = String(exercise.correctAnswer ?? "");
    el("adm-alternate-answers").innerHTML = "";
    (Array.isArray(exercise.correctAnswers) ? exercise.correctAnswers : []).forEach((answer) => addAlternateAnswerField(answer));
    el("adm-ex-correct-message").value = exercise.correctMessage || "";
    el("adm-ex-wrong-explanation").value = exercise.wrongExplanation ?? exercise.explanation ?? "";
    el("adm-choices-container").innerHTML = "";
    (exercise.choices || []).forEach((choice) => addChoiceField(choice));
    if (!exercise.choices || exercise.choices.length === 0) resetChoiceFields();
    el("adm-ex-cancel-edit").classList.remove("hidden");
    el("admin-exercise-form").querySelector("h3").textContent = "تعديل السؤال";
    el("admin-exercise-form").querySelector('button[type="submit"]').textContent = "حفظ التعديل";
    el("admin-exercise-form").scrollIntoView({ behavior: "smooth", block: "start" });
  }

  function moveOrderedItem(items, itemId, direction) {
    const ordered = [...items].sort((a, b) => (a.order || 0) - (b.order || 0));
    const index = ordered.findIndex((item) => item.id === itemId);
    const nextIndex = index + direction;
    if (index < 0 || nextIndex < 0 || nextIndex >= ordered.length) return false;
    [ordered[index], ordered[nextIndex]] = [ordered[nextIndex], ordered[index]];
    ordered.forEach((item, itemIndex) => {
      item.order = itemIndex + 1;
    });
    return true;
  }

  function renderAdminHierarchy() {
    const subjectControls = (subject) => `
      <div class="admin-tree-actions">
        <button class="btn-outline" data-toggle-subj="${escapeHtml(subject.id)}">${subject.status === "published" ? "مسودة" : "نشر"}</button>
        <button class="btn-outline" data-del-subj="${escapeHtml(subject.id)}">حذف</button>
      </div>`;
    const unitControls = (unit) => `
      <div class="admin-tree-actions">
        <button class="btn-outline" data-edit-unit="${escapeHtml(unit.id)}">تعديل</button>
        <button class="btn-outline" data-del-unit="${escapeHtml(unit.id)}">حذف</button>
        <button class="btn-outline" data-move-unit-up="${escapeHtml(unit.id)}">↑ تقديم</button>
        <button class="btn-outline" data-move-unit-down="${escapeHtml(unit.id)}">↓ تأخير</button>
      </div>`;
    const lessonControls = (lesson) => `
      <div class="admin-tree-actions">
        <button class="btn-outline" data-preview-lesson="${escapeHtml(lesson.id)}">معاينة</button>
        <button class="btn-outline" data-toggle-lesson="${escapeHtml(lesson.id)}">${lesson.status === "published" ? "مسودة" : "نشر"}</button>
        <button class="btn-outline" data-del-lesson="${escapeHtml(lesson.id)}">حذف</button>
        <button class="btn-outline" data-move-lesson-up="${escapeHtml(lesson.id)}">↑ تقديم</button>
        <button class="btn-outline" data-move-lesson-down="${escapeHtml(lesson.id)}">↓ تأخير</button>
      </div>`;
    const renderExercises = (lesson) => lesson.exercises.map((exercise) => `
      <details>
        <summary><span>${escapeHtml(exercise.prompt)}</span><span class="admin-tree-arrow">»</span></summary>
        <div class="admin-tree-content"><button class="btn-outline" data-edit-exercise="${escapeHtml(exercise.id)}">تعديل السؤال</button></div>
      </details>
    `).join("") || `<div class="empty-state">لا توجد أسئلة في هذا الدرس.</div>`;
    const renderLessons = (unit) => db.lessons
      .filter((lesson) => lesson.unitId === unit.id)
      .sort((a, b) => (a.order || 0) - (b.order || 0))
      .map((lesson) => `
      <details>
        <summary><span>${escapeHtml(lesson.title)} — ${lesson.exercises.length} سؤال</span><span class="admin-tree-arrow">»</span></summary>
        <div class="admin-tree-content">${lessonControls(lesson)}<div class="admin-tree">${renderExercises(lesson)}</div></div>
      </details>
    `).join("") || `<div class="empty-state">لا توجد دروس في هذه الوحدة.</div>`;
    const renderUnits = (subject) => db.units
      .filter((unit) => unit.subjectId === subject.id)
      .sort((a, b) => (a.order || 0) - (b.order || 0))
      .map((unit) => `
      <details>
        <summary><span>${escapeHtml(unit.title)}</span><span class="admin-tree-arrow">»</span></summary>
        <div class="admin-tree-content">${unitControls(unit)}<div class="admin-tree">${renderLessons(unit)}</div></div>
      </details>
    `).join("") || `<div class="empty-state">لا توجد وحدات في هذه المادة.</div>`;
    const renderSubjects = (year) => db.subjects.filter((subject) => (subject.yearIds || []).includes(year.id)).map((subject) => `
      <details>
        <summary><span>${escapeHtml(subject.title)} — ${subject.status === "published" ? "منشور" : "مسودة"}</span><span class="admin-tree-arrow">»</span></summary>
        <div class="admin-tree-content">${subjectControls(subject)}<div class="admin-tree">${renderUnits(subject)}</div></div>
      </details>
    `).join("") || `<div class="empty-state">لا توجد مواد مرتبطة بهذه السنة.</div>`;
    const yearsHtml = db.years.map((year) => `
      <details>
        <summary><span>${escapeHtml(year.title)}</span><span class="admin-tree-arrow">»</span></summary>
        <div class="admin-tree-content">
          <div class="admin-tree-actions">
            <button class="btn-outline" data-edit-year="${escapeHtml(year.id)}">تعديل</button>
            <button class="btn-outline" data-del-year="${escapeHtml(year.id)}">حذف</button>
          </div>
          <div class="admin-tree">${renderSubjects(year)}</div>
        </div>
      </details>
    `).join("") || `<div class="empty-state">لا توجد سنوات تعليمية بعد.</div>`;
    const unassignedSubjects = db.subjects.filter((subject) => !(subject.yearIds || []).length);
    const unassignedHtml = unassignedSubjects.length
      ? `<details><summary><span>مواد غير مرتبطة بسنة</span><span class="admin-tree-arrow">»</span></summary><div class="admin-tree-content">${unassignedSubjects.map((subject) => `<details><summary><span>${escapeHtml(subject.title)}</span><span class="admin-tree-arrow">»</span></summary><div class="admin-tree-content">${subjectControls(subject)}<div class="admin-tree">${renderUnits(subject)}</div></div></details>`).join("")}</div></details>`
      : "";
    el("admin-content-list").innerHTML = `<h3>السنوات والمواد والوحدات والدروس والأسئلة</h3><div class="admin-tree">${yearsHtml}${unassignedHtml}</div>`;
    el("admin-units-list").innerHTML = "";
    el("admin-lessons-list").innerHTML = "";
  }

  function loadAdminContent() {
    if (currentUser.role !== "admin") return;
    el("adm-daily-limit").value = db.settings?.dailyChallengeLimit || 5;
    renderYearSubjectChoices();
    populateYearOptions();
    populateAdminSubjectOptions();
    el("adm-lesson-unit").innerHTML = `<option value="" selected disabled>اختر الوحدة</option>`;
    el("adm-ex-unit").innerHTML = `<option value="" selected disabled>اختر الوحدة</option>`;
    el("adm-ex-lesson").innerHTML = `<option value="" selected disabled>اختر الدرس</option>`;
    renderAdminHierarchy();

    el("admin-popups-list").innerHTML = (db.popups || []).map((popup) => `
      <div class="admin-item">
        <div><strong>${escapeHtml(popup.title)}</strong> — ${popup.isActive ? "مفعّل" : "متوقف"}</div>
        <div class="admin-tree-actions">
          <button class="btn-outline" data-toggle-pop="${escapeHtml(popup.id)}">${popup.isActive ? "إيقاف" : "تفعيل"}</button>
          <button class="btn-outline" data-edit-pop="${escapeHtml(popup.id)}">تعديل</button>
          <button class="btn-outline" data-del-pop="${escapeHtml(popup.id)}">حذف</button>
        </div>
      </div>
    `).join("");

    el("admin-content-list").querySelectorAll("[data-edit-year]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const year = db.years.find((item) => item.id === btn.dataset.editYear);
        if (!year) return;
        loadYearForEditing(year.id);
        el("admin-year-form").scrollIntoView({ behavior: "smooth", block: "start" });
      });
    });
    el("admin-content-list").querySelectorAll("[data-del-year]").forEach((btn) => {
      btn.addEventListener("click", async () => {
        const year = db.years.find((item) => item.id === btn.dataset.delYear);
        if (!year || !await confirmDeletion(`هل تريد حذف السنة التعليمية «${year.title}»؟`)) return;
        db.years = db.years.filter((item) => item.id !== year.id);
        db.subjects.forEach((subject) => {
          subject.yearIds = (subject.yearIds || []).filter((yearId) => yearId !== year.id);
        });
        if (el("adm-year-id").value === year.id) resetYearForm();
        saveDb(db);
        loadAdminContent();
        renderSubjects();
        renderPath();
      });
    });
    el("admin-content-list").querySelectorAll("[data-edit-unit]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const unit = db.units.find((item) => item.id === btn.dataset.editUnit);
        if (!unit) return;
        el("adm-unit-id").value = unit.id;
        el("adm-unit-subj").value = unit.subjectId;
        el("adm-unit-title").value = unit.title;
        el("adm-unit-sub").value = unit.subtitle || "";
        el("adm-unit-cancel-edit").classList.remove("hidden");
        el("admin-unit-form").querySelector("h3").textContent = "تعديل الوحدة";
        el("admin-unit-form").querySelector('button[type="submit"]').textContent = "حفظ التعديلات";
        el("admin-unit-form").scrollIntoView({ behavior: "smooth", block: "start" });
      });
    });
    el("admin-content-list").querySelectorAll("[data-del-unit]").forEach((btn) => {
      btn.addEventListener("click", async () => {
        const unit = db.units.find((item) => item.id === btn.dataset.delUnit);
        if (!unit) return;
        const lessons = db.lessons.filter((lesson) => lesson.unitId === unit.id);
        const exerciseCount = lessons.reduce((count, lesson) => count + (lesson.exercises || []).length, 0);
        const warning = lessons.length
          ? `سيؤدي حذف الوحدة «${unit.title}» إلى حذف ${lessons.length} درس و${exerciseCount} سؤال تابع لها. هل تريد المتابعة؟`
          : `هل تريد حذف الوحدة «${unit.title}»؟`;
        if (!await confirmDeletion(warning)) return;
        db.units = db.units.filter((item) => item.id !== unit.id);
        db.lessons = db.lessons.filter((lesson) => lesson.unitId !== unit.id);
        if (el("adm-unit-id").value === unit.id) resetUnitForm();
        saveDb(db);
        loadAdminContent();
        renderPath();
      });
    });
    el("admin-content-list").querySelectorAll("[data-move-unit-up], [data-move-unit-down]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const unitId = btn.dataset.moveUnitUp || btn.dataset.moveUnitDown;
        const unit = db.units.find((item) => item.id === unitId);
        if (!unit) return;
        const siblings = db.units.filter((item) => item.subjectId === unit.subjectId);
        if (!moveOrderedItem(siblings, unitId, btn.dataset.moveUnitUp ? -1 : 1)) return;
        saveDb(db);
        loadAdminContent();
      });
    });
    el("admin-content-list").querySelectorAll("[data-preview-lesson]").forEach((btn) => {
      btn.addEventListener("click", () => startLesson(btn.dataset.previewLesson, true));
    });
    el("admin-content-list").querySelectorAll("[data-edit-exercise]").forEach((btn) => {
      btn.addEventListener("click", () => loadExerciseForEditing(btn.dataset.editExercise));
    });
    el("admin-content-list").querySelectorAll("[data-toggle-lesson]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const lesson = db.lessons.find((item) => item.id === btn.dataset.toggleLesson);
        if (!lesson) return;
        lesson.status = lesson.status === "published" ? "draft" : "published";
        saveDb(db);
        loadAdminContent();
        renderPath();
      });
    });
    el("admin-content-list").querySelectorAll("[data-del-lesson]").forEach((btn) => {
      btn.addEventListener("click", async () => {
        const lesson = db.lessons.find((item) => item.id === btn.dataset.delLesson);
        if (!lesson || !await confirmDeletion(`هل تريد حذف الدرس «${lesson.title}»؟`)) return;
        db.lessons = db.lessons.filter((item) => item.id !== lesson.id);
        saveDb(db);
        loadAdminContent();
        renderPath();
      });
    });
    el("admin-content-list").querySelectorAll("[data-move-lesson-up], [data-move-lesson-down]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const lessonId = btn.dataset.moveLessonUp || btn.dataset.moveLessonDown;
        const lesson = db.lessons.find((item) => item.id === lessonId);
        if (!lesson) return;
        const siblings = db.lessons.filter((item) => item.unitId === lesson.unitId);
        if (!moveOrderedItem(siblings, lessonId, btn.dataset.moveLessonUp ? -1 : 1)) return;
        saveDb(db);
        loadAdminContent();
      });
    });
    el("admin-content-list").querySelectorAll("[data-toggle-subj]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const subject = db.subjects.find((item) => item.id === btn.dataset.toggleSubj);
        if (!subject) return;
        subject.status = subject.status === "published" ? "draft" : "published";
        saveDb(db);
        loadAdminContent();
        renderPath();
        renderSubjects();
      });
    });
    el("admin-content-list").querySelectorAll("[data-del-subj]").forEach((btn) => {
      btn.addEventListener("click", async () => {
        const subject = db.subjects.find((item) => item.id === btn.dataset.delSubj);
        if (!subject || !await confirmDeletion(`هل تريد حذف المادة «${subject.title}»؟`)) return;
        db.subjects = db.subjects.filter((item) => item.id !== subject.id);
        saveDb(db);
        loadAdminContent();
        renderSubjects();
        renderPath();
      });
    });
    el("admin-popups-list").querySelectorAll("[data-toggle-pop]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const popup = db.popups.find((item) => item.id === btn.dataset.togglePop);
        if (!popup) return;
        popup.isActive = !popup.isActive;
        saveDb(db);
        loadAdminContent();
      });
    });
    el("admin-popups-list").querySelectorAll("[data-edit-pop]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const popup = db.popups.find((item) => item.id === btn.dataset.editPop);
        if (!popup) return;
        el("adm-pop-id").value = popup.id;
        el("adm-pop-title").value = popup.title;
        el("adm-pop-body").value = popup.body;
        el("adm-pop-cancel-edit").classList.remove("hidden");
        el("admin-popup-form").querySelector('button[type="submit"]').textContent = "حفظ التعديلات";
        el("admin-popup-form").scrollIntoView({ behavior: "smooth", block: "start" });
      });
    });
    el("admin-popups-list").querySelectorAll("[data-del-pop]").forEach((btn) => {
      btn.addEventListener("click", async () => {
        const popup = db.popups.find((item) => item.id === btn.dataset.delPop);
        if (!popup || !await confirmDeletion(`هل تريد حذف الإشعار المنبثق «${popup.title}»؟`)) return;
        db.popups = db.popups.filter((item) => item.id !== popup.id);
        if (el("adm-pop-id").value === popup.id) resetPopupForm();
        saveDb(db);
        loadAdminContent();
      });
    });
  }

  el("adm-save-limit-btn").addEventListener("click", () => {
    const val = Math.max(1, Number(el("adm-daily-limit").value) || 5);
    db.settings = { ...(db.settings || {}), dailyChallengeLimit: val };
    saveDb().then((saved) => {
      if (saved) showAlert(`تم حفظ الحد اليومي للتحديات: ${val}`);
    });
  });

  function resetPopupForm() {
    el("admin-popup-form").reset();
    el("adm-pop-id").value = "";
    el("adm-pop-cancel-edit").classList.add("hidden");
    el("admin-popup-form").querySelector('button[type="submit"]').textContent = "نشر إشعار منبثق";
  }

  el("adm-pop-cancel-edit").addEventListener("click", resetPopupForm);

  el("admin-popup-form").addEventListener("submit", (e) => {
    e.preventDefault();
    if (!db.popups) db.popups = [];
    const popupId = el("adm-pop-id").value;
    const popupData = {
      title: el("adm-pop-title").value.trim(),
      body: el("adm-pop-body").value.trim(),
    };
    const popup = popupId && db.popups.find((item) => item.id === popupId);
    if (popup) Object.assign(popup, popupData);
    else db.popups.unshift({ id: `pop-${Date.now()}`, ...popupData, isActive: true });
    saveDb(db);
    resetPopupForm();
    loadAdminContent();
  });

  el("admin-year-form").addEventListener("submit", (e) => {
    e.preventDefault();
    let yearId = el("adm-year-id").value;
    const title = el("adm-year-title").value.trim();
    if (!title) return;
    const duplicate = db.years.find((item) => item.id !== yearId && item.title.trim().toLocaleLowerCase() === title.toLocaleLowerCase());
    if (duplicate) {
      showAlert("اسم السنة التعليمية مستخدم مسبقًا.");
      return;
    }
    const yearData = { title };
    const selectedSubjectIds = getSelectedYearSubjects();
    const year = yearId && db.years.find((item) => item.id === yearId);
    if (year) Object.assign(year, yearData);
    else {
      yearId = `year-${Date.now()}`;
      db.years.push({ id: yearId, ...yearData, order: db.years.length + 1 });
    }
    db.subjects.forEach((subject) => {
      const linked = (subject.yearIds || []).includes(yearId);
      if (selectedSubjectIds.includes(subject.id) && !linked) subject.yearIds = [...(subject.yearIds || []), yearId];
      if (!selectedSubjectIds.includes(subject.id) && linked) subject.yearIds = (subject.yearIds || []).filter((id) => id !== yearId);
    });
    saveDb(db);
    resetYearForm();
    loadAdminContent();
    renderSubjects();
    renderPath();
  });

  el("adm-year-select").addEventListener("change", () => {
    const yearId = el("adm-year-select").value;
    if (yearId) loadYearForEditing(yearId);
    else resetYearForm();
  });

  el("adm-year-cancel-edit").addEventListener("click", resetYearForm);

  el("admin-subject-form").addEventListener("submit", (e) => {
    e.preventDefault();
    const yearId = el("adm-subj-year").value;
    db.subjects.push({
      id: `subj-${Date.now()}`,
      title: el("adm-subj-title").value.trim(),
      description: el("adm-subj-desc").value.trim(),
      status: "published",
      yearIds: yearId ? [yearId] : [],
    });
    saveDb(db);
    el("adm-subj-title").value = "";
    el("adm-subj-desc").value = "";
    el("adm-subj-year").value = "";
    loadAdminContent();
    renderSubjects();
  });

  function resetUnitForm() {
    el("admin-unit-form").reset();
    el("adm-unit-id").value = "";
    el("adm-unit-cancel-edit").classList.add("hidden");
    el("admin-unit-form").querySelector("h3").textContent = "إضافة وحدة لمادة";
    el("admin-unit-form").querySelector('button[type="submit"]').textContent = "إضافة الوحدة";
  }

  el("adm-unit-cancel-edit").addEventListener("click", resetUnitForm);

  el("admin-unit-form").addEventListener("submit", (e) => {
    e.preventDefault();
    const unitId = el("adm-unit-id").value;
    const unitData = {
      subjectId: el("adm-unit-subj").value,
      title: el("adm-unit-title").value.trim(),
      subtitle: el("adm-unit-sub").value.trim(),
    };
    const existingUnit = unitId && db.units.find((unit) => unit.id === unitId);
    if (existingUnit) {
      Object.assign(existingUnit, unitData);
    } else {
      db.units.push({
        id: `unit-${Date.now()}`,
        ...unitData,
        status: "published",
        order: db.units.length + 1,
      });
    }
    saveDb(db);
    resetUnitForm();
    loadAdminContent();
    renderPath();
  });

  el("adm-lesson-subj").addEventListener("change", () => {
    populateAdminUnitOptions(el("adm-lesson-subj").value, "", "lesson");
  });

  el("adm-ex-subj").addEventListener("change", () => {
    populateAdminUnitOptions(el("adm-ex-subj").value, "", "exercise");
    el("adm-ex-lesson").innerHTML = `<option value="" selected disabled>اختر الدرس</option>`;
  });

  el("adm-ex-unit").addEventListener("change", () => {
    populateAdminLessonOptions(el("adm-ex-subj").value, el("adm-ex-unit").value);
  });

  el("admin-lesson-form").addEventListener("submit", (e) => {
    e.preventDefault();
    db.lessons.push({
      id: `lesson-${Date.now()}`,
      unitId: el("adm-lesson-unit").value,
      title: el("adm-lesson-title").value.trim(),
      status: "published",
      exercises: [],
    });
    saveDb(db);
    resetLessonForm();
    loadAdminContent();
    renderPath();
  });

  function addChoiceField(value = "") {
    const row = document.createElement("div");
    row.style.cssText = "display:flex;gap:6px;align-items:center;";
    const input = document.createElement("input");
    input.className = "duo-input adm-choice-input";
    input.placeholder = "خيار إجابة";
    input.value = value;
    const removeButton = document.createElement("button");
    removeButton.type = "button";
    removeButton.className = "btn-outline";
    removeButton.title = "حذف الخيار";
    removeButton.textContent = "✕";
    row.append(input, removeButton);
    removeButton.addEventListener("click", async () => {
      if (await confirmDeletion("هل تريد حذف هذا الخيار؟")) row.remove();
    });
    el("adm-choices-container").appendChild(row);
  }

  function resetChoiceFields() {
    el("adm-choices-container").innerHTML = "";
    addChoiceField();
    addChoiceField();
  }

  function addAlternateAnswerField(value = "") {
    const row = document.createElement("div");
    row.style.cssText = "display:flex;gap:6px;align-items:center;";
    const input = document.createElement("input");
    input.className = "duo-input adm-alternate-answer-input";
    input.placeholder = "صياغة صحيحة بديلة";
    input.value = value;
    const removeButton = document.createElement("button");
    removeButton.type = "button";
    removeButton.className = "btn-outline";
    removeButton.title = "حذف الصياغة البديلة";
    removeButton.textContent = "✕";
    row.append(input, removeButton);
    removeButton.addEventListener("click", async () => {
      if (await confirmDeletion("هل تريد حذف هذه الصياغة البديلة؟")) row.remove();
    });
    el("adm-alternate-answers").appendChild(row);
  }

  el("adm-add-choice-btn").addEventListener("click", () => addChoiceField());
  el("adm-add-alternate-answer-btn").addEventListener("click", () => addAlternateAnswerField());
  resetChoiceFields();
  el("adm-ex-cancel-edit").addEventListener("click", resetExerciseForm);

  el("admin-exercise-form").addEventListener("submit", (e) => {
    e.preventDefault();
    const lesson = db.lessons.find((l) => l.id === el("adm-ex-lesson").value);
    if (!lesson) return;
    const choices = Array.from(document.querySelectorAll(".adm-choice-input"))
      .map((inp) => inp.value.trim())
      .filter(Boolean);
    const exerciseId = el("adm-ex-id").value;
    const exercise = {
      id: exerciseId || `ex-${Date.now()}`,
      type: el("adm-ex-type").value,
      prompt: el("adm-ex-prompt").value.trim(),
      codeLang: el("adm-ex-code-lang").value,
      codeSnippet: el("adm-ex-code").value,
      choices,
      correctAnswer: el("adm-ex-answer").value.trim(),
      correctAnswers: Array.from(document.querySelectorAll(".adm-alternate-answer-input"))
        .map((input) => input.value.trim())
        .filter(Boolean),
      correctMessage: el("adm-ex-correct-message").value.trim(),
      wrongExplanation: el("adm-ex-wrong-explanation").value.trim(),
      explanation: el("adm-ex-wrong-explanation").value.trim(),
    };
    const previousLesson = exerciseId && db.lessons.find((item) =>
      item.exercises.some((itemExercise) => itemExercise.id === exerciseId)
    );
    if (previousLesson) {
      const previousIndex = previousLesson.exercises.findIndex((item) => item.id === exerciseId);
      if (previousLesson === lesson) previousLesson.exercises.splice(previousIndex, 1, exercise);
      else {
        previousLesson.exercises.splice(previousIndex, 1);
        lesson.exercises.push(exercise);
      }
    } else {
      lesson.exercises.push(exercise);
    }
    saveDb(db);
    resetExerciseForm();
    loadAdminContent();
  });

  // Auth handlers
  el("tab-login").addEventListener("click", () => {
    authMode = "login";
    el("tab-login").classList.add("active");
    el("tab-signup").classList.remove("active");
    el("auth-name").classList.add("hidden");
    el("auth-submit-btn").value = "دخول";
    showAlert("");
  });

  el("tab-signup").addEventListener("click", () => {
    authMode = "signup";
    el("tab-signup").classList.add("active");
    el("tab-login").classList.remove("active");
    el("auth-name").classList.remove("hidden");
    el("auth-submit-btn").value = "إنشاء حساب";
    showAlert("");
  });

  async function enterSupabaseSession(authUser) {
    await loadRemoteData(authUser);
    renderHeader();
    if (adminViewRequested && currentUser.role === "admin") {
      loadAdminContent();
      if (editExerciseId) loadExerciseForEditing(editExerciseId);
      switchTab("admin");
      return;
    }
    enterApp();
  }

  el("auth-form").addEventListener("submit", async (e) => {
    e.preventDefault();
    const email = el("auth-email").value.trim().toLowerCase();
    const password = el("auth-password").value;
    showAlert("");
    try {
      if (authMode === "signup") {
        const name = el("auth-name").value.trim() || email.split("@")[0];
        if (password.length < 6) return showAlert("كلمة المرور يجب أن تكون 6 أحرف على الأقل.");
        const result = failOnError(await supabase.auth.signUp({
          email,
          password,
          options: {
            data: { full_name: name },
            emailRedirectTo: window.location.href,
          },
        }));
        if (!result.session) {
          showAlert("تم إنشاء الحساب. افتح رسالة التحقق في بريدك الإلكتروني ثم سجّل الدخول.");
          return;
        }
        await enterSupabaseSession(result.user);
      } else if (authMode === "recovery") {
        const result = failOnError(await supabase.auth.updateUser({ password }));
        history.replaceState({}, "", window.location.pathname);
        await enterSupabaseSession(result.user);
      } else {
        const result = failOnError(await supabase.auth.signInWithPassword({ email, password }));
        await enterSupabaseSession(result.user);
      }
    } catch (error) {
      showAlert(`تعذر تسجيل الدخول: ${error.message}`);
    }
  });

  el("google-btn").addEventListener("click", async () => {
    try {
      const { error } = await supabase.auth.signInWithOAuth({
        provider: "google",
        options: { redirectTo: window.location.href },
      });
      if (error) throw error;
    } catch (error) {
      showAlert(`تعذر بدء تسجيل الدخول عبر Google: ${error.message}`);
    }
  });

  el("forgot-password-link").addEventListener("click", async (e) => {
    e.preventDefault();
    const email = el("auth-email").value.trim().toLowerCase();
    if (!email) return showAlert("أدخل بريدك الإلكتروني أولًا.");
    try {
      failOnError(await supabase.auth.resetPasswordForEmail(email, {
        redirectTo: `${window.location.origin}${window.location.pathname}`,
      }));
      showAlert("إذا كان البريد مسجلًا، ستصلك رسالة لإعادة تعيين كلمة المرور.");
    } catch (error) {
      showAlert(`تعذر إرسال رسالة الاستعادة: ${error.message}`);
    }
  });

  el("logout-btn").addEventListener("click", async () => {
    try {
      failOnError(await supabase.auth.signOut());
      currentUser = null;
      activeTab = null;
      tabHistory.length = 0;
      remoteSnapshot = null;
      db = { settings: { dailyChallengeLimit: 5 }, users: [], years: [], subjects: [], units: [], lessons: [], progress: {}, popups: [] };
      renderHeader();
    } catch (error) {
      showAlert(`تعذر تسجيل الخروج: ${error.message}`);
    }
  });

  document.querySelectorAll("#main-nav .nav-pill[data-tab]").forEach((btn) => {
    btn.addEventListener("click", () => switchTab(btn.dataset.tab));
  });

  function enterApp() {
    renderHeader();
    renderPath();
    renderSubjects();
    switchTab("path");
    checkActivePopups();
  }

  function showPasswordRecoveryForm() {
    passwordRecoveryPending = true;
    currentUser = null;
    renderHeader();
    authMode = "recovery";
    el("auth-heading").textContent = "تعيين كلمة مرور جديدة";
    el("auth-name").classList.add("hidden");
    el("auth-password").value = "";
    el("auth-password").placeholder = "كلمة المرور الجديدة";
    el("auth-submit-btn").value = "حفظ كلمة المرور";
    el("auth-tabs").classList.add("hidden");
    el("forgot-password-link").classList.add("hidden");
    document.querySelector(".social-account-container").classList.add("hidden");
  }

  supabase.auth.onAuthStateChange((event) => {
    if (event === "PASSWORD_RECOVERY") showPasswordRecoveryForm();
  });

  async function finishInitialAuthCheck() {
    const elapsed = performance.now() - window.STUDINGO_AUTH_CHECK_STARTED_AT;
    const remaining = Math.max(0, 1200 - elapsed);
    if (remaining > 0) {
      await new Promise((resolve) => window.setTimeout(resolve, remaining));
    }
    const waitPage = el("auth-wait-page");
    if (waitPage) waitPage.remove();
    document.documentElement.classList.remove("auth-check-pending");
  }

  async function initialize() {
    renderHeader();
    try {
      const result = failOnError(await supabase.auth.getSession());
      if (result.session && (window.location.hash.includes("type=recovery") || passwordRecoveryPending)) {
        showPasswordRecoveryForm();
      } else if (result.session) {
        await enterSupabaseSession(result.session.user);
      }
    } catch (error) {
      showAlert(`تعذر الاتصال بـ Supabase: ${error.message}`);
    } finally {
      await finishInitialAuthCheck();
    }
  }

  initialize();
})();
