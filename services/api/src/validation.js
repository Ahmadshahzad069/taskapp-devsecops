'use strict';

const MAX_TITLE_LENGTH = 200;
const STATUSES = ['todo', 'in_progress', 'done'];

class ValidationError extends Error {
  constructor(message) {
    super(message);
    this.name = 'ValidationError';
    this.status = 400;
  }
}

function validateTitle(title) {
  if (typeof title !== 'string') {
    throw new ValidationError('title must be a string');
  }
  const trimmed = title.trim();
  if (trimmed.length === 0) {
    throw new ValidationError('title must not be empty');
  }
  if (trimmed.length > MAX_TITLE_LENGTH) {
    throw new ValidationError(`title must be at most ${MAX_TITLE_LENGTH} characters`);
  }
  return trimmed;
}

function validateStatus(status) {
  if (!STATUSES.includes(status)) {
    throw new ValidationError(`status must be one of: ${STATUSES.join(', ')}`);
  }
  return status;
}

function validateNewTask(body) {
  if (!body || typeof body !== 'object') {
    throw new ValidationError('request body must be a JSON object');
  }
  return {
    title: validateTitle(body.title),
    status: body.status === undefined ? 'todo' : validateStatus(body.status),
  };
}

function validateTaskUpdate(body) {
  if (!body || typeof body !== 'object') {
    throw new ValidationError('request body must be a JSON object');
  }
  const update = {};
  if (body.title !== undefined) update.title = validateTitle(body.title);
  if (body.status !== undefined) update.status = validateStatus(body.status);
  if (Object.keys(update).length === 0) {
    throw new ValidationError('provide at least one of: title, status');
  }
  return update;
}

function parseId(raw) {
  const id = Number(raw);
  if (!Number.isInteger(id) || id <= 0) {
    throw new ValidationError('id must be a positive integer');
  }
  return id;
}

module.exports = {
  MAX_TITLE_LENGTH,
  STATUSES,
  ValidationError,
  validateNewTask,
  validateTaskUpdate,
  parseId,
};
