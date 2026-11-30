// Thin client for the task API. The frontend always calls relative
// /api/* URLs: on AWS the load balancer routes them to the api target
// group; locally nginx proxies them to the api container.

export class ApiError extends Error {
  constructor(message, status) {
    super(message);
    this.name = 'ApiError';
    this.status = status;
  }
}

export function createApiClient(fetchImpl = globalThis.fetch, baseUrl = '') {
  async function call(path, options = {}) {
    const res = await fetchImpl(`${baseUrl}${path}`, {
      headers: { 'Content-Type': 'application/json' },
      ...options,
    });
    if (res.status === 204) return null;
    const body = await res.json().catch(() => null);
    if (!res.ok) {
      throw new ApiError(body?.error || `request failed with status ${res.status}`, res.status);
    }
    return body;
  }

  return {
    listTasks: () => call('/api/tasks'),
    createTask: (title) => call('/api/tasks', { method: 'POST', body: JSON.stringify({ title }) }),
    updateTask: (id, changes) =>
      call(`/api/tasks/${encodeURIComponent(id)}`, {
        method: 'PATCH',
        body: JSON.stringify(changes),
      }),
    deleteTask: (id) => call(`/api/tasks/${encodeURIComponent(id)}`, { method: 'DELETE' }),
    health: () => call('/api/health'),
  };
}
