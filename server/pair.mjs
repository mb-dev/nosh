// Serves the pairing link: a page that opens Nosh on the phone, and the
// exchange of the link's code for the sync token. Listens on this Mac only;
// `tailscale serve` offers it to the tailnet. The token is only ever in the
// reply to the app, and nothing is logged.
import { createHash, timingSafeEqual } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { createRequire } from 'node:module';

const { PORT, PAIR_CODE_FILE, NOSH_CHECKOUT, RESTAURANTEER_SYNC_TOKEN: token } = process.env;
const QRCode = createRequire(`${NOSH_CHECKOUT}/package.json`)('qrcode');

const digest = (text) => createHash('sha256').update(text).digest();

/** Read each time, so a new link works at once and the old one stops. */
function isCurrent(code) {
	const current = readFileSync(PAIR_CODE_FILE, 'utf8').trim();
	return current !== '' && typeof code === 'string' && timingSafeEqual(digest(code), digest(current));
}

const page = (title, body) => `<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title}</title>
<style>
	:root { color-scheme: light dark; font: 17px/1.45 -apple-system, system-ui, sans-serif; }
	body { margin: 0; min-height: 100dvh; display: grid; place-content: center; justify-items: center; gap: 20px; padding: 24px; box-sizing: border-box; text-align: center; }
	h1 { font-size: 28px; margin: 0; }
	p { margin: 0; max-width: 22em; opacity: .75; }
	a { background: #c2410c; color: #fff; text-decoration: none; font-weight: 600; padding: 15px 44px; border-radius: 99px; }
	svg { width: 260px; border-radius: 12px; }
	.phone { display: contents; }
	.mac { display: none; }
	@media (pointer: fine) { .phone { display: none; } .mac { display: contents; } }
</style>
${body}
</html>`;

const connectPage = async (host, code) => {
	const app = `nosh://pair?url=${encodeURIComponent(`https://${host}`)}&code=${code}`;
	const qr = await QRCode.toString(`https://${host}/pair/${code}`, { type: 'svg', margin: 2 });
	return page('Connect Nosh', `<h1>Connect Nosh</h1>
<div class="phone"><p>Nosh connects to your Mac by itself once it opens.</p><a href="${app.replaceAll('&', '&amp;')}">Open Nosh</a></div>
<div class="mac"><p>Point your iPhone's camera at this code. Tailscale needs to be on.</p>${qr}</div>
<script>if (matchMedia('(pointer: coarse)').matches) location.href = ${JSON.stringify(app)};</script>`);
};

const replacedPage = page('Link replaced', `<h1>This link was replaced</h1>
<p>Use the newest pairing link. If Nosh is already connected, there is nothing to do.</p>`);

async function body(request) {
	let text = '';
	for await (const chunk of request) {
		text += chunk;
		if (text.length > 1000) return {};
	}
	try { return JSON.parse(text) ?? {}; } catch { return {}; }
}

async function answer(request) {
	const path = request.url.split('?')[0];
	if (request.method === 'POST' && path === '/pair') {
		const { code } = await body(request);
		return isCurrent(code) ? [200, 'application/json', JSON.stringify({ token })] : [403, 'application/json', '{"error":"code_replaced"}'];
	}
	const code = path.match(/^\/pair\/([0-9a-f]{24})$/)?.[1];
	const host = request.headers.host ?? '';
	if (!['GET', 'HEAD'].includes(request.method) || !code || !/^[a-z0-9.-]+(:\d+)?$/i.test(host)) return [404, 'text/plain', 'Not found'];
	return isCurrent(code) ? [200, 'text/html', await connectPage(host, code)] : [410, 'text/html', replacedPage];
}

createServer(async (request, response) => {
	const [status, type, text] = await answer(request).catch(() => [500, 'text/plain', 'Something went wrong']);
	response.writeHead(status, { 'Content-Type': `${type}; charset=utf-8`, 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' });
	response.end(request.method === 'HEAD' ? undefined : text);
}).listen(Number(PORT), '127.0.0.1');
