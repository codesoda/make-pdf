#!/bin/sh
set -eu

# make-pdf installer: installs the make-pdf skill for Claude Code and Codex.
# Works via: curl -sSf <raw-url>/install.sh | sh
# Or locally: sh install.sh

PROJECT_NAME="make-pdf"
REPO_OWNER="${MAKE_PDF_REPO_OWNER:-codesoda}"
REPO_NAME="${MAKE_PDF_REPO_NAME:-make-pdf}"
REPO_REF="${MAKE_PDF_REPO_REF:-main}"
RAW_BASE="${MAKE_PDF_RAW_BASE:-https://raw.githubusercontent.com/${REPO_OWNER}/${REPO_NAME}/${REPO_REF}}"

CODEX_SKILLS_DIR="${CODEX_SKILLS_DIR:-$HOME/.codex/skills}"
CLAUDE_SKILLS_DIR="${CLAUDE_SKILLS_DIR:-$HOME/.claude/skills}"

AUTO_YES=0
SKIP_DEPS=0
INSTALL_CODEX=1
INSTALL_CLAUDE=1

TMP_DIR=""
SOURCE_DIR=""
SOURCE_MODE="remote"

SKILL_NAME="make-pdf"

info() {
  printf "[%s] %s\n" "$PROJECT_NAME" "$*"
}

warn() {
  printf "[%s] WARNING: %s\n" "$PROJECT_NAME" "$*" >&2
}

die() {
  printf "[%s] ERROR: %s\n" "$PROJECT_NAME" "$*" >&2
  exit 1
}

usage() {
  cat <<'EOF'
Install the make-pdf skill into local agent skill directories.

Usage:
  sh install.sh [options]
  curl -sSf https://raw.githubusercontent.com/codesoda/make-pdf/main/install.sh | sh

Options:
  --yes          Non-interactive mode; accept default install prompts.
  --skip-deps    Skip dependency checks.
  --codex-only   Only install to ~/.codex/skills.
  --claude-only  Only install to ~/.claude/skills.
  --help         Show this help text.

Environment variables:
  CODEX_SKILLS_DIR       Override Codex skills root (default: ~/.codex/skills)
  CLAUDE_SKILLS_DIR      Override Claude skills root (default: ~/.claude/skills)
  MAKE_PDF_REPO_OWNER    Override repo owner for remote fetches.
  MAKE_PDF_REPO_NAME     Override repo name for remote fetches.
  MAKE_PDF_REPO_REF      Override repo ref/branch for remote fetches.
  MAKE_PDF_RAW_BASE      Override full raw base URL for remote fetches.
EOF
}

cleanup() {
  if [ -n "$TMP_DIR" ] && [ -d "$TMP_DIR" ]; then
    rm -rf "$TMP_DIR"
  fi
}

trap cleanup EXIT INT TERM

prompt_yes_no() {
  question="$1"
  default="${2:-yes}"

  if [ "$AUTO_YES" -eq 1 ]; then
    return 0
  fi

  if [ "$default" = "yes" ]; then
    prompt="[Y/n]"
    fallback="yes"
  else
    prompt="[y/N]"
    fallback="no"
  fi

  if [ -r /dev/tty ] && [ -w /dev/tty ]; then
    while :; do
      printf "%s %s " "$question" "$prompt" > /dev/tty
      if ! IFS= read -r answer < /dev/tty; then
        break
      fi
      case "$answer" in
        [Yy]|[Yy][Ee][Ss]) return 0 ;;
        [Nn]|[Nn][Oo]) return 1 ;;
        "")
          if [ "$fallback" = "yes" ]; then
            return 0
          fi
          return 1
          ;;
        *) printf "Please answer yes or no.\n" > /dev/tty ;;
      esac
    done
  fi

  [ "$fallback" = "yes" ]
}

fetch_to_file() {
  url="$1"
  out="$2"

  if command -v curl >/dev/null 2>&1; then
    curl -fsSL "$url" -o "$out"
    return 0
  fi

  if command -v wget >/dev/null 2>&1; then
    wget -qO "$out" "$url"
    return 0
  fi

  return 1
}

