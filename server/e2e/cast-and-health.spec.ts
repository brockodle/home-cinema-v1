import { test, expect } from '@playwright/test';

test('server health responds', async ({ request }) => {
  const res = await request.get('/api/health');
  expect(res.ok()).toBeTruthy();
  const body = await res.json();
  expect(body).toBeTruthy();
});

test('cast receiver page loads', async ({ page }) => {
  await page.goto('/cast-receiver/');
  await expect(page.locator('body')).toBeVisible();
  await expect(page).toHaveTitle(/cast|home cinema|receiver/i);
});
