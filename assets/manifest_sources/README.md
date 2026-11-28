# Manifest source scripts

The LuaTools, Ryuu, Hubcap and ManifestHub2 sources are adapted from Fluent-Steam-Lua under its zlib license. Sources use the asynchronous FlSteamLua host; previous synchronous scripts are not supported.

Each script declares an ID, display name and editable parameters in `// @` metadata. Place additional scripts in `%LOCALAPPDATA%\FlSteamLua\data\manifest-scripts` or import them from the source settings page. IDs must be unique.

```javascript
// @id my-source
// @name My source
// @version 2.0.0
// @param token type=password label="Access token" required=true

async function download(ctx) {
  const response = await ctx.http.get('https://example.org/' + ctx.params.appid, {
    headers: {Authorization: 'Bearer ' + ctx.params.token},
    responseType: 'base64'
  });
  return {
    filename: ctx.params.appid + '.zip',
    encoding: 'base64',
    content: response.base64,
    contentType: response.contentType
  };
}

async function test(ctx) {
  const response = await ctx.http.get('https://example.org/status');
  return {ok: response.ok, message: response.ok ? 'Connected' : 'Connection failed'};
}
```

- `ctx.params`: parsed source settings plus the requested numeric `appid` during downloads. Kernel request-code calls additionally provide numeric `depotid` and decimal-string `gid`; use the string unchanged to retain the complete uint64 value.
- `ctx.log(message)`: appends a task log, with configured secret values redacted by the host.
- `ctx.http.get(url, options)` and `ctx.http.post(url, options)`: return Promises. HTTP/HTTPS only; the host performs all network access.
- HTTP options: string `headers`, `responseType` (`text`, `json`, `base64`), `timeout` in seconds, `allowNonSuccess`, `maxBytes`; POST also accepts `body` and `contentType`.
- Responses contain `status`, `ok`, `contentType`, `headers`, `url`, and `text`, plus `data` for JSON or `base64` for binary responses.
- Downloads return `filename`, `content`, `encoding` (`text` or `base64`), and optional `contentType`; failures return `{error, errorKind, statusCode}`. Files must use `.lua`, `.bin`, `.manifest`, `.zip`, `.7z` or `.rar` names without directories.
- A source that resolves kernel manifest request codes declares `// @provides manifest` with `// @manifest-types codes` and may return `manifestRequestCodes: [{depotId, manifestId, requestCode}]`. This is the same content-source system used by the kernel local proxy; all IDs are decimal strings.
- Optional `test(ctx)` returns `{ok, message, errorKind?, statusCode?}`. A source without `test` is not reported as connection-tested.

QuickJS runs in a separate Dart isolate with a bounded JS heap and execution limit. Scripts receive no filesystem bridge. Source password fields are stored with current-user Windows DPAPI rather than in the public source settings JSON.

## Source authorization

Sources may implement both `async function authorization(ctx)` and
`async function authorize(ctx)`. The app then opens its shared authorization
form when the source is configured. Protocol URLs, verification rules and
source-specific messages belong to the script.

- `ctx.locale` supplies the app language; `ctx.now` is the invocation's Unix
  time in milliseconds.
- `ctx.session` is this source's persisted object, or `{}`. Returning a
  top-level `session` object replaces it; `session: null` clears it; omitting
  the field preserves it. The host stores sessions with Windows DPAPI,
  separately from source settings, and never passes them to other sources.
- `authorization(ctx)` returns `{authorized, expiresAt?}`. When
  `ctx.input.refresh` is false it must read local session state without
  making network requests. This path runs on app initialization.
- When `ctx.input.refresh` is true, `authorization(ctx)` also returns an HTTPS
  `link` for the QR code, optional ISO `publishedAt`, and optional localized
  `description`. Refresh may update the session.
- `authorize(ctx)` receives `ctx.input.code` and returns
  `{authorized, expiresAt?, session?}`. `expiresAt` is an ISO date-time string.
  Use the server's expiry. Errors use `{error, errorKind, statusCode?}` and
  are shown through the shared feedback system.
- `download` and `test` receive the same session and may clear it if the
  server revokes access. Signing out clears this source's session locally.
- Never log codes, tickets, or secrets. The host additionally redacts known
  session values from messages and logs.

`ctx.crypto` exposes asynchronous operations, with no source-specific keys:

| Operation | Argument | Result |
| --- | --- | --- |
| `randomHex` | Byte count, 1–64 | Lowercase hex |
| `sha256` | `{data, encoding}` | Lowercase hex |
| `hmacSha256` | `{keyHex, data, encoding}` | Lowercase hex |
| `verifyEd25519` | `{publicKeyHex, message, signatureBase64}` | Boolean |
| `encryptChaCha20Poly1305` | `{keyHex, nonceHex, dataBase64, aadBase64}` | Base64 ciphertext and appended 16-byte tag |
| `decryptChaCha20Poly1305` | Same fields, with ciphertext and tag in `dataBase64` | Base64 plaintext |

Hash input encoding is `utf8`, `hex`, or `base64`. Ed25519 messages are UTF-8.
ChaCha20-Poly1305 uses a 32-byte key and a 12-byte nonce. Scripts can use
`TextEncoder`, `TextDecoder`, `atob`, `btoa`, and `URL`; HTTP remains routed
through `ctx.http`.
