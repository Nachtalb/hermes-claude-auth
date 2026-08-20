#!/bin/sh
# post-merge / post-checkout hook — re-install the hermes-claude-auth loader
# after every `hermes update` (which runs `git pull` + `uv pip install`).
#
# The loader (.pth shim + bootstrap module) lives in the venv's site-packages
# and is NOT part of the hermes-agent repo, so a plain `git pull` leaves it
# alone — but `uv pip install -e .` can recreate the venv and wipe it.
#
# Installed OUTSIDE the repo, at $HERMES_ROOT/git-hooks/, and wired up with
# `git config core.hooksPath`.  The default .git/hooks/ dir is inside the repo
# and gets *stashed* by the update's `git stash` step, so hooks placed there
# don't fire at the right time.
#
# Idempotent and never fatal: any failure is logged to stderr and ignored so it
# can never break the update itself.

set -u

# ── Resolve the Hermes data root ─────────────────────────────────────────────
# HERMES_HOME may point at a *profile* dir (.../hermes/profiles/<name>); the
# scripts and patches live at the data root, two levels up.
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

HOOK_NAME="$(basename "$0")"

# ── Layer 1a: restore the loader from the canonical copies ───────────────────
RESTORE="$HERMES_ROOT/scripts/restore_loader.sh"
if [ -f "$RESTORE" ]; then
  out="$(sh "$RESTORE" 2>&1)"
  [ -n "$out" ] && echo "[$HOOK_NAME] $out" >&2
else
  # No deployed restore script: fall back to a full re-install from a clone.
  # Checked in order; the first executable wins.  Set $HERMES_CLAUDE_AUTH_DIR
  # if your clone lives somewhere other than ~/hermes-claude-auth.
  for candidate in \
      "${HERMES_CLAUDE_AUTH_DIR:-}/install.sh" \
      "$HOME/hermes-claude-auth/install.sh" \
      "/tmp/hermes-claude-auth/install.sh"; do
    if [ -x "$candidate" ]; then
      echo "[$HOOK_NAME] $RESTORE missing — re-running $candidate" >&2
      "$candidate" --post-update >&2 2>&1 || \
        echo "[$HOOK_NAME] installer failed — ignored" >&2
      break
    fi
  done
fi

# ── Layer 1b: chain to the repo-local hook, if any ───────────────────────────
# Setting core.hooksPath makes git ignore .git/hooks/ entirely.  Other provider
# patches (e.g. the Google Antigravity plugin) install their recovery hook
# there, so run it too rather than silently disabling it.
LOCAL_HOOK="$(git rev-parse --git-path "hooks/$HOOK_NAME" 2>/dev/null)"
if [ -n "${LOCAL_HOOK:-}" ] && [ -x "$LOCAL_HOOK" ] && [ "$LOCAL_HOOK" != "$0" ]; then
  "$LOCAL_HOOK" "$@" >&2 2>&1 || \
    echo "[$HOOK_NAME] repo-local hook failed — ignored" >&2
fi

exit 0
