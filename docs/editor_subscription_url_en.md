# Dynamic URL scripts for key subscriptions

A dynamic URL script resolves current download addresses before each key-subscription update. It returns two HTTPS URLs: a depot-key table and an application access-token table. The app then downloads, validates and caches those tables.

This editor stores JavaScript inside the current key subscription. Its entrypoint is `download(ctx)`, but its result differs from a standalone JavaScript content source: return URLs here, rather than Lua, archives or `artifacts`.

## Minimal example

Suppose your address service returns this JSON:

```json
{
  "depotKeysUrl": "https://example.org/current/depotkeys.json",
  "tokenKeysUrl": "https://example.org/current/appaccesstokens.json"
}
```

Read that endpoint and return its addresses:

```javascript
async function download(ctx) {
  const response = await ctx.http.get("https://example.org/addresses.json", {
    responseType: "json",
    timeout: 30
  });
  const addresses = response.data;
  if (!addresses || typeof addresses.depotKeysUrl !== "string" ||
      typeof addresses.tokenKeysUrl !== "string") {
    throw new Error("The address service did not return both URLs");
  }
  return {
    depotKeysUrl: addresses.depotKeysUrl,
    tokenKeysUrl: addresses.tokenKeysUrl
  };
}
```

Replace the placeholder `example.org` with your actual endpoint. For a text address list, use `responseType: "text"`, parse `response.text` and return the same two fields. A whole page of text is not a download URL.

## Entrypoint and result

Declare `async function download(ctx)`. The app calls only that entrypoint; it does not call `test`, `authorization` or `authorize`. The script belongs to an existing subscription and needs no standalone-source metadata such as `@id`, `@provides` or `@param`.

| Result field | Requirement |
| --- | --- |
| `depotKeysUrl` | HTTPS URL string for the depot-key table |
| `tokenKeysUrl` | HTTPS URL string for the application access-token table |

Return a JSON-serializable object containing both fields. Download URLs must have a hostname, no embedded username or password, and no `#fragment`. Redirect targets are subject to the same rules.

The URLs must point to UTF-8 JSON files. Subsequent downloads do not inherit custom headers from your script's HTTP requests. The returned links must therefore be directly accessible by the host. Script cookies and Authorization headers are not automatically forwarded to those two downloads.

Report a failure with `throw new Error("Brief reason")`. This flow does not interpret the standalone-source `{error, errorKind}` result protocol; such an object fails because it lacks the required URL fields.

## Available context

| Field or API | Behavior in this dynamic-URL flow |
| --- | --- |
| `ctx.params` | Empty `{}`; no AppID, subscription name, previous URLs or user parameters |
| `ctx.http.get(url, options)` | Asynchronous GET through the host |
| `ctx.http.post(url, options)` | Asynchronous POST; put the body in `options.body` |
| `ctx.log(message)` | Writes to the update task log; omit keys, tokens and private URLs |
| `ctx.now` | Invocation time in Unix milliseconds |
| `ctx.locale` | This caller does not pass the app language; the runner defaults to `en` |
| `ctx.session`, `ctx.input` | Initially empty objects; this flow does not persist a returned session or supply authorization-form input |
| `ctx.crypto` | Shared asynchronous cryptographic helpers |

JavaScript `JSON`, `URL`, `TextEncoder`, `TextDecoder`, `atob` and `btoa` are available. Scripts have no Node.js filesystem or browser DOM. Each update runs the script again; do not rely on memory from a previous invocation.

## HTTP usage

The HTTP helper accepts `http` and `https`, while the final subscription download URLs must use `https`. Options include string-valued `headers`, `responseType`, `timeout` in seconds, `maxBytes` and `allowNonSuccess`. POST also accepts `body` and `contentType`.

The default response is text. `responseType: "json"` supplies parsed `response.data`; `"base64"` supplies binary `response.base64`. Common response fields include `status`, `ok`, `url`, `headers`, `contentType` and `text`.

Non-2xx responses throw by default. Set `allowNonSuccess: true` and inspect `response.ok` when handling status codes yourself. Requests default to 60 seconds and accept 1–300 seconds. Each script HTTP response is limited to 128 MiB.

`ctx.crypto` exposes `randomHex`, `sha256`, `hmacSha256`, `verifyEd25519`, `encryptChaCha20Poly1305` and `decryptChaCha20Poly1305`; all are asynchronous and require `await`. Ordinary URL resolution does not need cryptographic helpers.

## Downloaded data format

Both files are top-level JSON maps with string values. Do not wrap the entries in a `data` array or object.

| File | JSON property name | JSON value |
| --- | --- | --- |
| Depot-key table | Decimal DepotID string | That depot's 64-character hexadecimal key |
| Application-token table | Decimal AppID string | Prefer a decimal uint64 access-token string |

The shapes are `{"100010": "<64 hexadecimal characters for this depot>"}` and `{"100000": "<decimal access token for this app>"}`. Angle-bracket text denotes a type placeholder, not valid import data. Match keys by **DepotID** and access tokens by **AppID**. A DLC AppID is not generally its DepotID.

Downloaded values have surrounding whitespace removed, and depot keys are normalized to lowercase. Application tokens accept 1–20 decimal digits with an optional leading `+`, or exactly 16 or 64 hexadecimal characters. The resulting value must fit uint64 and is stored as a decimal string. Digit-only strings of 1–20 characters take decimal precedence; sources should use decimal tokens consistently to avoid ambiguity.

Individual entries with invalid IDs, value types, depot keys or token values are skipped and counted in the completion summary. Invalid JSON structure, properties that normalize to the same ID, or either table having no valid data still fail the update and preserve the previous cache. The summary compares each table with that source's last successful cache and shows totals, added IDs, removed IDs and changed values. The first update compares with empty tables. Each subscription data file has a 256 MiB download limit. Persisted local caches remain strictly validated; damaged entries are not silently skipped.

## Saving and execution

After saving the script editor, also save the containing subscription configuration. Saving records the text; URL resolution runs during manual updates or scheduled updates that are due. Reading an existing cache does not rerun the script.

If the dynamic script fails and the subscription already has both saved download URLs, the app attempts the update using those addresses and records this in the task log. Without a complete pair of saved URLs, it reports the error. Successful download and validation save the resolved URLs and update timestamp.

The runner defaults to a five-minute outer timeout, a 5000 ms QuickJS execution limit and a 256 MiB heap. Use `await ctx.http...` instead of synchronous waiting or endless loops. Logs should contain useful errors and HTTP status codes, without actual keys or tokens.
