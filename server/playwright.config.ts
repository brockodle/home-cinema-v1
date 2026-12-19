import { defineConfig, devices } from '@playwright/test';

const port = process.env.E2E_PORT || '18787';
const baseURL = process.env.E2E_BASE_URL || `http://127.0.0.1:${port}`;

export default defineConfig({
  testDir: 'e2e',
  fullyParallel: false,
  workers: 1,
  timeout: 60_000,
  use: {
    baseURL,
    trace: 'on-first-retry',
  },
  webServer: {
    command: `PORT=${port} AUTH_LAN_OPEN=1 JWT_SECRET=public-e2e-secret-not-for-production npx tsx src/index.ts`,
    cwd: 'server',
    url: `${baseURL}/api/health`,
    reuseExistingServer: !process.env.CI,
    timeout: 120_000,
  },
  projects: [
    {
      name: 'chromium',
      use: { ...devices['Desktop Chrome'] },
    },
  ],
});
