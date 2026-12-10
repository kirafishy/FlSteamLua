# Steam client history catalogue

[中文](README.md)

`catalog.json` provides offline Build/snapshot candidates. Initial facts reference the SteamVault catalogue without its program code, translated notes or executables. See [upstream records](../../docs/UPSTREAMS.en.md) for provenance.

The application discovers versions through Valve manifests and the configured Wayback index, then parses and validates architecture, Build and package hashes after selection. Offline membership does not guarantee historical downloads, and mismatched manifests are not installed.

See [architecture](../../docs/ARCHITECTURE.en.md) for caching and installation.