resolve_source_dir() {
  # Check if running from inside the repo
  if [ -d "./skills" ]; then
    SOURCE_DIR="$(pwd)"
    SOURCE_MODE="local"
    info "Using local source at ${SOURCE_DIR}."
    return 0
  fi

  # Check relative to the script location
  case "$0" in
    */*)
      script_dir="$(cd "$(dirname "$0")" 2>/dev/null && pwd || true)"
      if [ -n "$script_dir" ] && [ -d "$script_dir/skills" ]; then
        SOURCE_DIR="$script_dir"
        SOURCE_MODE="local"
        info "Using source next to install.sh at ${SOURCE_DIR}."
        return 0
      fi
      ;;
  esac

  # Remote fetch
  TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/${PROJECT_NAME}.XXXXXX")"
  SOURCE_DIR="${TMP_DIR}"
  SOURCE_MODE="remote"

  mkdir -p "${SOURCE_DIR}/skills/${SKILL_NAME}/scripts"

  # Fetch SKILL.md
  src_url="${RAW_BASE}/skills/${SKILL_NAME}/SKILL.md"
  dest="${SOURCE_DIR}/skills/${SKILL_NAME}/SKILL.md"
  info "Fetching skills/${SKILL_NAME}/SKILL.md..."
  if ! fetch_to_file "$src_url" "$dest"; then
    die "Unable to download ${src_url}"
  fi

  # Fetch the script
  script_name="${SKILL_NAME}.sh"
  src_url="${RAW_BASE}/skills/${SKILL_NAME}/scripts/${script_name}"
  dest="${SOURCE_DIR}/skills/${SKILL_NAME}/scripts/${script_name}"
  info "Fetching skills/${SKILL_NAME}/scripts/${script_name}..."
  if ! fetch_to_file "$src_url" "$dest"; then
    die "Unable to download ${src_url}"
  fi
  chmod +x "$dest"
}

install_skill_to_root() {
  root="$1"
  target="${root}/${SKILL_NAME}"

  mkdir -p "$root"
  rm -rf "$target"

  if [ "$SOURCE_MODE" = "local" ]; then
    ln -s "${SOURCE_DIR}/skills/${SKILL_NAME}" "$target"
    info "Symlinked ${SKILL_NAME} to ${target} -> ${SOURCE_DIR}/skills/${SKILL_NAME}"
  else
    mkdir -p "$target"
    cp -R "${SOURCE_DIR}/skills/${SKILL_NAME}/." "$target/"
    chmod +x "${target}/scripts/"*.sh 2>/dev/null || true
    info "Installed ${SKILL_NAME} to ${target}"
  fi
}

patch_skill_paths() {
  root="$1"
  skill_md="${root}/${SKILL_NAME}/SKILL.md"

  if [ ! -f "$skill_md" ]; then return; fi

  if [ "$SOURCE_MODE" = "remote" ]; then
    scripts_dir="${root}/${SKILL_NAME}/scripts"
    if command -v sed >/dev/null 2>&1; then
      sed -i.bak "s|scripts/${SKILL_NAME}.sh|${scripts_dir}/${SKILL_NAME}.sh|g" "$skill_md"
      rm -f "${skill_md}.bak"
    fi
  fi
}

check_deps() {
  info "Checking dependencies..."
  missing=""

  if command -v pandoc >/dev/null 2>&1; then
    info "  Found: pandoc ($(pandoc --version | head -1))"
  else
    warn "  Missing: pandoc (required for PDF conversion)"
    missing="${missing} pandoc"
  fi

  if command -v tectonic >/dev/null 2>&1; then
    info "  Found: tectonic ($(tectonic --version 2>/dev/null || echo 'unknown version'))"
  else
    warn "  Missing: tectonic (required as LaTeX engine)"
    missing="${missing} tectonic"
  fi

  if [ -n "$missing" ]; then
    missing="$(echo "$missing" | sed 's/^ //')"
    if command -v brew >/dev/null 2>&1; then
      if prompt_yes_no "Install missing deps via Homebrew? (brew install ${missing})" yes; then
        info "Running: brew install ${missing}"
        brew install $missing
        info "Dependencies installed."
      else
        warn "Skipped brew install. You will need: ${missing}"
      fi
    else
      warn "Install missing dependencies: brew install ${missing}"
    fi
  fi
}

print_snippet() {
  echo ""
  echo "----- BEGIN CLAUDE.md SNIPPET -----"
  echo "## PDF generation"
  echo ""
  echo "To convert markdown or text files to PDF, use \`/make-pdf\`."
  echo "- Supports serif and sans-serif fonts, custom size, and margins."
  echo "- Requires pandoc and tectonic installed locally."
  echo "----- END CLAUDE.md SNIPPET -----"
}

# --- Main ---

while [ $# -gt 0 ]; do
  case "$1" in
    --yes)
      AUTO_YES=1
      ;;
    --skip-deps)
      SKIP_DEPS=1
      ;;
    --codex-only)
      INSTALL_CODEX=1
      INSTALL_CLAUDE=0
      ;;
    --claude-only)
      INSTALL_CODEX=0
      INSTALL_CLAUDE=1
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      die "Unknown option: $1 (use --help)"
      ;;
  esac
  shift
done

info "make-pdf installer"
info "===================="

resolve_source_dir

if [ "$SKIP_DEPS" -eq 0 ]; then
  check_deps
else
  info "Skipping dependency checks (--skip-deps)."
fi

if [ "$INSTALL_CLAUDE" -eq 1 ]; then
  if prompt_yes_no "Install make-pdf to ${CLAUDE_SKILLS_DIR}?" yes; then
    install_skill_to_root "$CLAUDE_SKILLS_DIR"
    patch_skill_paths "$CLAUDE_SKILLS_DIR"
  else
    info "Skipped Claude install."
  fi
fi

if [ "$INSTALL_CODEX" -eq 1 ]; then
  if prompt_yes_no "Install make-pdf to ${CODEX_SKILLS_DIR}?" yes; then
    install_skill_to_root "$CODEX_SKILLS_DIR"
    patch_skill_paths "$CODEX_SKILLS_DIR"
  else
    info "Skipped Codex install."
  fi
fi

info ""
info "Installed skill: ${SKILL_NAME}"
info ""
print_snippet
info ""
info "Done."
