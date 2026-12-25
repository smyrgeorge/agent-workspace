#!/usr/bin/env bash
# The README's and the docs' screenshots, made again: each scene played in a
# GUI Emacs of its own (emacs -Q, its own temp folders and HOME: your Emacs,
# your settings and your home folder aren't read or touched), captured with
# macOS's screencapture into docs/images/. See scripts/media/media.el for the
# scenes.
#
#   scripts/media.sh                    every scene
#   scripts/media.sh app branches       those named (app, issues, stage, pulse,
#                                       monitors, activity, branches, flow)
#
# Needs macOS (screencapture), git, bd, and the dependencies in .deps/ (make
# deps; make media-deps adds doom-themes, the screenshots' theme). The
# terminal running it needs the Screen Recording permission (System Settings
# > Privacy & Security > Screen & System Audio Recording); macOS asks for it
# the first time.
#
# EMACS_GUI (default: /Applications/Emacs.app's, else emacs) runs it;
# MEDIA_OUT (default: docs/images/) gets the images.

set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=${MEDIA_OUT:-$ROOT/docs/images}
DEPS=${DEPS_DIR:-$ROOT/.deps}
if [ -z "${EMACS_GUI:-}" ]; then
  EMACS_GUI=/Applications/Emacs.app/Contents/MacOS/Emacs
  [ -x "$EMACS_GUI" ] || EMACS_GUI=emacs
fi

case "${1:-}" in
  -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
esac
[ "$(uname)" = Darwin ] || { echo "media.sh: macOS only (screencapture)" >&2; exit 2; }
[ -d "$DEPS/agent-shell" ] || { echo "media.sh: no dependencies in $DEPS: make deps" >&2; exit 2; }

load_path=(-L "$ROOT")
for dep in "$DEPS"/*/; do load_path+=(-L "${dep%/}"); done

# In /tmp, not $TMPDIR: the scenes' folders show in their screenshots, and
# macOS's $TMPDIR is a folder of your own (/var/folders/...). Its Emacs's
# TMPDIR there too: its server's socket its own, not your Emacs's.
tmp=$(mktemp -d /tmp/agent-workspace-media.XXXXXXXXXX)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$OUT" "$tmp/tmp"

# Its Emacs, and all it runs (git, bd, the stand-in agents), with none of
# your environment but PATH and the locale: no BEADS_DIR, no EMACS_SOCKET_NAME
# or XDG_RUNTIME_DIR (its server, not yours), nothing of an agent's session
# when an agent runs it. HOME a temp folder: Dolt's identity (bd's database
# records it), bd's and git's settings, agent-shell's cache, nothing of
# yours read or written. bd's usage metrics off there: nothing sent.
home="$tmp/home"
mkdir -p "$home/.config/bd"
printf 'metrics:\n    disabled: true\n    notice_shown: true\n' >"$home/.config/bd/config.yaml"

# load-prefer-newer: a dependency linked to a working copy may hold .elc files
# older than its source, whose old code the screenshots would show.
#
# -ApplePersistenceIgnoreState YES: no window restored, so no macOS dialog
# asking to reopen them after an Emacs crashed (the scenes would wait for a
# click). AppKit reads it from the arguments; Emacs doesn't know it, so it
# comes after -f media-run, which quits before Emacs reads it.
status=0
env -i PATH="$PATH" LANG="${LANG:-en_US.UTF-8}" HOME="$home" USER=alex LOGNAME=alex \
  MEDIA_SCENES="$*" MEDIA_OUT="$OUT/" MEDIA_TMP="$tmp" TMPDIR="$tmp/tmp" \
  "$EMACS_GUI" -Q --init-directory="$home/.emacs.d" "${load_path[@]}" \
  --eval '(setq load-prefer-newer t)' -l "$ROOT/scripts/media/media.el" -f media-run \
  -ApplePersistenceIgnoreState YES >"$tmp/log" 2>&1 || status=$?
grep '^media: ' "$tmp/log" | sed 's/^media: /  /' || true
if [ "$status" -ne 0 ]; then
  echo "media.sh: Emacs failed (exit $status); its log:" >&2
  grep -v '^media: ' "$tmp/log" | tail -20 >&2
  exit 1
fi
