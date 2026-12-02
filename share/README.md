# Stowaway share server

Cloudflare Worker (plain ES modules, no runtime dependencies) for challenge links at
`https://hunt.highbough.org`. Implements `../SHARE_CONTRACT.md`. Storage: R2 bucket
`stowaway-shares` (binding `SHARES`), KV namespace (binding `LIMITS`, rate limiting).

## Endpoints

| Method and path | Purpose | Status codes |
|---|---|---|
| `POST /api/challenges` | create (multipart: `image` <= 2 MB, `teaser` <= 600 KB, `meta` <= 2 KB) | 201, 400, 413, 429 |
| `GET /api/challenges/<id>` | challenge for in-app play | 200, 404, 410 |
| `POST /api/challenges/<id>/results` | friend's result (max 100 kept) | 204, 400, 404, 410 |
| `GET /api/challenges/<id>/results` | owner reads results (`Authorization: Bearer <ownerToken>`) | 200, 401, 404 |
| `DELETE /api/challenges/<id>` | owner deletes | 204, 401, 404 |
| `POST /api/challenges/<id>/report` | report, hides the challenge at once | 204, 400, 404, 410 |
| `GET /c/<id>` | web player (14 languages, Smart App Banner, Open Graph) | 200, 404, 410 |
| `GET` damaged links: `/c/<id>` with text or punctuation stuck to it, share text in front of the link, `/photo/<id>` | redirect to `/c/<id>` | 302 |
| `GET /c/<id>/image.jpg`, `/c/<id>/teaser.jpg` | stored JPEGs | 200, 404, 410 |
| `GET /.well-known/apple-app-site-association` | Universal Links | 200 |
| `GET /`, `GET /privacy` | landing page, privacy policy | 200 |

Errors are JSON `{"error":"<code>"}`. Limits: 30 creates per IP per UTC day (KV key
`ip:<ip>:<yyyy-mm-dd>`, TTL 2 days); challenges expire 30 days after creation.
R2 keys: `c/<id>/image.jpg`, `c/<id>/teaser.jpg`, `c/<id>/meta.json` (includes the SHA-256
of the owner token, `reported`, `results`), `reports/<id>/<timestamp>.json`.
HTML responses carry a per-response nonce CSP (no external hosts), `nosniff` and
`Referrer-Policy: strict-origin-when-cross-origin`. Page language: `Accept-Language`, then the
challenge `lang`, then English.

Known limit: results and reports update `meta.json` read-modify-write, so two results
arriving in the same instant can lose one. Fine at this scale.

## Tests

```
cd share
node --test            # finds test/*.test.js (same as: npm test)
```

Note: on Node 25 passing the bare directory (`node --test test/`) fails to resolve; use the
commands above or `node --test test/*.test.js`.

## Deploy (once)

```
cd share
npm install                                  # wrangler (dev dependency)
npx wrangler login
npx wrangler r2 bucket create stowaway-shares
npx wrangler r2 bucket lifecycle add stowaway-shares expire-challenges c/ --expire-days 31
npx wrangler kv namespace create LIMITS      # copy the printed id into wrangler.toml (replace REPLACE_WITH_KV_ID)
npx wrangler deploy
```

The custom domain `hunt.highbough.org` is created by `routes` in `wrangler.toml`; the
`highbough.org` zone must be on the same Cloudflare account.
Check: `curl https://hunt.highbough.org/.well-known/apple-app-site-association`.
