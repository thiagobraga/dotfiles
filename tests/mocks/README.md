# Test mocks

Fake external commands used by the mocked integration suite
(`tests/integration/run.sh`).

How it works:

- `bin/` is prepended to `PATH` before `chezmoi apply` runs, so the rendered
  setup scripts call these fakes instead of real apt/docker/desktop tools.
- Each mock logs `tool args...` to `$MOCK_LOG`. Assertions grep that log.
- `sudo` is **real** (the container grants passwordless sudo), because the
  suite wants real side effects for local system operations (writing
  `/etc/sudoers.d/tester`, `chsh`, `locale-gen`, `tee`).
- The container's `/etc/sudoers.d/00-test-path` disables `secure_path` and
  keeps `PATH`, so even `sudo apt-get ...` resolves to the mocks here.
- `wget` emulates file creation (`-O <path>`, or the URL basename in cwd) so
  download-then-use script flows keep working.

`bin-second-run/` is prepended for the second (idempotency) apply only:
tools that a first run would have installed (`cargo`, `uv`) become
"present" so the scripts take their update branches.

Adding a mock:

1. Create `bin/<tool>` (executable, `#!/usr/bin/env bash`).
2. Log with `>> "${MOCK_LOG:-/tmp/mock-fallback.log}"`.
3. Keep it deterministic: no network, no real effects.
