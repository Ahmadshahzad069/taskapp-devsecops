// DOM wiring for the page. Logic lives in api.js and render.js (tested);
// this file only connects them to the browser.
import { createApiClient } from './api.js';
import { renderTaskList } from './render.js';

const api = createApiClient();
const form = document.getElementById('task-form');
const input = document.getElementById('task-title');
const list = document.getElementById('task-list');
const message = document.getElementById('message');

function showMessage(text) {
  message.textContent = text;
}

async function refresh() {
  try {
    list.innerHTML = renderTaskList(await api.listTasks());
  } catch (err) {
    showMessage(`Could not load tasks: ${err.message}`);
  }
}

form.addEventListener('submit', async (event) => {
  event.preventDefault();
  const title = input.value.trim();
  if (!title) return;
  try {
    await api.createTask(title);
    input.value = '';
    showMessage('Task added.');
    await refresh();
  } catch (err) {
    showMessage(`Could not add task: ${err.message}`);
  }
});

list.addEventListener('click', async (event) => {
  const button = event.target.closest('button[data-action]');
  if (!button) return;
  const { action, id, next } = button.dataset;
  try {
    if (action === 'advance') await api.updateTask(id, { status: next });
    if (action === 'delete') await api.deleteTask(id);
    await refresh();
  } catch (err) {
    showMessage(`Action failed: ${err.message}`);
  }
});

async function loadVersions() {
  try {
    const web = await fetch('/version.json').then((r) => r.json());
    document.getElementById('web-version').textContent = web.version;
  } catch {
    document.getElementById('web-version').textContent = 'unknown';
  }
  try {
    const health = await api.health();
    document.getElementById('api-version').textContent = health.version;
  } catch {
    document.getElementById('api-version').textContent = 'unreachable';
  }
}

void refresh();
void loadVersions();
