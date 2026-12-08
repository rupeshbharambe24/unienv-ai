#!/usr/bin/env bash
# Reproducibly record bench/demo/demo.cast and render docs/assets/demo.gif
# for the README terminal demo (#45).
#
# Prerequisites:
#   - asciinema (https://docs.asciinema.org/manual/cli/)
#   - agg       (https://docs.asciinema.org/manual/agg/usage/)
#   - python3, pip3, uv
#
# Usage (from any working directory):
#   bench/demo/record.sh               # record demo.cast + render docs/assets/demo.gif
#   bench/demo/record.sh --render-only # re-render docs/assets/demo.gif from demo.cast
#
# Exact agg rendering command:
#   agg --theme github-dark --font-size 16 --line-height 1.35 \
#       --last-frame-duration 4 bench/demo/demo.cast docs/assets/demo.gif

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CAST_OUT="$SCRIPT_DIR/demo.cast"
GIF_OUT="$REPO_ROOT/docs/assets/demo.gif"

RENDER_ONLY=0
if [ "${1:-}" = "--render-only" ]; then
  RENDER_ONLY=1
elif [ $# -gt 0 ]; then
  echo "Usage: $0 [--render-only]" >&2
  exit 2
fi

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "error: required command '$1' not found on PATH" >&2
    exit 1
  fi
}

render_gif() {
  require_cmd agg
  if [ ! -f "$CAST_OUT" ]; then
    echo "error: recording not found at $CAST_OUT" >&2
    exit 1
  fi
  mkdir -p "$(dirname "$GIF_OUT")"
  agg \
    --theme github-dark \
    --font-size 16 \
    --line-height 1.35 \
    --last-frame-duration 4 \
    "$CAST_OUT" \
    "$GIF_OUT"
}

if [ "$RENDER_ONLY" -eq 1 ]; then
  render_gif
  exit 0
fi

require_cmd asciinema
require_cmd agg
# Resolve now: the recording runs with the baseline PATH, which may not include
# where asciinema is installed (e.g. ~/.cargo/bin).
ASCIINEMA="$(command -v asciinema)"
require_cmd python3
require_cmd uv

WORK_ROOT="$(mktemp -d /tmp/unienv-demo.XXXXXX)"
cleanup() {
  rm -rf "$WORK_ROOT"
}
trap cleanup EXIT

DEMO_HOME="$WORK_ROOT/home"
DEMO_UNIENV_HOME="$DEMO_HOME/.unienv"
mkdir -p "$DEMO_HOME"

# Build a clean baseline PATH (Homebrew + system, without UniEnv or custom pyenv/framework overrides).
# Prefer a real PEP 668 externally-managed python3 that does not already have `docx` installed so
# `python3 make_report.py` reproduces ModuleNotFoundError and `pip3 install` reproduces PEP 668
# without modifying the host Python environment.
BASELINE_PATH="/usr/local/bin:/usr/bin:/bin"
if command -v brew >/dev/null 2>&1; then
  BREW_PREFIX="$(brew --prefix)"
  BASELINE_PATH="$BREW_PREFIX/bin:$BREW_PREFIX/sbin:$BASELINE_PATH"
fi

is_clean_pep668_python() {
  local py="$1"
  [ -x "$py" ] || return 1
  ! "$py" -c "import docx" >/dev/null 2>&1 || return 1
  "$py" -c "import pathlib, sysconfig; p = pathlib.Path(sysconfig.get_path('stdlib')) / 'EXTERNALLY-MANAGED'; raise SystemExit(0 if p.exists() else 1)" >/dev/null 2>&1
}

BASE_PY="$(PATH="$BASELINE_PATH" command -v python3 2>/dev/null || true)"
if ! is_clean_pep668_python "$BASE_PY" && command -v brew >/dev/null 2>&1; then
  for candidate_dir in "$BREW_PREFIX"/opt/python@*/libexec/bin; do
    if is_clean_pep668_python "$candidate_dir/python3" && [ -x "$candidate_dir/pip3" ]; then
      BASELINE_PATH="$candidate_dir:$BASELINE_PATH"
      BASE_PY="$candidate_dir/python3"
      break
    fi
  done
