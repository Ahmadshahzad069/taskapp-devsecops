import {
  escapeHtml,
  nextStatus,
  renderTask,
  renderTaskList,
  statusLabel,
} from '../public/js/render.js';

describe('escapeHtml', () => {
  test('escapes characters that could inject markup', () => {
    expect(escapeHtml('<img src=x onerror="alert(1)">')).toBe(
      '&lt;img src=x onerror=&quot;alert(1)&quot;&gt;',
    );
    expect(escapeHtml("Tom & Jerry's")).toBe('Tom &amp; Jerry&#39;s');
  });

  test('stringifies non-string values', () => {
    expect(escapeHtml(42)).toBe('42');
  });
});

describe('status helpers', () => {
  test('labels known statuses', () => {
    expect(statusLabel('todo')).toBe('To do');
    expect(statusLabel('in_progress')).toBe('In progress');
    expect(statusLabel('done')).toBe('Done');
    expect(statusLabel('weird')).toBe('Unknown');
  });

  test('cycles through statuses', () => {
    expect(nextStatus('todo')).toBe('in_progress');
    expect(nextStatus('in_progress')).toBe('done');
    expect(nextStatus('done')).toBe('todo');
    expect(nextStatus(undefined)).toBe('todo');
  });
});

describe('renderTask', () => {
  test('renders an escaped title and action buttons', () => {
    const html = renderTask({ id: 7, title: '<b>ship it</b>', status: 'todo' });
    expect(html).toContain('data-id="7"');
    expect(html).toContain('&lt;b&gt;ship it&lt;/b&gt;');
    expect(html).not.toContain('<b>');
    expect(html).toContain('data-next="in_progress"');
  });

  test('marks done tasks', () => {
    expect(renderTask({ id: 1, title: 'x', status: 'done' })).toContain('class="task done"');
  });

  test('coerces ids to numbers so attributes cannot be injected', () => {
    expect(renderTask({ id: '1" onclick="x', title: 'x', status: 'todo' })).toContain(
      'data-id="NaN"',
    );
  });
});

describe('renderTaskList', () => {
  test('shows an empty state', () => {
    expect(renderTaskList([])).toContain('No tasks yet');
    expect(renderTaskList(null)).toContain('No tasks yet');
  });

  test('renders every task', () => {
    const html = renderTaskList([
      { id: 1, title: 'a', status: 'todo' },
      { id: 2, title: 'b', status: 'done' },
    ]);
    expect(html.match(/<li class="task/g)).toHaveLength(2);
  });
});
