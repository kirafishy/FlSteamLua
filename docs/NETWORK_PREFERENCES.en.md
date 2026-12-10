# Network and download sources

[中文](NETWORK_PREFERENCES.md)

Name/cover scraping, public GitHub downloads and application updates are configured independently in application `settings.json`, without changing Steam login or cloud credentials.

## Names and images

`coverCdn` defaults to Xiaoheihe. Steam Store and Xiaoheihe support names and images; original URLs and Akamai/Cloudflare image nodes provide images only, with names handled according to source capability. Automatic mode follows image probing. Xiaoheihe prefers `name`/`name_en` matching the interface language.

Fetching game names/covers saves successful results to the library and retains previous data on failure. Details obtain descriptions, prices and DLC from Steam without replacing scraped names/images. `NetworkCoverImage` applies the selected image source with original-image fallback; search results do not wait for extra image resolution.

Source lists do not guarantee ongoing availability. Settings speed tests check name fields, images, latency and errors on the current network.

## Public GitHub downloads

`githubMirror` defaults to direct access, with `gh-proxy.com`, `ghfast.top` and `gh-proxy.org` available. Only anonymous HTTPS GET/HEAD requests for GitHub release and raw files can use mirrors, falling back to the original public URL on failure.

Queries, user information, Authorization, Cookie, unknown custom headers, nonstandard ports, POST and GitHub API requests remain direct. Mirrors do not handle Steam, business APIs or cloud credentials. The default application client and script HTTP host honor the setting; explicitly injected specialized clients retain their own policy.

## Application and kernel updates

Settings → About FlSteamLua → Update source selects Gitee or GitHub, defaulting to Gitee. Repositories are fixed to `LoyDgIk/FlSteamLua` and `loydgik001/FlSteamLua`; switching refreshes update results. Kernel and CloudRedirect sources have their own settings.

Gitee API, attachments and raw URLs remain original, bypass GitHub mirrors and do not silently switch platforms. Installing an application update requires SHA-256 metadata or a matching checksum attachment, even if the release API omits file size.