fi

if ! is_clean_pep668_python "$BASE_PY"; then
  echo "error: could not find a PEP 668 externally-managed python3 without python-docx on baseline PATH" >&2
  echo "hint: install Homebrew Python (e.g. \`brew install python3\`) or Debian/Ubuntu system python3" >&2
  exit 1
fi

# The session runs `pip3 install` for real, so make sure that pip3 belongs to
# BASE_PY and refuses to install (PEP 668). Otherwise it could install into a
# different, unmanaged Python on this machine. PIP_CONFIG_FILE=/dev/null ignores
# pip.conf settings such as break-system-packages.
BASE_PIP="$(PATH="$BASELINE_PATH" command -v pip3 2>/dev/null || true)"
if [ -z "$BASE_PIP" ] || [ "$(PIP_CONFIG_FILE=/dev/null "$BASE_PIP" --version 2>/dev/null)" != "$(PIP_CONFIG_FILE=/dev/null "$BASE_PY" -m pip --version 2>/dev/null)" ]; then
  echo "error: pip3 on the baseline PATH (${BASE_PIP:-not found}) does not belong to $BASE_PY" >&2
  exit 1
fi
PIP_CHECK="$(PIP_CONFIG_FILE=/dev/null "$BASE_PIP" install --dry-run python-docx 2>&1 || true)"
case "$PIP_CHECK" in
  *externally-managed-environment*) ;;
  *)
    echo "error: $BASE_PIP does not refuse to install (PEP 668), so the demo would change this Python" >&2
    exit 1
    ;;
esac

# Setup PATH includes the host's uv and python3 directories while keeping the
# environment isolated via `env -i` (never inheriting host CODEX_HOME, HOME, etc.).
UV_BIN_DIR="$(dirname "$(command -v uv)")"
PYTHON_BIN_DIR="$(dirname "$(command -v python3)")"
SETUP_PATH="$UV_BIN_DIR:$PYTHON_BIN_DIR:$BASELINE_PATH"

HOST_UV_CACHE="${UV_CACHE_DIR:-$HOME/.cache/uv}"
HOST_UV_PYTHON="${UV_PYTHON_INSTALL_DIR:-$HOME/.local/share/uv/python}"
if [ -d "$HOME/Library/Caches/pip" ]; then
  HOST_PIP_CACHE="${PIP_CACHE_DIR:-$HOME/Library/Caches/pip}"
else
  HOST_PIP_CACHE="${PIP_CACHE_DIR:-$HOME/.cache/pip}"
fi

# Run all setup commands with `env -i` so host CODEX_HOME, HOME, ZDOTDIR,
# XDG_CONFIG_HOME, and UNIENV_HOME can never leak or be modified.
run_isolated_setup() {
  env -i \
    HOME="$DEMO_HOME" \
    UNIENV_HOME="$DEMO_UNIENV_HOME" \
    CODEX_HOME="$DEMO_HOME/.codex" \
    XDG_CONFIG_HOME="$DEMO_HOME/.config" \
    ZDOTDIR="$DEMO_HOME" \
    USER="dev" \
    LOGNAME="dev" \
    TERM="xterm-256color" \
    LANG="en_US.UTF-8" \
    UV_CACHE_DIR="$HOST_UV_CACHE" \
    UV_PYTHON_INSTALL_DIR="$HOST_UV_PYTHON" \
    PATH="$SETUP_PATH" \
    "$@"
}

# Install UniEnv into the isolated temporary HOME (core battery + python-docx
# and openpyxl for the Word-document demo) so the developer's real ~/.unienv,
# CODEX_HOME, and dotfiles are never touched.
echo "==> Setting up isolated UniEnv environment in $DEMO_UNIENV_HOME"
run_isolated_setup \
  python3 "$REPO_ROOT/src/unienv.py" install --no-system --batteries core -y >/dev/null || true

