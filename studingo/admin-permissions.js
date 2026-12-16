(function () {
  const ENTITIES = [
    { key: "years", label: "السنوات التعليمية" },
    { key: "subjects", label: "المواد" },
    { key: "units", label: "الوحدات التعليمية" },
    { key: "lessons", label: "الدروس" },
    { key: "exercises", label: "الأسئلة" },
  ];

  const ACTIONS = [
    { key: "create", label: "إضافة" },
    { key: "edit", label: "تعديل" },
    { key: "publish", label: "نشر" },
    { key: "delete", label: "حذف" },
    { key: "reorder", label: "تقديم/تأخير" },
  ];

  function defaultPermissions() {
    const perms = {};
    ENTITIES.forEach((e) => {
      perms[e.key] = { create: false, edit: false, publish: false, delete: false, reorder: false };
    });
    return perms;
  }

  function renderPermissionsMatrix(container, adminUser, existingPerms, onSave) {
    const perms = { ...defaultPermissions(), ...(existingPerms || {}) };
    container.innerHTML = `
      <div class="card-box" style="margin-top:14px;border-color:var(--duo-blue);">
        <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:12px;">
          <h3>صلاحيات المشرف: ${adminUser.email}</h3>
          <button type="button" class="btn-outline" id="close-matrix-btn">إغلاق</button>
        </div>
        <div style="overflow-x:auto;">
          <table style="width:100%;border-collapse:collapse;text-align:center;">
            <thead>
              <tr style="border-bottom:2px solid var(--duo-border);">
                <th style="padding:8px;text-align:right;">القسم</th>
                ${ACTIONS.map((a) => `<th style="padding:8px;">${a.label}</th>`).join("")}
              </tr>
            </thead>
            <tbody>
              ${ENTITIES.map((e) => {
                const row = perms[e.key] || {};
                return `
                  <tr style="border-bottom:1px solid var(--duo-border);">
                    <td style="padding:8px;text-align:right;font-weight:700;">${e.label}</td>
                    ${ACTIONS.map(
                      (a) => `<td style="padding:8px;"><input type="checkbox" data-entity="${e.key}" data-action="${a.key}" ${row[a.key] ? "checked" : ""} /></td>`
                    ).join("")}
                  </tr>`;
              }).join("")}
            </tbody>
          </table>
        </div>
        <button type="button" id="save-matrix-btn" class="btn-duo" style="margin-top:14px;">حفظ الصلاحيات</button>
      </div>
    `;

    container.querySelector("#close-matrix-btn").onclick = () => {
      container.innerHTML = "";
    };

    container.querySelector("#save-matrix-btn").onclick = async () => {
      const updated = defaultPermissions();
      container.querySelectorAll("input[data-entity]").forEach((chk) => {
        updated[chk.dataset.entity][chk.dataset.action] = chk.checked;
      });
      await onSave(adminUser.user_id, updated);
    };
  }

  window.STUDINGO_ADMIN_PERMS = {
    ENTITIES,
    ACTIONS,
    defaultPermissions,
    renderPermissionsMatrix,
  };
})();
