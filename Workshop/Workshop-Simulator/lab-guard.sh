# Set WORKSHOP_HOLD_FILE on a shared development machine to pause new runs.
if [[ -n "${WORKSHOP_HOLD_FILE:-}" && -e "$WORKSHOP_HOLD_FILE" ]]; then
  echo 'The Workshop lab is on hold.' >&2
  exit 75
fi
