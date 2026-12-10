"use strict";

const $ = (sel) => document.querySelector(sel);

function showError(msg) {
  $("#error").textContent = msg;
  $("#error").hidden = !msg;
}

// Minden backend-hívás ezen megy át: fetch → JSON → hibakezelés.
async function api(path, options = {}) {
  const resp = await fetch(path, {
    cache: "no-store",
    headers: { "Content-Type": "application/json" },
    ...options,
  });
  const data = await resp.json().catch(() => ({}));
  if (!resp.ok) throw new Error(data.error || `Hiba (${resp.status})`);
  return data;
}

// Feladatlista kirajzolása. textContent: a beírt szöveg nem futhat le HTML-ként (XSS-védelem).
// „létrehozta”: annak az API-replikának a neve, amelyik az adatbázisba írta a feladatot.
function renderTasks(tasks) {
  const list = $("#task-list");
  list.replaceChildren();
  $("#empty").hidden = tasks.length > 0;
  for (const task of tasks) {
    const li = document.createElement("li");
    const title = document.createElement("div");
    title.textContent = task.title;
    const meta = document.createElement("div");
    meta.className = "meta";
    meta.textContent = `#${task.id} · ${new Date(task.created_at).toLocaleString("hu-HU")} · létrehozta: ${task.created_by}`;
    li.append(title, meta);
    list.append(li);
  }
}

// Lista lekérése: GET /api/tasks
async function loadTasks() {
  try {
    renderTasks(await api("/api/tasks"));
  } catch (err) {
    showError(err.message);
  }
}

// Új feladat: POST /api/tasks, utána a lista újratöltése
$("#task-form").addEventListener("submit", async (event) => {
  event.preventDefault();
  const input = $("#task-title");
  try {
    await api("/api/tasks", { method: "POST", body: JSON.stringify({ title: input.value }) });
    input.value = "";
    showError("");
  } catch (err) {
    showError(err.message);
  }
  loadTasks();
});

// Indulás: a lista betöltése
loadTasks();
