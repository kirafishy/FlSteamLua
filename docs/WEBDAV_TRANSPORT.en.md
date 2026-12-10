# WebDAV Windows authentication

[中文](WEBDAV_TRANSPORT.md)

WebDAV supports Basic, Auto, Digest, Bearer, None, NTLM and Negotiate. Portable HTTP handles Basic, Digest, Bearer and unauthenticated requests; NTLM/Negotiate use Windows `winhttp.dll` FFI in a worker isolate.

## Accounts and handshakes

NTLM/Negotiate use the username/password entered in the storage form, such as `DOMAIN\username` or `username@domain`. Ambient Windows credentials are not sent automatically. Auto hands NTLM/Negotiate challenges to Windows transport, while explicit Authorization headers retain priority.

Initial requests disable WinHTTP automatic authentication, including loopback/IP. After 401, the provider reads actual `WWW-Authenticate`, verifies the selected scheme, creates a request with explicit credentials, then performs the handshake. A server without that scheme returns 401 instead of switching authentication.

Redirects return HTTP errors without forwarding credentials elsewhere. Windows transport failures include their original numeric error code.

## TLS and HTTP

`allow_insecure_tls` defaults off and can be explicitly enabled for a trusted self-hosted service. It skips server CA, name, validity and usage checks for that provider's requests only, without modifying Windows trust stores. Plain HTTP separately requires `allow_insecure_http`.

Server domain authentication, Kerberos and network configuration affect actual connectivity; supporting a scheme does not establish that a configured service is usable.

## API references

- [Authentication in WinHTTP](https://learn.microsoft.com/en-us/windows/win32/winhttp/authentication-in-winhttp)
- [WinHttpSetCredentials](https://learn.microsoft.com/en-us/windows/win32/api/winhttp/nf-winhttp-winhttpsetcredentials)
- [WinHTTP option flags](https://learn.microsoft.com/en-us/windows/win32/winhttp/option-flags)

The implementation uses the Windows SDK x64 WinHTTP ABI, without .NET, additional authentication DLLs or global certificate configuration.
