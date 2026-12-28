// In this folder: npm ci && npm test
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, test } from 'node:test';

const port = 20000 + (process.pid % 20000), base = `http://127.0.0.1:${port}`;
const folder = mkdtempSync(join(tmpdir(), 'nosh-pair-')), file = join(folder, 'code');
const code = 'a'.repeat(24), newer = 'b'.repeat(24);
let server;

before(async () => {
	writeFileSync(file, code + '\n');
	server = spawn(process.execPath, [new URL('pair.mjs', import.meta.url).pathname], {
		stdio: 'inherit',
		env: { PORT: String(port), PAIR_CODE_FILE: file, RESTAURANTEER_SYNC_TOKEN: 'secret-token',
			NOSH_CHECKOUT: import.meta.dirname }
	});
	for (let n = 0; n < 50; n++) {
		if (await fetch(base).catch(() => null)) return;
		await new Promise((done) => setTimeout(done, 100));
	}
});
after(() => { server.kill(); rmSync(folder, { recursive: true }); });

const exchange = (body) => fetch(`${base}/pair`, { method: 'POST', body: typeof body === 'string' ? body : JSON.stringify(body) });

test('the page opens the app and never holds the token', async () => {
	const reply = await fetch(`${base}/pair/${code}`), text = await reply.text();
	assert.equal(reply.status, 200);
	assert.ok(text.includes(`nosh://pair?url=${encodeURIComponent(`https://127.0.0.1:${port}`)}&amp;code=${code}`));
	assert.ok(!text.includes('secret-token'));
});

test('a code works more than once, and wrong ones do not', async () => {
	for (let n = 0; n < 2; n++) assert.deepEqual(await (await exchange({ code })).json(), { token: 'secret-token' });
	for (const wrong of [{ code: newer }, { code: '' }, { code: [code] }, {}, 'null', '{', 'x'.repeat(5000)]) assert.equal((await exchange(wrong)).status, 403);
	assert.equal((await fetch(`${base}/pair/${newer}`)).status, 410);
	assert.equal((await fetch(`${base}/pair`)).status, 404);
	assert.equal((await fetch(`${base}/`)).status, 404);
});

test('a new code replaces the old one without a restart', async () => {
	writeFileSync(file, newer);
	assert.equal((await exchange({ code })).status, 403);
	assert.equal((await fetch(`${base}/pair/${code}`)).status, 410);
	assert.equal((await exchange({ code: newer })).status, 200);
	writeFileSync(file, '');
	assert.equal((await exchange({ code: '' })).status, 403);
});
