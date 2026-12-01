import { readFile } from 'node:fs/promises';
import { request } from 'node:https';
import { resolve } from 'node:path';

const origin = 'https://127.0.0.1:28443';
const realm = '/admin/realms/whitehat-local';
const username = 'wh-local-owner';

async function configureOwner(email, stateDir) {
  if (!email || email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    throw new Error('Provide the email address to use for local owner sign-in.');
  }
  const [ca, credentials] = await Promise.all([
    readFile(resolve(stateDir, 'ca.crt')),
    readFile(resolve(stateDir, 'credentials.env'), 'utf8'),
  ]);
  const password = credentials.match(/^WH_LOCAL_ADMIN_PASSWORD=([a-f0-9]{48})\r?$/m)?.[1];
  if (!password) throw new Error('The saved local administrator credential is missing or invalid.');

  function call(method, path, { token, data, contentType } = {}) {
    return new Promise((resolveResponse, reject) => {
      const headers = {};
      if (token) headers.Authorization = `Bearer ${token}`;
      if (data) {
        headers['Content-Type'] = contentType ?? 'application/json';
        headers['Content-Length'] = Buffer.byteLength(data);
      }
      const req = request(new URL(path, origin), { method, ca, headers }, res => {
        let body = '';
        res.setEncoding('utf8');
        res.on('data', chunk => { body += chunk; });
        res.once('error', reject);
        res.once('end', () => {
          if (res.statusCode < 200 || res.statusCode >= 300) {
            reject(new Error(`Local Keycloak rejected the ${method} request (HTTP ${res.statusCode}).`));
            return;
          }
          try { resolveResponse(body ? JSON.parse(body) : undefined); }
          catch { reject(new Error('Local Keycloak returned an invalid response.')); }
        });
      });
      req.setTimeout(8000, () => req.destroy(new Error('Local Keycloak did not respond. Keep the pilot running.')));
      req.once('error', reject);
      req.end(data);
    });
  }

  const data = new URLSearchParams({
    client_id: 'admin-cli', grant_type: 'password', username: 'wh-local-admin', password,
  }).toString();
  const { access_token: token } = await call('POST', '/realms/master/protocol/openid-connect/token', {
    data, contentType: 'application/x-www-form-urlencoded',
  });
  if (!token) throw new Error('Local Keycloak did not grant administrator access.');

  const settings = await call('GET', realm, { token });
  if (settings.loginWithEmailAllowed === false || settings.verifyEmail === true) {
    throw new Error('The local realm does not allow sign-in with an unverified email alias.');
  }
  const query = filter => `${realm}/users?${new URLSearchParams({ ...filter, exact: 'true' })}`;
  const [owner] = await call('GET', query({ username }), { token });
  if (owner?.username !== username || !owner.id || !owner.enabled) {
    throw new Error('The enabled local pilot owner account could not be found.');
  }
  const matching = await call('GET', query({ email }), { token });
  if (matching.some(user => user.id !== owner.id)) throw new Error('This email belongs to another local account.');

  if (owner.email?.toLowerCase() !== email.toLowerCase()) {
    const path = `${realm}/users/${encodeURIComponent(owner.id)}`;
    await call('PUT', path, {
      token, data: JSON.stringify({
        username, firstName: owner.firstName, lastName: owner.lastName, email, emailVerified: false,
      }),
    });
    const saved = await call('GET', path, { token });
    if (saved.id !== owner.id || saved.email?.toLowerCase() !== email.toLowerCase()) {
      throw new Error('The email update could not be verified.');
    }
  }
  console.log('WHITEHAT_OWNER_EMAIL_READY');
}

const [, , email, stateDir = process.env.WH_LOCAL_STATE || 'build/local-staging'] = process.argv;
try {
  await configureOwner(email?.trim(), stateDir);
} catch (error) {
  if (error.code === 'ENOENT') console.error('Open Terminal in the existing pilot folder, or supply its private state path.');
  else if (error.code === 'ECONNREFUSED') console.error('Start the local pilot and keep its Terminal window open.');
  else console.error(error.message);
  process.exitCode = 1;
}
