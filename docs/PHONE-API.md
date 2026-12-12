# Phone API

What the phone app asks of the Kairos desktop. The desktop side is being built on a branch of the Kairos repo; this file is the contract both sides build to. If one side has to differ, say so in the report and change this file in the same change.

All paths are on the person's own desktop, over HTTPS. JSON in and out. Times are ISO 8601 in UTC.

## Pairing

A phone is paired once, with a code shown in the desktop app (Settings, Remote access, "Pair the iPhone app").

### `POST /api/phone/pair/start`

Signed-in desktop session only. Makes a code.

```json
{ "code": "482913", "expires_at": "2026-11-12T08:10:00Z", "address": "https://example-host:8422",
  "addresses": [ { "kind": "cloudflare", "url": "https://example.kairos-agents.com" } ], "identity": { "install": "<64 hex>", "public_key": "<base64url>" } }
```

- Six digits, valid 10 minutes, works once. Starting a new code cancels the old one for that account.
- `address` is the desktop's current Tailscale address, or `null` when it is off. Older apps use only this.
- `addresses` and `identity`: see "The address list".

### `POST /api/phone/pair/claim`

No session. The phone sends the code.

```json
{ "code": "482913", "device_name": "iPhone", "device_model": "iPhone17,1", "app_version": "0.1.0" }
```

Answers `200`:

```json
{
  "token": "kph_...",
  "device_id": "d_3f9c...",
  "account": { "username": "alex", "is_admin": true, "color": "teal" },
  "server": { "name": "Kairos", "version": "2.3.0" },
  "addresses": [ { "kind": "cloudflare", "url": "https://example.kairos-agents.com" } ],
  "identity": { "install": "<64 hex>", "public_key": "<base64url>" }
}
```

- `token` is shown once. The desktop keeps only a hash. The phone keeps it in the Keychain.
- Wrong or expired code: `400 {"detail": "That code is not right or has expired."}`.
- Too many tries (5 wrong codes from one address in 10 minutes, or 5 wrong tries against one code): `429 {"detail": "Too many tries. Make a new code on your desktop."}`, and the code is cancelled.

## Signing requests

Every later request carries `Authorization: Bearer kph_...`. The desktop treats it as that account, with the same rights as that account's browser session, on every `/api` route and on the live event stream. A revoked or unknown token gets `401`.

### `GET /api/phone/session`

Who am I, and is the token still good.

```json
{ "account": { "username": "alex", "is_admin": true, "color": "teal" }, "device_id": "d_3f9c...", "server": { "name": "Kairos", "version": "2.3.0" },
  "addresses": [ { "kind": "cloudflare", "url": "https://example.kairos-agents.com" }, { "kind": "tailscale", "url": "https://example-host:8422" } ],
  "identity": { "install": "<64 hex>", "public_key": "<base64url>" } }
```

### The address list

`addresses` (in `pair/start`, `pair/claim` and `session`) is every way to reach the desktop that is up now, best first. The app reads it on
every connect, keeps it, and tries it in order; when it is offline it uses the saved list. Missing from an older desktop.

- `kind` is `home`, `cloudflare` or `tailscale`; `url` is an https origin with no path. `home` (the same-network shortcut, a later unit)
  will also carry `fingerprint`; the app ignores `home` and any kind it does not know until then.
- The app keeps only https. A `cloudflare` entry only for `<name>.kairos-agents.com` on port 443. A `tailscale` entry only when the app
  already holds that address, or the list came through its own signed-in `session`, or it is the address the code was claimed at.
- `identity` is the desktop's install key: `install` is the SHA-256 of its Ed25519 public key (hex), `public_key` the key (base64url).
  The app keeps `install` from the pairing answer (after the claimed address signs a fresh question with that key) or, for an older
  pairing, from the first `session` over the address it already used. Before it sends the token to any address it has not used before, it asks
  `GET /api/phone/identity?nonce=<16 to 64 letters, digits, - or _>` there with no token. The answer is `{install, public_key, signature}`: the
  app checks that `install` is the saved one, that the key hashes to it, and that `signature` (base64url, Ed25519) is over the text
  `kairos-identity-v1:` plus the nonce. A different answer, or none, and the token is not sent there.
- A pairing keeps its first address as its name (`PairedDesktop.address`); the list says where to connect. An older pairing is read as a list of that one address, so it never needs pairing again.

### `GET /api/phone/devices`

The account's paired phones.

```json
{ "devices": [ { "id": "d_3f9c...", "name": "iPhone", "model": "iPhone17,1", "created_at": "...", "last_seen_at": "...", "current": true } ] }
```

### `DELETE /api/phone/devices/{id}`

Unpair a phone. `204`. Its token stops working at once, and its live streams close.

## Home at a glance

### `GET /api/phone/home`

One small read for the top of Home and for widgets.

