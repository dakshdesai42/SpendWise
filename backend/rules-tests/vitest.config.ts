import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    include: ['tests/**/*.test.ts'],
    // The emulator is ONE shared database for the whole run. Every file calls
    // clearFirestore() between tests, so files must NOT run concurrently —
    // otherwise one file wipes another file's fixtures mid-assertion and the
    // failures look like rule bugs when they are only scheduling.
    fileParallelism: false,
    sequence: { concurrent: false },
    // Emulator round-trips plus rules `get()` lookups are slower than unit
    // tests; the defaults are too tight on a cold emulator.
    testTimeout: 20_000,
    hookTimeout: 60_000,
  },
});
