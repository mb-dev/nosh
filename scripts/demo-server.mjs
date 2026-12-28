// A throwaway server with the made-up restaurants in docs/demo, for trying the
// app or taking screenshots. It has its own port, vault and token, stays on
// this computer and leaves nothing behind.
//
//   NOSH_CHECKOUT=~/workspace/restauranteer node scripts/demo-server.mjs FOLDER
//
// FOLDER must be new or empty. It gets cert.pem, to trust in the simulator
// (`xcrun simctl keychain DEVICE add-root-cert`), and link.txt, to open there.
// Stop it with Control-C and delete the folder.
import { execFileSync, spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { cpSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { request } from 'node:http';
import { createServer } from 'node:https';
import { homedir } from 'node:os';
import { join, resolve } from 'node:path';

const checkout = process.env.NOSH_CHECKOUT ?? join(homedir(), 'workspace/restauranteer');
const port = Number(process.env.PORT ?? 19640);          // and the next one
const folder = resolve(process.argv[2] ?? '');
mkdirSync(folder, { recursive: true });
if (!process.argv[2] || readdirSync(folder).length) throw new Error('Name a new or empty folder.');

const vault = join(folder, 'vault'), token = randomBytes(32).toString('hex'), code = randomBytes(12).toString('hex');
cpSync(new URL('../docs/demo', import.meta.url).pathname, vault, { recursive: true });
execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '2', '-subj', '/CN=localhost',
	'-addext', 'subjectAltName=DNS:localhost', '-addext', 'extendedKeyUsage=serverAuth',
	'-keyout', join(folder, 'key.pem'), '-out', join(folder, 'cert.pem')], { stdio: 'ignore' });

// Nothing from this shell reaches the server, so it can't find a real vault.
const server = spawn(process.execPath, [join(checkout, 'build/index.js')], {
	cwd: folder, stdio: 'ignore',
	env: { HOME: folder, NODE_ENV: 'production', HOST: '127.0.0.1', PORT: String(port + 1), VAULT_PATH: vault,
		RESTAURANTEER_STATE_DIR: join(folder, 'state'), RESTAURANTEER_SYNC_TOKEN: token }
});
server.on('exit', () => process.exit(1));
for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => { server.removeAllListeners(); server.kill(); process.exit(0); });

// The app only connects over HTTPS.
createServer({ key: readFileSync(join(folder, 'key.pem')), cert: readFileSync(join(folder, 'cert.pem')) }, (incoming, reply) => {
	if (incoming.method === 'POST' && incoming.url === '/pair') {
		incoming.resume();
		return reply.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify({ token }));
	}
	incoming.pipe(request({ host: '127.0.0.1', port: port + 1, path: incoming.url, method: incoming.method, headers: incoming.headers }, (answer) => {
		reply.writeHead(answer.statusCode, answer.headers);
		answer.pipe(reply);
	}).on('error', () => reply.writeHead(502).end()));
}).listen(port, '127.0.0.1', () => {
	writeFileSync(join(folder, 'link.txt'), `nosh://pair?url=${encodeURIComponent(`https://localhost:${port}`)}&code=${code}`);
	console.log(`Demo server on https://localhost:${port}`);
});
