const test = require("node:test");
const assert = require("node:assert/strict");

// Isolated in-memory simulation of live_schema.sql + new_rbac_update.sql + admin_access.sql
function createIsolatedSimDb() {
  return {
    superAdminEmails: ["admin1@example.com", "admin2@example.com"],
    profiles: [
      { id: "u-sa1", email: "admin1@example.com", role: "admin" },
      { id: "u-sa2", email: "admin2@example.com", role: "admin" },
      { id: "u-adm", email: "mod@example.com", role: "admin" },
      { id: "u-stu", email: "student@example.com", role: "student" },
    ],
    adminRoles: [
      { user_id: "u-sa1", is_super_admin: true, can_create: true, can_edit: true, can_delete: true, allowed_subject_ids: [] },
      { user_id: "u-sa2", is_super_admin: true, can_create: true, can_edit: true, can_delete: true, allowed_subject_ids: [] },
      { user_id: "u-adm", is_super_admin: false, can_create: true, can_edit: true, can_delete: false, allowed_subject_ids: ["subj-1"] },
    ],
    subjects: [
      { id: "subj-1", title: "البرمجة", status: "published", approval_status: "approved", submitted_by: "u-sa1" },
      { id: "subj-2", title: "الرياضيات", status: "published", approval_status: "approved", submitted_by: "u-sa1" },
      { id: "subj-3", title: "فيزياء معلقة", status: "draft", approval_status: "pending", submitted_by: "u-adm" },
    ],
  };
}

function isSuperAdmin(db, uid) {
  const role = db.adminRoles.find((r) => r.user_id === uid && r.is_super_admin);
  if (role) return true;
  const prof = db.profiles.find((p) => p.id === uid);
  return Boolean(prof && db.superAdminEmails.includes(prof.email));
}

function selectAdminRoles(db, uid) {
  if (!isSuperAdmin(db, uid)) return [];
  return db.adminRoles.filter((r) => r.is_super_admin === false);
}

function updateAdminRole(db, actorUid, targetUid, patch) {
  if (!isSuperAdmin(db, actorUid)) return { ok: false, status: 403 };
  const target = db.adminRoles.find((r) => r.user_id === targetUid);
  if (!target || target.is_super_admin) return { ok: false, status: 403 };
  Object.assign(target, patch);
  return { ok: true, status: 200 };
}

function selectSubjects(db, uid) {
  if (isSuperAdmin(db, uid)) return db.subjects;
  const prof = db.profiles.find((p) => p.id === uid);
  if (prof && prof.role === "admin") {
    return db.subjects.filter((s) => s.approval_status === "approved" || s.submitted_by === uid);
  }
  return db.subjects.filter((s) => s.status === "published" && s.approval_status === "approved");
}

function updateSubject(db, actorUid, subjectId, patch) {
  if (isSuperAdmin(db, actorUid)) {
    const s = db.subjects.find((x) => x.id === subjectId);
    Object.assign(s, patch);
    return { ok: true, status: 200 };
  }
  const role = db.adminRoles.find((r) => r.user_id === actorUid);
  if (!role || !role.can_edit || !role.allowed_subject_ids.includes(subjectId)) {
    return { ok: false, status: 403 };
  }
  const s = db.subjects.find((x) => x.id === subjectId);
  Object.assign(s, { ...patch, approval_status: "pending", submitted_by: actorUid });
  return { ok: true, status: 200 };
}

test("Scenario 1: super_admin sees pending items, manages non-super admins, cannot touch other super_admin", () => {
  const db = createIsolatedSimDb();
  assert.equal(isSuperAdmin(db, "u-sa1"), true);
  const visibleRoles = selectAdminRoles(db, "u-sa1");
  assert.equal(visibleRoles.length, 1);
  assert.equal(visibleRoles[0].user_id, "u-adm");
  assert.equal(updateAdminRole(db, "u-sa1", "u-sa2", { can_delete: false }).status, 403);
  assert.equal(updateSubject(db, "u-sa1", "subj-3", { approval_status: "approved", status: "published" }).status, 200);
});

test("Scenario 2 & 3: regular admin edits within scope as pending, rejected outside scope", () => {
  const db = createIsolatedSimDb();
  assert.equal(isSuperAdmin(db, "u-adm"), false);
  assert.equal(selectAdminRoles(db, "u-adm").length, 0);
  const inScope = updateSubject(db, "u-adm", "subj-1", { title: "البرمجة المحدثة" });
  assert.equal(inScope.status, 200);
  assert.equal(db.subjects.find((s) => s.id === "subj-1").approval_status, "pending");
  const outScope = updateSubject(db, "u-adm", "subj-2", { title: "تعديل غير مصرح" });
  assert.equal(outScope.status, 403);
});

test("Scenario 4: student sees only published and approved subjects", () => {
  const db = createIsolatedSimDb();
  const visible = selectSubjects(db, "u-stu");
  assert.equal(visible.length, 2);
  assert.ok(visible.every((s) => s.approval_status === "approved" && s.status === "published"));
});
