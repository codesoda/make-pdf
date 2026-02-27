#!/usr/bin/env bash
set -euo pipefail

# make-pdf: convert markdown or plain text to PDF using pandoc + tectonic
# deps: bash, pandoc, tectonic

FONT_FAMILY="${FONT_FAMILY:-sans}"   # sans | serif
FONT_SIZE="${FONT_SIZE:-11pt}"       # e.g. 10pt, 11pt, 12pt
MARGIN="${MARGIN:-1in}"              # e.g. 0.75in, 1in, 1.5in
KEEP_DIR="${KEEP_DIR:-0}"            # set to 1 to keep temp dir even on success
MAX_LINES="${MAX_LINES:-40}"         # limit printed error lines

TMPDIR_ROOT="${TMPDIR_ROOT:-/tmp}"
OUTDIR="$(mktemp -d "${TMPDIR_ROOT%/}/make-pdf.XXXXXX")"

cleanup() {
  local code="$?"
  if [[ "$KEEP_DIR" == "1" || "$code" != "0" ]]; then
    echo "Logs kept in: $OUTDIR"
  else
    rm -rf "$OUTDIR"
  fi
  exit "$code"
}
trap cleanup EXIT

need() {
  command -v "$1" >/dev/null 2>&1 || { echo "Missing required tool: $1" >&2; exit 2; }
}

need pandoc
need tectonic

hr() { echo "------------------------------------------------------------"; }

STEP_START_SECONDS=0

step() {
  local name="$1"
  STEP_START_SECONDS=$SECONDS
  hr
  echo "Step: $name"
}

fmt_elapsed() {
  local elapsed=$(( SECONDS - STEP_START_SECONDS ))
  echo "Time: ${elapsed}s"
}

usage() {
  cat <<'EOF'
make-pdf: convert markdown or plain text to PDF

Usage:
  make-pdf.sh <input-file>

Env knobs:
  FONT_FAMILY=sans|serif   # default: sans
  FONT_SIZE=11pt           # default: 11pt
  MARGIN=1in               # default: 1in
  OUTPUT=<path>            # override output path (default: same name, .pdf)
  MAX_LINES=40             # printed lines on error
  KEEP_DIR=0|1             # keep temp log dir even on success

Examples:
  make-pdf.sh document.md
  FONT_FAMILY=serif make-pdf.sh notes.txt
  OUTPUT=~/Desktop/out.pdf make-pdf.sh report.md
EOF
}

run_convert() {
  local input_file="$1"
  local output_file="$2"

  step "convert"
  local log="$OUTDIR/pandoc.log"
  local ok=1

  # Resolve font family to a LaTeX font package
  local mainfont
  case "$FONT_FAMILY" in
    serif)  mainfont="palatino" ;;
    sans|*) mainfont="helvet"   ;;
  esac

  echo "Input:  $input_file"
  echo "Output: $output_file"
  echo "Font:   $FONT_FAMILY ($mainfont)"
  echo "Size:   $FONT_SIZE"
  echo "Margin: $MARGIN"

  if pandoc "$input_file" \
      -o "$output_file" \
      --pdf-engine=tectonic \
      -V geometry:margin="$MARGIN" \
      -V fontsize="$FONT_SIZE" \
      -V "header-includes=\\usepackage{$mainfont}" \
      -V "header-includes=\\renewcommand{\\familydefault}{\\sfdefault}" \
      >"$log" 2>&1; then
    :
  else
    ok=0
  fi

  # Override the font default command for serif
  if [[ "$FONT_FAMILY" == "serif" ]]; then
    # Re-run without the sfdefault override for serif
    if pandoc "$input_file" \
        -o "$output_file" \
        --pdf-engine=tectonic \
        -V geometry:margin="$MARGIN" \
        -V fontsize="$FONT_SIZE" \
        -V "header-includes=\\usepackage{$mainfont}" \
        >"$log" 2>&1; then
      ok=1
    else
      ok=0
    fi
  fi

  if [[ "$ok" == "0" && -s "$log" ]]; then
    echo
    echo "Output (first ${MAX_LINES} lines):"
    head -n "$MAX_LINES" "$log"
  fi

  if [[ "$ok" == "1" ]]; then
    local size
    size="$(wc -c < "$output_file" 2>/dev/null | tr -d ' ')"
    echo "Size:   ${size} bytes"
  fi

  echo
  echo "Result: $([[ "$ok" == "1" ]] && echo PASS || echo FAIL)"
  echo "Full log: $log"
  fmt_elapsed
  [[ "$ok" == "1" ]]
}

main() {
  local input_file="${1:-}"

  if [[ -z "$input_file" || "$input_file" == "-h" || "$input_file" == "--help" || "$input_file" == "help" ]]; then
    usage
    exit 0
  fi

  if [[ ! -f "$input_file" ]]; then
    echo "Error: file not found: $input_file" >&2
    exit 1
  fi

  # Determine output path
  local output_file="${OUTPUT:-}"
  if [[ -z "$output_file" ]]; then
    output_file="${input_file%.*}.pdf"
  fi

  local overall_ok=1

  run_convert "$input_file" "$output_file" || overall_ok=0

  hr
  echo "Overall: $([[ "$overall_ok" == "1" ]] && echo PASS || echo FAIL)"
  echo "Logs: $OUTDIR"
  [[ "$overall_ok" == "1" ]]
}

main "$@"
