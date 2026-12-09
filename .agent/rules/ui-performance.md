# UI Performance

Read this for a measured or reported slow page, animation, menu, list, idle load, raster cost, or isolate decision. It is not an additional benchmark requirement for every UI edit.

## Investigate the affected moment

1. Name the operation: first page arrival, push/pop, sheet motion, scrolling, searching, one changed row, tab switching, or idle behavior.
2. Use realistic data at the largest relevant scale for this application: games, covers, sources, logs, saves, or transfer sessions. Record that scale so the comparison can be repeated.
3. Count before timing. Check builds, repaints, state recomputations, filesystem/database queries, image decodes, glass captures, or render passes. Work that grows with all data when one item changes identifies a cause.
4. Fix the measured cause using the existing source capability: update scope, lazy rows, decode size, repeated computation, algorithm, or capture boundary. Avoid changing visual behavior merely to improve a synthetic number.
5. Compare the same scenario on the baseline and the change. Keep the measurement isolated from the user's data and from concurrent source edits; never overwrite a dirty checkout with `git show` to make a baseline.
6. Keep a focused behavior/count regression check when it protects an actual invariant. Do not pin a machine-dependent timing in a test. Leave out changes whose apparent benefit is within measurement noise.

## UI work and ownership

- `build`, layout, paint, per-frame callbacks, and a frequently updated listener do not scan an entire catalogue or synchronously parse large files.
- Prefer fixing data access, algorithms, batching, and rebuild scope before moving work to an isolate. Use an isolate for measured CPU work that would otherwise block the UI, not for every asynchronous I/O operation.
- Keep worker input and output typed at its interface, with validation at the system boundary. Do not introduce a second cache, duplicate model, speculative fallback, or permanent task framework for a one-off optimization.
- Page requests start on mount; recurring updates can use the shared route-motion hold. Use Prism's actual capabilities rather than introducing an alternate motion coordinator.
- Honor the existing desktop visibility/background-idle owner. Losing focus does not mean the window is hidden. Dispose or suspend resources according to ownership without changing unrelated foreground behavior.
- Preserve reduced motion, keyboard focus, list position, loading/error semantics, and actual functionality while optimizing.

## Evidence and limits

- Test-host/JIT counts can establish update scope. GPU work, glass sampling, render backend differences, and frame-budget claims require the relevant Windows profile/release observation.
- Sample animation intermediate frames. Use fixed pumps for persistent animations; `pumpAndSettle` cannot settle a running spinner.
- Store probes, fixtures, traces, and recordings under repository-relative `.temp/<task>/`. Use the existing visual runner for screenshots and restore the production Release afterward.
- Report baseline and changed counts/times with the same data, build mode, device, and rendering backend. State what was measured and what remains unverified.
- Do not import FlClash's phone-specific data counts or a universal 120 Hz/8 ms target as this Windows application's measured result.
