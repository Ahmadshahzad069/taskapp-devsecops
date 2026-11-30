'use strict';

const {
  MAX_TITLE_LENGTH,
  ValidationError,
  validateNewTask,
  validateTaskUpdate,
  parseId,
} = require('../src/validation');

describe('validateNewTask', () => {
  test('trims the title and defaults status to todo', () => {
    expect(validateNewTask({ title: '  hello ' })).toEqual({ title: 'hello', status: 'todo' });
  });

  test('accepts an explicit valid status', () => {
    expect(validateNewTask({ title: 'a', status: 'in_progress' }).status).toBe('in_progress');
  });

  test('rejects a title that is too long', () => {
    const title = 'x'.repeat(MAX_TITLE_LENGTH + 1);
    expect(() => validateNewTask({ title })).toThrow(ValidationError);
  });

  test('rejects a missing body', () => {
    expect(() => validateNewTask(null)).toThrow('request body must be a JSON object');
  });
});

describe('validateTaskUpdate', () => {
  test('accepts a partial update', () => {
    expect(validateTaskUpdate({ status: 'done' })).toEqual({ status: 'done' });
    expect(validateTaskUpdate({ title: ' new ' })).toEqual({ title: 'new' });
  });

  test('rejects an empty update', () => {
    expect(() => validateTaskUpdate({})).toThrow('provide at least one of');
  });

  test('rejects a non-object body', () => {
    expect(() => validateTaskUpdate('oops')).toThrow(ValidationError);
  });
});

describe('parseId', () => {
  test.each(['1', '42'])('parses %s', (raw) => {
    expect(parseId(raw)).toBe(Number(raw));
  });

  test.each(['0', '-1', '1.5', 'abc', ''])('rejects %p', (raw) => {
    expect(() => parseId(raw)).toThrow('id must be a positive integer');
  });
});
