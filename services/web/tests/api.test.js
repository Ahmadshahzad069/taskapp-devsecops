import { jest } from '@jest/globals';
import { ApiError, createApiClient } from '../public/js/api.js';

function response(status, body) {
  return {
    status,
    ok: status >= 200 && status < 300,
    json:
      body === undefined ? () => Promise.reject(new Error('no body')) : () => Promise.resolve(body),
  };
}

describe('createApiClient', () => {
  test('lists tasks', async () => {
    const fetchImpl = jest.fn().mockResolvedValue(response(200, [{ id: 1 }]));
    const api = createApiClient(fetchImpl);
    await expect(api.listTasks()).resolves.toEqual([{ id: 1 }]);
    expect(fetchImpl).toHaveBeenCalledWith('/api/tasks', expect.any(Object));
  });

  test('creates a task with a JSON body', async () => {
    const fetchImpl = jest.fn().mockResolvedValue(response(201, { id: 1, title: 'x' }));
    await createApiClient(fetchImpl).createTask('x');
    const [, options] = fetchImpl.mock.calls[0];
    expect(options.method).toBe('POST');
    expect(JSON.parse(options.body)).toEqual({ title: 'x' });
  });

  test('updates a task with PATCH and an encoded id', async () => {
    const fetchImpl = jest.fn().mockResolvedValue(response(200, { id: 3, status: 'done' }));
    await createApiClient(fetchImpl).updateTask('3', { status: 'done' });
    expect(fetchImpl.mock.calls[0][0]).toBe('/api/tasks/3');
    expect(fetchImpl.mock.calls[0][1].method).toBe('PATCH');
  });

  test('delete returns null on 204', async () => {
    const fetchImpl = jest.fn().mockResolvedValue(response(204));
    await expect(createApiClient(fetchImpl).deleteTask(3)).resolves.toBeNull();
  });

  test('health calls the health endpoint', async () => {
    const fetchImpl = jest.fn().mockResolvedValue(response(200, { status: 'ok' }));
    await expect(createApiClient(fetchImpl, 'http://x').health()).resolves.toEqual({
      status: 'ok',
    });
    expect(fetchImpl.mock.calls[0][0]).toBe('http://x/api/health');
  });

  test('throws ApiError with the server message', async () => {
    const fetchImpl = jest
      .fn()
      .mockResolvedValue(response(400, { error: 'title must not be empty' }));
    const promise = createApiClient(fetchImpl).createTask('');
    await expect(promise).rejects.toBeInstanceOf(ApiError);
    await expect(promise).rejects.toMatchObject({
      status: 400,
      message: 'title must not be empty',
    });
  });

  test('throws a generic error when the body is not JSON', async () => {
    const fetchImpl = jest.fn().mockResolvedValue(response(502));
    await expect(createApiClient(fetchImpl).listTasks()).rejects.toThrow(
      'request failed with status 502',
    );
  });
});