if [ ! -x "$DEMO_UNIENV_HOME/bin/unienv" ]; then
  echo "error: isolated UniEnv install did not produce $DEMO_UNIENV_HOME/bin/unienv" >&2
  exit 1
fi

if [ -d "$HOST_UV_CACHE" ]; then
  run_isolated_setup \
    UV_OFFLINE=1 \
    "$DEMO_UNIENV_HOME/bin/unienv" need python-docx openpyxl -y >/dev/null 2>&1 || true
fi

if ! run_isolated_setup "$DEMO_UNIENV_HOME/bin/ue-py" -c "import docx, openpyxl" >/dev/null 2>&1; then
  run_isolated_setup \
    "$DEMO_UNIENV_HOME/bin/unienv" need python-docx openpyxl -y >/dev/null
fi

if [ ! -x "$DEMO_UNIENV_HOME/bin/ue-py" ]; then
  echo "error: isolated UniEnv install did not produce $DEMO_UNIENV_HOME/bin/ue-py" >&2
  exit 1
fi

# Create the benchmark Word-document task script matching bench/run-suite.py ("docx" task)
cat >"$WORK_ROOT/make_report.py" <<'PY'
from docx import Document

doc = Document()
doc.add_heading("Quarterly Update: Team Atlas", level=1)
doc.add_paragraph(
    "This quarter the team shipped the new onboarding flow, "
    "reduced page load time by 38%, and closed 142 customer tickets."
)
doc.add_heading("Highlights", level=2)
for item in [
    "Onboarding completion rose from 61% to 79%.",
    "Average support response time fell to 3.2 hours.",
    "Two new enterprise customers signed annual contracts.",
]:
    doc.add_paragraph(item, style="List Bullet")
doc.save("report.docx")
print("OK: created report.docx (Heading 1 + Highlights + 3 bullets)")
PY

# Session script executed inside asciinema
cat >"$WORK_ROOT/session.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

BOLD="\033[1m"
DIM="\033[2m"
GREEN="\033[32m"
RED="\033[31m"
CYAN="\033[36m"
YELLOW="\033[33m"
RESET="\033[0m"

