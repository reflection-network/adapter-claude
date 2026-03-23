#!/usr/bin/env bash
# Telegram transport for Claude Code adapter
#
# Long-polls Telegram Bot API, passes messages to claude -p
# with --resume for session continuity.
#
# /new or /start — resets the session
#
# Required env vars:
#   TELEGRAM_BOT_TOKEN — Telegram bot token
#   AGENT_SYSTEM_PROMPT — system prompt for Claude

set -euo pipefail

: "${TELEGRAM_BOT_TOKEN:?TELEGRAM_BOT_TOKEN is required}"
: "${AGENT_SYSTEM_PROMPT:?AGENT_SYSTEM_PROMPT is required}"

API="https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}"
SESSIONS_DIR="${HOME}/sessions"
OFFSET=0

mkdir -p "$SESSIONS_DIR"

log() {
  echo "[$(date -Iseconds)] $*" >&2
}

send_message() {
  local chat_id="$1"
  local text="$2"

  curl -s -X POST "${API}/sendMessage" \
    -H "Content-Type: application/json" \
    -d "$(jq -n --arg chat_id "$chat_id" --arg text "$text" \
      '{chat_id: $chat_id, text: $text, parse_mode: "Markdown"}')" \
    > /dev/null
}

get_session_id() {
  local chat_id="$1"
  local file="${SESSIONS_DIR}/${chat_id}"
  if [ -f "$file" ]; then
    cat "$file"
  fi
}

new_session() {
  local chat_id="$1"
  local uuid
  uuid=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || uuidgen 2>/dev/null || echo "$(date +%s)-${chat_id}")
  echo "$uuid" > "${SESSIONS_DIR}/${chat_id}"
  echo "$uuid"
}

reset_session() {
  local chat_id="$1"
  rm -f "${SESSIONS_DIR}/${chat_id}"
  log "Session reset for chat ${chat_id}"
}

process_message() {
  local chat_id="$1"
  local text="$2"
  local from="$3"

  if [ "$text" = "/new" ] || [ "$text" = "/start" ]; then
    reset_session "$chat_id"
    send_message "$chat_id" "Session reset. Let's start fresh!"
    return
  fi

  log "Message from ${from}: ${text}"

  local session_id
  session_id=$(get_session_id "$chat_id")

  local response
  if [ -n "$session_id" ]; then
    log "Resuming session ${session_id}"
    response=$(claude -p \
      --system-prompt "${AGENT_SYSTEM_PROMPT}" \
      --resume "$session_id" \
      "$text" 2>/dev/null) || {
      log "Claude error (resume), trying new session"
      session_id=""
    }
  fi

  if [ -z "$session_id" ]; then
    session_id=$(new_session "$chat_id")
    log "New session ${session_id}"
    response=$(claude -p \
      --system-prompt "${AGENT_SYSTEM_PROMPT}" \
      --session-id "$session_id" \
      "$text" 2>/dev/null) || {
      log "Claude error, sending fallback"
      send_message "$chat_id" "Sorry, I encountered an error processing your message."
      return
    }
  fi

  if [ -n "$response" ]; then
    send_message "$chat_id" "$response"
    log "Replied to ${from}"
  else
    send_message "$chat_id" "I received your message but couldn't generate a response."
    log "Empty response for ${from}"
  fi
}

log "Starting Telegram transport..."

# Verify bot token
BOT_INFO=$(curl -s "${API}/getMe")
BOT_NAME=$(echo "$BOT_INFO" | jq -r '.result.username // empty')

if [ -z "$BOT_NAME" ]; then
  log "ERROR: Invalid bot token"
  exit 1
fi

log "Bot: @${BOT_NAME}"

# Flush pending updates from before this boot (prevents duplicate responses)
FLUSH=$(curl -s "${API}/getUpdates?offset=-1")
LAST_ID=$(echo "$FLUSH" | jq -r '.result[-1].update_id // empty')
if [ -n "$LAST_ID" ]; then
  OFFSET=$((LAST_ID + 1))
  log "Flushed old updates, starting from offset ${OFFSET}"
fi

log "Waiting for messages..."

while true; do
  UPDATES=$(curl -s "${API}/getUpdates?offset=${OFFSET}&timeout=30")

  RESULTS=$(echo "$UPDATES" | jq -r '.result // []')
  COUNT=$(echo "$RESULTS" | jq 'length')

  for i in $(seq 0 $((COUNT - 1))); do
    UPDATE=$(echo "$RESULTS" | jq ".[$i]")
    UPDATE_ID=$(echo "$UPDATE" | jq '.update_id')
    OFFSET=$((UPDATE_ID + 1))

    TEXT=$(echo "$UPDATE" | jq -r '.message.text // empty')
    CHAT_ID=$(echo "$UPDATE" | jq -r '.message.chat.id // empty')
    FROM=$(echo "$UPDATE" | jq -r '.message.from.username // .message.from.first_name // "unknown"')

    if [ -n "$TEXT" ] && [ -n "$CHAT_ID" ]; then
      process_message "$CHAT_ID" "$TEXT" "$FROM"
    fi
  done
done
