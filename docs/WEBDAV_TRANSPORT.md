# WebDAV Windows 认证

[English](WEBDAV_TRANSPORT.en.md)

WebDAV 支持 Basic、Auto、Digest、Bearer、None、NTLM 与 Negotiate。普通 HTTP 处理 Basic、Digest、Bearer 和无认证请求；NTLM/Negotiate 由 worker isolate 中的 Windows `winhttp.dll` FFI 处理。

## 账号与握手

NTLM/Negotiate 使用存储表单填写的用户名与密码，用户名可为 `DOMAIN\username` 或 `username@domain`。不自动发送当前 Windows 登录凭据。Auto 遇到 NTLM/Negotiate challenge 时交给 Windows transport；显式 Authorization 头保持优先。

首次请求禁用 WinHTTP 自动认证，包括 loopback/IP。收到 401 后读取真实 `WWW-Authenticate`，检查所选 scheme，创建带明确用户名和密码的新请求再执行握手。服务未提供选定 scheme 时返回 401，不改用其他认证。

重定向作为 HTTP 错误返回，凭据不转发到另一地址。Windows transport 错误包含原始数值错误码。

## TLS 与 HTTP

`allow_insecure_tls` 默认关闭，可在可信自建服务的配置中明确启用。它仅跳过该 provider 请求的服务器 CA、名称、有效期与用途检查，不修改 Windows 信任库。普通 HTTP 另需 `allow_insecure_http`。

服务端域认证、Kerberos 与网络配置影响实际连接，接口支持某种 scheme 不等于对应服务已经可用。

## 接口参考

- [WinHTTP 认证](https://learn.microsoft.com/en-us/windows/win32/winhttp/authentication-in-winhttp)
- [WinHttpSetCredentials](https://learn.microsoft.com/en-us/windows/win32/api/winhttp/nf-winhttp-winhttpsetcredentials)
- [WinHTTP option flags](https://learn.microsoft.com/en-us/windows/win32/winhttp/option-flags)

实现使用 Windows SDK 的 x64 WinHTTP ABI；不需要 .NET、额外认证 DLL 或全局证书配置。