type_cmd() {
  local cmd="$1"
  printf "${GREEN}$ ${RESET}"
  for ((i = 0; i < ${#cmd}; i++)); do
    printf "%s" "${cmd:$i:1}"
    sleep 0.012
  done
  printf "\n"
}

mono_now() {
  python3 -c 'import time; print(f"{time.monotonic():.6f}")'
}

add_elapsed() {
  python3 -c 'import sys; print(f"{float(sys.argv[1]) + (float(sys.argv[3]) - float(sys.argv[2])):.6f}")' \
    "$1" "$2" "$3"
}

fmt_elapsed() {
  python3 -c 'import sys; print(f"{float(sys.argv[1]):.{int(sys.argv[2])}f}s")' "$1" "$2"
}

verify_docx() {
  python3 - "$REPO_ROOT/bench/run-suite.py" <<'PY'
import importlib.util, sys
from pathlib import Path
spec = importlib.util.spec_from_file_location("run_suite", sys.argv[1])
rs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rs)
assert rs.verify_task_output("docx", Path(".")), "report.docx failed benchmark verification"
PY
}

printf "${BOLD}${CYAN}# Benchmark task: \"Put this text into a Word document named report.docx\"${RESET}\n\n"
sleep 0.3

# 1. Without UniEnv (fresh folder, standard PATH)
printf "${BOLD}${YELLOW}-- 1. Without UniEnv (fresh folder, standard PATH) -----------------------${RESET}\n"
mkdir -p "$WORK_ROOT/without"
cp "$WORK_ROOT/make_report.py" "$WORK_ROOT/without/make_report.py"
cd "$WORK_ROOT/without"

without_elapsed="0"

type_cmd "python3 make_report.py"
t_start="$(mono_now)"
python3 make_report.py || true
t_end="$(mono_now)"
without_elapsed="$(add_elapsed "$without_elapsed" "$t_start" "$t_end")"
printf "${DIM}  [time: %s]${RESET}\n" "$(fmt_elapsed "$without_elapsed" 1)"
sleep 0.3

type_cmd "pip3 install python-docx"
t_start="$(mono_now)"
pip3 install python-docx || true
t_end="$(mono_now)"
without_elapsed="$(add_elapsed "$without_elapsed" "$t_start" "$t_end")"
printf "${DIM}  [time: %s]${RESET}\n" "$(fmt_elapsed "$without_elapsed" 1)"
sleep 0.3

type_cmd "python3 -m venv .venv && .venv/bin/pip install -q python-docx && .venv/bin/python make_report.py"
t_start="$(mono_now)"
python3 -m venv .venv && .venv/bin/pip install -q python-docx && .venv/bin/python make_report.py
t_end="$(mono_now)"
without_elapsed="$(add_elapsed "$without_elapsed" "$t_start" "$t_end")"
verify_docx
printf "${RED}Without UniEnv: %s${RESET} ${DIM}(3 commands, temp .venv, installed python-docx)${RESET}\n\n" \
  "$(fmt_elapsed "$without_elapsed" 1)"
sleep 0.7

# 2. With UniEnv (shared ~/.unienv/bin on PATH, warm cache)
printf "${BOLD}${GREEN}-- 2. With UniEnv (shared ~/.unienv on PATH, warm cache) -----------------${RESET}\n"
mkdir -p "$WORK_ROOT/with"
cp "$WORK_ROOT/make_report.py" "$WORK_ROOT/with/make_report.py"
cd "$WORK_ROOT/with"
export PATH="$DEMO_UNIENV_HOME/bin:$PATH"

type_cmd "ue-py make_report.py"
t_start="$(mono_now)"
ue-py make_report.py
t_end="$(mono_now)"
with_elapsed="$(add_elapsed "0" "$t_start" "$t_end")"
verify_docx
printf "${GREEN}With UniEnv:    %s${RESET} ${DIM}(1 command, 0 installs, shared across all AI agents)${RESET}\n\n" \
  "$(fmt_elapsed "$with_elapsed" 2)"
sleep 0.4

type_cmd "ue need openpyxl"
ue need openpyxl
sleep 1.2
EOF
chmod +x "$WORK_ROOT/session.sh"

echo "==> Recording terminal session to $CAST_OUT"
env -i \
  HOME="$DEMO_HOME" \
  UNIENV_HOME="$DEMO_UNIENV_HOME" \
  CODEX_HOME="$DEMO_HOME/.codex" \
  XDG_CONFIG_HOME="$DEMO_HOME/.config" \
  ZDOTDIR="$DEMO_HOME" \
  USER="dev" \
  LOGNAME="dev" \
  SHELL="/bin/bash" \
  TERM="xterm-256color" \
  LANG="en_US.UTF-8" \
  PIP_DISABLE_PIP_VERSION_CHECK="1" \
  PIP_CONFIG_FILE="/dev/null" \
  PIP_CACHE_DIR="$HOST_PIP_CACHE" \
  WORK_ROOT="$WORK_ROOT" \
  REPO_ROOT="$REPO_ROOT" \
  DEMO_UNIENV_HOME="$DEMO_UNIENV_HOME" \
  PATH="$BASELINE_PATH" \
  "$ASCIINEMA" rec \
    --overwrite \
    --headless \
    --return \
    --window-size 100x26 \
    --command "$WORK_ROOT/session.sh" \
    "$CAST_OUT"

echo "==> Rendering GIF to $GIF_OUT"
render_gif

echo "==> Done: $CAST_OUT and $GIF_OUT"
ls -lh "$CAST_OUT" "$GIF_OUT"
