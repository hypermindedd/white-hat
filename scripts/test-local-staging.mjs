import assert from 'node:assert/strict';
import {createHash, randomUUID, X509Certificate} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import {join, resolve} from 'node:path';

const state = resolve(process.env.WH_LOCAL_STATE || 'build/local-staging');
const origin = 'https://127.0.0.1:29443';
const issuerPort = '28443';
const credentials = Object.fromEntries(readFileSync(join(state, 'credentials.env'), 'utf8').trim().split('\n').map(line => {
  const separator = line.indexOf('=');
  return [line.slice(0, separator), line.slice(separator + 1)];
}));
const certificate = new X509Certificate(readFileSync(join(state, 'server.crt')));
const pin = createHash('sha256').update(certificate.publicKey.export({type: 'spki', format: 'der'})).digest('base64');
const {chromium} = createRequire(process.env.WH_PLAYWRIGHT_MODULE)('playwright');
const result = (check, details = {}) => console.log(JSON.stringify({check, pass: true, ...details}));

const browsers = [];

async function login(username, password) {
  const browser = await chromium.launch({executablePath: process.env.WH_BROWSER_BIN, args: [
    ...(process.platform === 'linux' ? ['--single-process', '--no-zygote'] : []),
    `--ignore-certificate-errors-spki-list=${pin}`,
  ]});
  browsers.push(browser);
  const context = await browser.newContext();
  const page = await context.newPage();
  page.setDefaultTimeout(15_000);
  await page.goto(origin);
  await page.locator('a[href="/auth/login"]').click();
  assert.equal(new URL(page.url()).port, issuerPort);
  assert.equal(new URL(page.url()).searchParams.get('code_challenge_method'), 'S256');
  await page.locator('#username').fill(username);
  await page.locator('#password').fill(password);
  await page.locator('#kc-login').click();
  await page.waitForURL(`${origin}/`);
  await page.locator('nav').waitFor();
  const session = (await context.cookies(origin)).find(cookie => cookie.name === '__Host-wh_session');
  assert.ok(session?.httpOnly && session?.secure && session?.sameSite === 'Lax');
  return {context, page, session};
}

async function request(page, path, {method = 'GET', data} = {}) {
  return page.evaluate(async ({path, method, data}) => {
    const headers = {};
    if (method !== 'GET') {
      const session = await (await fetch('/bff/session')).json();
      headers['X-CSRF-Token'] = session.csrf;
    }
    if (data) headers['Content-Type'] = 'application/json';
    const response = await fetch(path, {method, headers, body: data && JSON.stringify(data)});
    return {status: response.status, body: await response.json()};
  }, {path, method, data});
}

try {
  const owner = await login('wh-local-owner', credentials.WH_LOCAL_OWNER_PASSWORD);
  const support = await login('wh-local-support', credentials.WH_LOCAL_SUPPORT_PASSWORD);
  const [ownerMe, supportMe] = await Promise.all([owner, support].map(x => request(x.page, '/bff/api/v1/me')));
  assert.equal(ownerMe.status, 200);
  assert.equal(supportMe.status, 200);
  assert.notEqual(ownerMe.body.subject, supportMe.body.subject);
  result('two_real_keycloak_logins', {pkce: 'S256', secureCookies: true});

  const workspaceName = `White Hat local acceptance ${randomUUID()}`;
  await owner.page.locator('#workspace-name').fill(workspaceName);
  const created = owner.page.waitForResponse(r => r.url() === `${origin}/bff/api/v1/workspaces` && r.request().method() === 'POST');
  await owner.page.locator('#create-workspace button[type="submit"]').click();
  const workspaceResponse = await created;
  assert.equal(workspaceResponse.status(), 201);
  const workspaceId = (await workspaceResponse.json()).id;
  const workspace = `/bff/api/v1/workspaces/${workspaceId}`;
  await owner.page.waitForFunction(id => document.querySelector('#workspaces')?.value === id, workspaceId);
  const assigned = await request(owner.page, `${workspace}/members`, {method: 'POST', data: {subject: supportMe.body.subject, role: 'SUPPORT', active: true}});
  assert.ok(assigned.status === 200 || assigned.status === 201);
  await owner.page.locator('nav [data-screen="new"]').click();
  const form = owner.page.locator('#decision-form');
  await form.locator('[name="title"]').fill('Local acceptance only');
  await form.locator('[name="decision"]').fill('Synthetic backup rehearsal');
  const saved = owner.page.waitForResponse(r => r.url() === `${origin}${workspace}/decisions` && r.request().method() === 'POST');
  await form.locator('button[type="submit"]').click();
  const decisionResponse = await saved;
  assert.equal(decisionResponse.status(), 201);
  const decisionId = (await decisionResponse.json()).id;
  await owner.page.locator('h2').filter({hasText: 'Local acceptance only'}).waitFor();
  const decisionPath = `${workspace}/decisions/${decisionId}`;
  await owner.page.reload();
  assert.equal((await request(owner.page, decisionPath)).body.id, decisionId);
  await support.page.reload();
  const role = (await request(support.page, '/bff/api/v1/me')).body.workspaces.find(w => w.id === workspaceId)?.role;
  assert.equal(role, 'SUPPORT');
  const deniedDecision = await request(support.page, decisionPath);
  const deniedCost = await request(support.page, `${workspace}/admin/usage`);
  assert.ok([403, 404].includes(deniedDecision.status));
  assert.ok([403, 404].includes(deniedCost.status));
  result('owner_support_isolation_and_reload', {decisionId, workspaceId, deniedDecision: deniedDecision.status, deniedCost: deniedCost.status});

  for (const account of [owner, support]) {
    const logout = await request(account.page, '/bff/logout', {method: 'POST'});
    assert.equal(logout.status, 200);
    assert.equal(logout.body.revocation, 'confirmed');
    await account.context.addCookies([account.session]);
    assert.equal((await request(account.page, '/bff/session')).status, 401);
  }
  result('both_sessions_revoked_after_logout');

  execFileSync(process.execPath, ['scripts/local-owner-email.mjs', 'pilot-owner@example.test', state], {stdio: 'pipe'});
  const emailLogin = await login('pilot-owner@example.test', credentials.WH_LOCAL_OWNER_PASSWORD);
  const emailMe = await request(emailLogin.page, '/bff/api/v1/me');
  assert.equal(emailMe.body.subject, ownerMe.body.subject);
  assert.equal(emailMe.body.workspaces.find(w => w.id === workspaceId)?.role, 'OWNER');
  assert.equal((await request(emailLogin.page, decisionPath)).body.id, decisionId);
  result('owner_email_sign_in_preserves_subject_workspace_and_decision');
} finally {
  await Promise.all(browsers.map(browser => browser.close()));
}
