# adapter-claude

Adapter wrapping agent.nix for the Claude Code CLI backend. Adds Telegram transport via bash long-polling.

## Stack

Nix, bash, Claude Code CLI, Telegram Bot API.

## How it works

Imports agent-nix, calls base `mkAgent` for validation, then extends the Docker image with Claude Code CLI and a bash Telegram transport script.

Entrypoint: starts nginx (from agent.nix web output), sets `AGENT_SYSTEM_PROMPT`, runs `telegram-transport.sh`.

## Telegram transport

- Long-polls Telegram Bot API (30s timeout)
- Per-chat session management via UUID files in `~/sessions/`
- Uses `claude -p` with `--resume` for session continuity
- Commands: `/new` and `/start` reset sessions
- Markdown responses sent back via `sendMessage` API

## Required environment

- `TELEGRAM_BOT_TOKEN` — runtime, passed via env file
- Claude credentials — volume mount at `~/.claude/.credentials.json`

## Runtime deps in Docker

claude-code, curl, jq, coreutils, bash, ca-certificates, plus web packages from agent.nix.

## Schema support

Uses `name` and `system-prompt` from agent.nix config. Does not use `provider`, `model`, or telegram config fields (transport is hardcoded).
