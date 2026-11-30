import js from '@eslint/js';
import jest from 'eslint-plugin-jest';
import globals from 'globals';

export default [
  {
    ignores: ['**/node_modules/**', '**/coverage/**', '**/dist/**'],
  },
  js.configs.recommended,
  {
    rules: {
      'no-console': 'off',
      eqeqeq: ['error', 'always'],
      'no-var': 'error',
      'prefer-const': 'error',
      'no-eval': 'error',
      'no-implied-eval': 'error',
    },
  },
  // API service: Node.js, CommonJS
  {
    files: ['services/api/**/*.js'],
    languageOptions: {
      sourceType: 'commonjs',
      globals: { ...globals.node },
    },
  },
  // Web service: browser ES modules
  {
    files: ['services/web/public/**/*.js'],
    languageOptions: {
      sourceType: 'module',
      globals: { ...globals.browser },
    },
  },
  // Build scripts and repo tooling: Node.js ES modules
  {
    files: ['**/*.mjs', 'load-test/**/*.js'],
    languageOptions: {
      sourceType: 'module',
      globals: { ...globals.node },
    },
  },
  // k6 load-test globals
  {
    files: ['load-test/**/*.js'],
    languageOptions: {
      globals: { __ENV: 'readonly', __VU: 'readonly', __ITER: 'readonly' },
    },
  },
  // Tests
  {
    files: ['services/*/tests/**/*.js'],
    ...jest.configs['flat/recommended'],
    settings: { jest: { version: 30 } },
    languageOptions: {
      globals: { ...globals.node, ...globals.jest },
    },
  },
  {
    files: ['services/web/tests/**/*.js'],
    languageOptions: { sourceType: 'module' },
  },
];
