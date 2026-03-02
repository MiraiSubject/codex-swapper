# CodexSwapMenubar

A macOS menubar app for switching Codex between two account snapshots: `Personal` and `Work`.

When you switch profiles, the app can restart `Codex.app` automatically so the new account is applied.

## What it switches
The app snapshots and restores files in `~/.codex`:

- `auth.json` (required)
- `.codex-global-state.json` (optional but included)

The snapshots are stored in:

- `~/Library/Application Support/CodexSwapMenubar/profiles/personal/`
- `~/Library/Application Support/CodexSwapMenubar/profiles/work/`

## First-time setup

1. Sign into Codex with your personal account.
2. Open `CodexSwapMenubar` and hit the Download button on the `Personal` entry.

Repeat these steps for your work account, and done. You can switch on demand now between accounts.

## Build and run

1. open CodexSwapMenubar.xcodeproj in Xcode
2. Set your own team in the configuration
3. Build and run using the play button
