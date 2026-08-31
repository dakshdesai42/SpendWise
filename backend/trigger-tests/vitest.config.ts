import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    globals: true,
    // Triggers are asynchronous and the emulator is not fast. These are
    // integration tests against a real Firestore + Functions runtime, not
    // unit tests.
    testTimeout: 30_000,
    hookTimeout: 30_000,
    // One file at a time. Every test in here writes to the same `settlements`
    // collection, and the guard queries that collection by participant pair —
    // parallel files would build cohorts out of each other's documents.
    fileParallelism: false,
  },
});
