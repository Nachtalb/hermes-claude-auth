#!/bin/sh
# Restore the hermes-claude-auth loader if `hermes update` wiped it from the
# venv's site-packages.
#
# The loader is the `.pth` shim + bootstrap module pair (see install.sh for why
# it is a .pth and not a sitecustomize.py).  Both live in the venv, which a
# `uv pip install` / venv rebuild recreates from scratch, so they are restored
# from canonical copies kept at $HERMES_ROOT/patches/ — outside any git repo,
# where neither `git stash` nor a venv rebuild can reach them.
#
# Used by two callers:
#   - the post-merge / post-checkout git hooks (via core.hooksPath), and
#   - the `restore-claude-auth-loader` Hermes cron watchdog (every 15m).
#
# Idempotent and never fatal.  Prints ONE line to stdout only when it actually
# restored something — the cron job runs with --no-agent, where empty stdout
# means "stay silent".

set -u

# ── Resolve the Hermes data root ─────────────────────────────────────────────
# HERMES_HOME may point at a *profile* dir (.../hermes/profiles/<name>); the
# patches live at the data root, two levels up.
if [ -n "${HERMES_HOME:-}" ]; then
  HERMES_ROOT="$HERMES_HOME"
  case "$(basename "$(dirname "$HERMES_HOME")")" in
    profiles) HERMES_ROOT="$(dirname "$(dirname "$HERMES_HOME")")" ;;
  esac
elif [ -n "${LOCALAPPDATA:-}" ]; then
  HERMES_ROOT="$LOCALAPPDATA/hermes"
else
  HERMES_ROOT="$HOME/.hermes"
fi

PATCHES_DIR="$HERMES_ROOT/patches"
AGENT_DIR="$HERMES_ROOT/hermes-agent"
LOG="$HERMES_ROOT/logs/restore_loader.log"

PTH_NAME="hermes_claude_auth.pth"
BOOTSTRAP_NAME="_hermes_claude_auth_bootstrap.py"

log() {
  mkdir -p "$(dirname "$LOG")" 2>/dev/null
  echo "[restore_loader] $(date '+%Y-%m-%dT%H:%M:%S%z') $*" >>"$LOG" 2>/dev/null
}

# ── Locate the venv Hermes actually runs from ────────────────────────────────
VENV_DIR=""
for cand in "${HERMES_VENV:-}" "$AGENT_DIR/venv" "$AGENT_DIR/.venv"; do
  [ -n "$cand" ] && [ -d "$cand" ] || continue
  VENV_DIR="$cand"
  break
done

if [ -z "$VENV_DIR" ]; then
  log "no hermes venv found under $AGENT_DIR — skipping"
  exit 0
fi

# ── Locate site-packages ─────────────────────────────────────────────────────
# Ask the interpreter first (authoritative across POSIX lib/pythonX.Y/ and
# Windows Lib/ layouts); fall back to a glob when the venv python is missing or
# broken mid-rebuild.
SITE_PACKAGES=""
for py in "$VENV_DIR/bin/python" "$VENV_DIR/bin/python3" "$VENV_DIR/Scripts/python.exe"; do
  [ -x "$py" ] || continue
  SITE_PACKAGES="$("$py" -c 'import site; p = site.getsitepackages() or [site.getusersitepackages()]; print(p[0])' 2>/dev/null)"
  [ -n "$SITE_PACKAGES" ] && [ -d "$SITE_PACKAGES" ] && break
  SITE_PACKAGES=""
done

if [ -z "$SITE_PACKAGES" ]; then
  for cand in "$VENV_DIR"/lib/python*/site-packages "$VENV_DIR"/Lib/site-packages; do
    [ -d "$cand" ] || continue
    SITE_PACKAGES="$cand"
    break
  done
fi

if [ -z "$SITE_PACKAGES" ]; then
  log "no site-packages found under $VENV_DIR — skipping"
  exit 0
fi

# ── Restore whichever half is missing or stale ───────────────────────────────
RESTORED=""
for name in "$PTH_NAME" "$BOOTSTRAP_NAME"; do
  src="$PATCHES_DIR/$name"
  dst="$SITE_PACKAGES/$name"

  if [ ! -f "$src" ]; then
    log "canonical $name not found at $src — run install.sh to (re)seed it"
    continue
  fi

  if [ -f "$dst" ] && cmp -s "$src" "$dst"; then
    continue
  fi

  if cp -f "$src" "$dst" 2>/dev/null; then
    chmod 644 "$dst" 2>/dev/null
    RESTORED="$RESTORED $name"
    log "restored $dst"
  else
    log "failed to copy $src -> $dst — ignored"
  fi
done

if [ -n "$RESTORED" ]; then
  # Stale bytecode for the bootstrap would shadow the file we just restored.
  find "$SITE_PACKAGES" -maxdepth 3 -name '_hermes_claude_auth_bootstrap*.pyc' -delete 2>/dev/null
  echo "[restore_loader] hermes-claude-auth loader restored ($(echo "$RESTORED" | sed 's/^ //')) into $SITE_PACKAGES — restart hermes-gateway to load it"
fi

exit 0