```json
{
  "usage": [ { "provider": "Claude", "percent": 64, "resets_at": "..." } ],
  "next_event": { "title": "Report due", "starts_at": "...", "all_day": false },
  "needs_you": 2,
  "running": 1
}
```

`usage` may be empty, `next_event` may be `null`.

## Custom tabs

### `GET /api/phone/tabs`

Returns the approved, enabled tabs mounted for this account as an array.

```json
[
  {
    "slug": "crm", "name": "CRM", "icon_svg": "<svg>…</svg>",
    "kind": "prebuilt", "has_view": true, "style": "shared",
    "routes": [{ "path": "/api/tab-crm/tasks/{task_id}", "method": "GET" }]
  }
]
```

`kind` is `user` or `prebuilt`. `style` is `shared` or `own`. Each route grants one method and path template.
Ordinary parameters match within one segment. A `{name:path}` converter can span segments. The desktop omits
method and path pairs that overlap core or other tabs' routes.

### `GET /api/phone/tabs/{slug}/page?look=night|light`

Returns the desktop's HTML, with its stylesheets and a host module that imports the tab's view. The phone serves
it under `kairostab://tab` and keeps the phone token in its native client.

| Status | Desktop detail |
|---|---|
| 404 | This tab is not available in this account. |
| 404 | This tab has no screen of its own. |
| 409 | This tab is off. |
| 409 | This tab needs your approval on the desktop. |
| 409 | This tab was removed or changed. Restart Kairos to load the current version. |
| 409 | This tab cannot run right now. Check it on your desktop. |

The phone allows the selected page, reads under `/static/`, the selected tab's `view.js` and `view.css` (or
`/custom-views/{slug}.js`), its advertised method and path pairs, and the shared session chat calls in
`TabWebPolicy.chatRoutes`. It supplies `X-Kairos-Phone-Tab: {slug}` on advertised tab-owned API calls. The
desktop checks that scope against the current mounted route and approval. The phone rebuilds each request with the
native token and follows redirects only after validating the desktop origin, destination and resulting method.
`303` switches to GET except for HEAD, `307` and `308` preserve the method, and `301` and `302` are accepted for
GET and HEAD. Local refusals return 403 with “This tab asked for something the phone does not allow.”

For **Turn off**, an admin's phone sends `{"enabled":false}` to `POST /api/system/custom-tabs/{slug}/enabled`
for a user tab or `POST /api/system/tab-templates/{slug}` for a prebuilt tab.

## Push

### `POST /api/phone/push/register`

```json
{ "apns_token": "hex", "voip_token": "hex or null", "environment": "sandbox", "locale": "en-US", "detail": "generic" }
```

`204`. One registration per device; sending again replaces it. `DELETE /api/phone/push/register` removes it.
`detail` is optional: the phone's notice level, `generic` or `hideTitles`. The phone sends the registration again
when the person changes it. With `hideTitles` the desktop leaves the chat's title out of every push; a missing or
unknown value (an older phone) counts as `generic`.

### `POST /api/phone/push/activity`

A Live Activity's own push token, so the desktop can update it while the app is closed.

```json
{ "activity_id": "run_abc", "kind": "chat_run", "push_token": "hex" }
```

`204`. The desktop sends pushes through the Kairos relay (`relay/` in this repo); it never holds the Apple key.

What each push must carry for the phone to act on it (notification kinds and their fields, the ring payload, Live Activity content) is written in `docs/coverage/native.md` under the push payload contract. The relay's own routes and signing are in `relay/README.md`.

## Rings

### `GET /api/rings/{ring_id}`

The state of one ring, so the phone can end a call screen for a ring that was answered elsewhere or ran out.

```json
{ "id": "...", "agent_id": "...", "bot_name": "Kip", "status": "ringing", "seconds_left": 41 }
```

`status` is one of `ringing`, `answered`, `declined`, `expired`.

## Everything else

Chats, bots, the inbox, approvals, files and settings use the desktop's existing routes unchanged (for example `/api/sessions`, `/api/chat/live`, `/api/chat/live/events`, `/api/agents`, `/api/bot-chat/...`, `/api/bot-attention/...`, `/api/permissions/...`). The app reads their shapes from the desktop's source.

## What a phone token is refused

A phone token is the account, with the same rights as its browser session, except on the routes the desktop keeps for itself. These answer a phone token with a refusal before the route runs:

- starting a pairing, the push relay, every `/api/auth/*` route except `status`, `/api/remote*`, `/api/system/backup*` and `/api/system/wipe*`;
- saved Browse passwords: `/api/browse/passwords*`;
- the Forge terminal: `/api/forge/sessions/{id}/terminals*`. `PUT /api/forge/terminal/settings` refuses `enabled: true` from a phone; a phone may still read the switch and turn it off.

Routes that answer only the desktop's own machine (loopback) never answer a phone either. On top of this the app itself holds back: it sends no key, password, token, sign-in or other change that widens access, and it acts on the real computer only where the screen says so.
