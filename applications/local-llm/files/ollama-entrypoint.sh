#!/usr/bin/env bash
# Starts the Ollama server, then pulls any model listed in $OLLAMA_MODELS_FILE
# that isn't already installed. Creates /tmp/models-ready when done so the
# compose healthcheck only reports healthy once models are available.
set -uo pipefail

MODELS_FILE="${OLLAMA_MODELS_FILE:-/scripts/models.txt}"
READY_MARKER=/tmp/models-ready
rm -f "$READY_MARKER"

log() { echo "[ollama-init] $*"; }

# Start the server in the background and forward signals to it.
ollama serve &
SERVER_PID=$!
trap 'kill -TERM "$SERVER_PID" 2>/dev/null; wait "$SERVER_PID"; exit 0' SIGTERM SIGINT

log "Waiting for Ollama server..."
for _ in $(seq 1 60); do
  ollama list >/dev/null 2>&1 && break
  sleep 1
done
if ! ollama list >/dev/null 2>&1; then
  log "ERROR: Ollama server did not start within 60s"
  exit 1
fi

failed=0
if [[ -f "$MODELS_FILE" ]]; then
  while IFS= read -r line || [[ -n "$line" ]]; do
    model="$(echo "${line%%#*}" | xargs)"   # strip comments and whitespace
    [[ -z "$model" ]] && continue

    if ollama show "$model" >/dev/null 2>&1; then
      log "Model already installed: $model"
      continue
    fi

    log "Pulling model: $model (this can take a while on first run)"
    pulled=0
    for attempt in 1 2 3; do
      if ollama pull "$model"; then
        pulled=1
        break
      fi
      log "Pull failed for $model (attempt $attempt/3); retrying in $((attempt * 10))s"
      sleep $((attempt * 10))
    done
    if [[ $pulled -eq 1 ]]; then
      log "Installed: $model"
    else
      log "ERROR: could not pull $model"
      failed=1
    fi
  done < "$MODELS_FILE"
else
  log "No models file at $MODELS_FILE; skipping model install"
fi

if [[ $failed -eq 0 ]]; then
  touch "$READY_MARKER"
  log "All models ready."
else
  log "One or more models failed to install; container will stay unhealthy. Check the tags in models.txt."
fi

wait "$SERVER_PID"
