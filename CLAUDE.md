# Full Company

A macOS app for running lines in a play. See `README.md` for how it works.

It was called Scene Reader first. Keep `local.scenereader`, the `SceneReader` folders and
the `SceneReader` targets as they are: users' settings, voices and updates depend on them.

## Workflow

- Always merge finished changes into `main` and push. No pull request is needed
  unless asked for.

## Building and testing

- `sh build.sh` builds `Full Company.app` (macOS 14 or later).
- `Sources/SceneReaderCore` also builds on Linux, so test it with `swift test`.
  Set `KOKORO_DIR` to a folder installed by `setup-voices.sh` to include the
  test against the real voice model.
- `Sources/SceneReader` needs a Mac to compile.
