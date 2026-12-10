# LAN game transfer

[中文](LAN_TRANSFER.md)

The independent Go `lan_transfer_engine.exe` owns discovery, TLS, manifests, chunks, staging and installation. Flutter handles device confirmation, target libraries and task presentation; game bytes do not pass through Dart.

## Workflow

1. Run matching protocol versions on both devices and enable receiving on the destination.
2. Select the game, devices and optional files on the sender; multiple destinations are supported.
3. Confirm the device and Steam library on the receiver. The engine verifies existing content and requests missing chunks.
4. Verified reception proceeds to installation, waiting for the user to close Steam, including its tray instance.
5. Installation writes game files, ACF, Lua and depot manifests, preserving Lua enabled state and files outside the plan.

Optional files are unselected by default and can include mods, configuration or saves inside the game directory. Review them before selecting. Leaving details does not stop transfer; TaskCenter can reopen it.

## Discovery and identity

UDP discovery uses `239.255.42.99:47821`, supporting broadcast and manual IP. TCP uses `47821`. The protocol identifier is `flsteamlua-lan/8`; both sides need the same version.

Devices generate ECDSA P-256 certificates, with TLS 1.3 mutual authentication and SHA-256 fingerprints. Unknown devices require confirmation; trust, target libraries and automatic acceptance can be remembered. Files and chunks reuse the established TLS connection.

## Engine and IPC

The engine is single-instance per data directory, starts on demand for transfer, starts with the application when receiving is enabled, and exits with the application. Dart uses line-delimited JSON-RPC over inherited stdin/stdout, responses carry `id`, events use `event/data`, and logs go to stderr.

Responses and `session.updated` carry increasing `revision` values; pages accept only newer session snapshots. Plans remain in the engine by `planId`; Dart receives classifications, sizes, counts and attachment summaries.

Main commands include `hello`, `configure`, `discovery.start/stop`, `peer.probe`, `plan.prepare/discard`, `send.start`, `send.batch.start`, `offer.accept/reject`, `session.pause/resume/cancel/list`, `batch.pause/resume/cancel`, `history.clear`, `trust.set`, `cache.stats/clear` and `shutdown`.

## Plans and verification

Plans prefer ACF `InstalledDepots`, then `MountedDepots`, using Lua pins only when depot installation metadata is absent. Preparation reads manifests and file metadata without hashing the whole game. Missing manifest-listed files fail; unlisted files are optional attachments.

Size-different files and selected attachments receive actual hashes and 4 MiB chunks during sending. Same-size official files initially use manifest hashes. On a mismatch, the receiver requests per-file rehashing; the sender drains in-flight acknowledgments, revises the plan and retransmits. Original depot manifests are not replaced by patch hashes.

Receivers read and verify local candidates before returning missing bitmaps; matching paths and sizes do not establish content equality. Pause/restart rechecks staging. Same-position chunks can be reused in place; relocated or cross-file chunks write to same-volume staging.

Frames have a 24-byte header containing `FLST`, version, type, flags, stream ID, length and CRC32C. Control messages use Protobuf, chunks use binary payloads. Chunks verify SHA-1; manifest attachments verify SHA-256. Initial offers contain game/count summaries only; complete plans and bitmaps follow acceptance.

Network/persistence boundaries validate paths, reserved names, ADS, chunk ranges and hashes. Junctions/symlinks below the target library are excluded from writing and cleanup. Encoding and original lengths validate before decompression; resulting lengths and hashes must match.

## Multiple devices and limits

`bundleId` identifies content, `batchId` a fixed device set, and `sessionId` one device. A batch shares its plan, while connections, bitmaps, pause and errors remain independent. Waiting, rejected or failed devices do not block others.

At most 4 accepted and scanned devices send concurrently; others queue. Each has at most 32 chunks and 16 MiB of original bytes in flight, with 64 MiB globally. A single chunk is at most 16 MiB minus 13 bytes. Capacity is acquired before preparation and returned on ACK or connection end.

Shared source-chunk cache is bounded to 64 MiB, merges matching reads/encodings and cannot evict active references. This bounds sending cache, not process memory. Reception uses bounded queues and reusable frame buffers instead of growing with game size.

Compression defaults off. When enabled, LZ4 is attempted for chunks of at least 4 KiB and used only with at least 5% savings. Compare total duration with actual networks and content. Network speed counts encoded chunk bytes; logical progress includes local reuse, and disk progress counts actual staging writes.

## Pause, installation and history

After chunks are received, verified and staged, the receiver confirms data completion and the sender releases its connection. Waiting for Steam, final verification and installation continue independently on the receiver. New games move the verified directory; existing games update planned files while preserving other mods/saves, then commit ACF, Lua and manifests.

Pause/disconnection retains `steamapps/.flsteamlua/incoming/<bundleId>/state.bits` and staging. Unfinished tasks recover paused after restart; the sender resumes, and the receiver rechecks and requests missing chunks only. File commit cannot be cancelled midway.

Batch continuation resumes paused devices only; failed/rejected devices can retry individually. Cancellation preserves ended results. History clearing removes ended task metadata while retaining games, staging and trusted devices. Active/paused tasks remain, and a batch must fully end. Staging cleanup requires ending its task and discards resume data.

See [LAN engine](../native/lan_transfer_engine/README.md) for native interfaces and builds, and [upstream records](UPSTREAMS.en.md) for licenses.
