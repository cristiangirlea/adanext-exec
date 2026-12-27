# Changelog

All notable changes to this project are documented in this file. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- cli: read-only audit scan counts recurring inline Python shapes and reports only fingerprints and counts, without executing the commands (#107)

## [0.1.0] - 2026-11-26

### Changed

- bootstrap: the repository, its AI setup, CI on hosted runners and the design (#3)
- broker: run one command and kill its whole tree (M1a) (#27)
- tree: kill what leaves the group on Unix, and the command with its caller on Linux (M1b) (#28)
- broker: cap a command's output, head and tail kept (M1c) (#30)
- tree: bound a tree's start time before the command starts (#31) (#32)
- tree: on macOS, count an exiting process as gone (#33) (#34)
- broker: write one audit line per command, secrets redacted (M1d) (#35)
- guard: move harness's command guard here with its tests (#39)
- policy: rules, decisions, and Run keeping to them (#40)
- policy: an ask callback for callers that can ask a person (#41)
- cli: adanext-exec run, with distinct exit codes (#45)
- cli: adanext-exec check --json and the JSON protocol v1 (#46)
- daemon: the daemon's messages in the JSON protocol (#48)
- daemon: adanext-exec serve and heavy-command slots as leases (#49)
- daemon: classify heavy commands, share slots fairly per client, bound their parallelism (#53)
- memory: a memory ceiling, and Windows' hard ceiling through the Job Object (#54)
- memory: the memory watchdog on Linux and macOS (#55)
- Claude code: the hook as a subcommand, judging and rewriting Bash and PowerShell (M6a) (#58)
- Claude code: apply the user's permission rules to the original, and name the hook's build (M6b) (#59)
- memory: a hard ceiling on Linux through a delegated cgroup v2 (M5c) (#60)
- broker: take the memory test helper's memory in steps (#61) (#62)
- hooks: read the push guard input by its place in the JSON (#64)
- hooks: keep a tab inside quotes in the push guard (#65)
- hooks: join sh line continuations in the push guard parser (#66)
- hook: carry a call's timeout into the rewrite (#68)
- shape: move harness's output summarizer with its tests (#72)
- broker: shape a large output and keep its original in the caller's directory (#73)
- originals: retry a lock open that macOS reports missing during a concurrent create (#79)

[Unreleased]: https://github.com/cristiangirlea/adanext-exec/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/cristiangirlea/adanext-exec/releases/tag/v0.1.0
