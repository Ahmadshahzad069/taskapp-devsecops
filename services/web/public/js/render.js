// Pure rendering helpers: they return HTML strings and never touch the
// DOM, which keeps them easy to unit-test.

const STATUS_LABELS = {
  todo: 'To do',
  in_progress: 'In progress',
  done: 'Done',
};

const NEXT_STATUS = {
  todo: 'in_progress',
  in_progress: 'done',
  done: 'todo',
};

export function escapeHtml(value) {
  return String(value)
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}

export function statusLabel(status) {
  return STATUS_LABELS[status] || 'Unknown';
}

export function nextStatus(status) {
  return NEXT_STATUS[status] || 'todo';
}

export function renderTask(task) {
  const id = Number(task.id);
  const doneClass = task.status === 'done' ? ' done' : '';
  return [
    `<li class="task${doneClass}" data-id="${id}">`,
    `<span class="task-title">${escapeHtml(task.title)}</span>`,
    `<span class="badge">${statusLabel(task.status)}</span>`,
    `<button type="button" class="secondary" data-action="advance" data-id="${id}" data-next="${nextStatus(task.status)}">Next</button>`,
    `<button type="button" class="secondary" data-action="delete" data-id="${id}">Delete</button>`,
    '</li>',
  ].join('');
}

export function renderTaskList(tasks) {
  if (!Array.isArray(tasks) || tasks.length === 0) {
    return '<li class="empty">No tasks yet. Add one above.</li>';
  }
  return tasks.map(renderTask).join('');
}
