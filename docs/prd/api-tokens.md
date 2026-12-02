# Personal API tokens

Tracked as T303.

## Why

A script or desktop widget that reads your GleamDrill account used to need a
login session copied out of the browser (`localStorage['gleamDrill.token']`).
That token expires after 30 idle days, can't be revoked without signing out,
and can do everything you can, including replacing the account from an
archive. The first user is the chief plugin's habit meter in the Omarchy bar,
which reads `/api/state` and `/api/stats`.

## What

- **Where tokens live.** You create tokens at **Settings → API tokens**, giving
  each one a name and a scope. The secret is shown once, with a Copy button.
  The list shows each token's scope, the day it was made and the day it was
  last used, with a Revoke button.
- **Format.** A token is `gdt_` followed by 32 random bytes in base64url. It
  is sent as `Authorization: Bearer <token>`. The server stores only its
  SHA-256 (`api_tokens.token_hash`), the same way it stores sessions.
- **Scopes.** These are enforced in one place, `web.require_user`, through
  `auth.token_allows`:
  - `read`: GET requests only (HEAD becomes GET before the check).
  - `write`: every method.
  - Any token: refused on `/api/restore`, `/api/import`, `/api/tokens` and
    `/api/auth/*`, with 403 `token_scope`.
- **Managing tokens.** `GET` / `POST` / `DELETE ?id=` on `/api/tokens` need a
  signed-in session (`web.require_session`), so a leaked token cannot mint
  another or revoke its owner's.
- **Revoking.** Revoking deletes the row, and the token gets 401 at once.
  Tokens do not expire.

## Not in scope

- omengram reading cards over HTTP. Its own PRD reserves `gleamdrill:` deck
  ids for that.
- The terminal app moving from a login session to a token.

## Tests

- `server/test/server_test.gleam`: the method × path × scope table.
- `server/test/smoke.sh`, "personal API tokens": create, both scopes, refused
  routes, revoke, and isolation between accounts.
- `wire/test/wire_test.gleam`: round trips, and an unknown scope is refused.
- `test/fixtures/tokens.json` with `api_tokens_decode_test`, and the settings
  snapshot.
