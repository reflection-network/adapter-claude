# adapter-claude

Adapter that translates Reflection agent config into a Claude Code CLI backend with Telegram transport.

## What it does

adapter-claude wraps agent.nix to produce Docker images that run agents on the Claude Code CLI. It adds Telegram bot integration — the agent receives messages via long-polling and responds using `claude -p`. Sessions are persisted per chat, so the agent remembers conversation context.

## Usage

A capsule imports adapter-claude instead of agent-nix:

```nix
{
  inputs.adapter-claude.url = "github:reflection-network/adapter-claude";

  outputs = { self, adapter-claude }:
    adapter-claude.lib.mkAgent {
      agent = {
        name = "Ada";
        system-prompt = "You are Ada, a helpful assistant.";
      };
    };
}
```

Build and run:

```bash
nix build .#docker
docker load < result
docker run --rm \
  -e TELEGRAM_BOT_TOKEN=<token> \
  -p 8080:8080 \
  -v ~/.claude/.credentials.json:/home/agent/.claude/.credentials.json \
  ada:latest
```

The container exposes port 8080 — an nginx web server serving a static identity page at `/`. This comes from agent.nix; the adapter doesn't add any proxy rules (Telegram transport is outbound-only).

## Schema support

Which agent.nix fields this adapter uses:

| Field | Supported | Notes |
|-------|-----------|-------|
| `name` | Yes | Used as Docker image name and in shell greeting |
| `system-prompt` | Yes | Passed to `claude -p` as the system prompt |
| `provider` | No | Always uses Claude Code CLI |
| `model` | No | Uses whatever model Claude Code CLI defaults to |
| `transports.telegram.enable` | No | Telegram is always enabled |
| `transports.telegram.allowed-users` | No | All users can message the bot |
| `transports.telegram.mention-only` | No | Bot responds to all messages |

Fields marked "No" are silently ignored — they don't cause errors, they just have no effect.

## Configuration

| Variable | Source | Description |
|----------|--------|-------------|
| `TELEGRAM_BOT_TOKEN` | Runtime (`-e`) | Bot token from [@BotFather](https://t.me/BotFather) |
| `AGENT_SYSTEM_PROMPT` | Baked at build time | System prompt passed to `claude -p` |
| Claude credentials | Volume mount | `~/.claude/.credentials.json` mounted into container |

## Architecture

```
Capsule flake.nix
  └─ adapter-claude.lib.mkAgent { agent config }
       ├─ agent-nix.lib.mkAgent (validation + devShell + web)
       └─ Docker image
            ├─ claude-code, curl, jq, bash, coreutils, cacert
            ├─ nginx + static page (from agent.nix web output)
            ├─ entrypoint → starts nginx, sets PATH + AGENT_SYSTEM_PROMPT
            └─ telegram-transport.sh
                 ├─ Long-polls Telegram getUpdates API
                 ├─ Routes messages to claude -p
                 ├─ Manages per-chat sessions (UUID files in ~/sessions/)
                 └─ /new and /start commands reset session
```

The container runs as non-root (UID 1000). nginx runs as a background process started before the Telegram transport. Sessions survive across messages but not across container restarts. The system prompt is baked into the entrypoint at build time — the only runtime secret is `TELEGRAM_BOT_TOKEN`.

## Documentation

- [Adapters](https://docs.reflection.network/adapters) — the adapter pattern and how to use adapter-claude
- [Getting started](https://docs.reflection.network/getting-started) — create a capsule to use with this adapter
