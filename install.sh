#!/bin/sh
# Dotfiles bootstrap installer.
#
# Usage (see README.adoc): install git, clone the repo into chezmoi's source
# directory ~/.local/share/chezmoi, then run this script from there.
#
# Installs base packages, Oh My Zsh, the jumo theme and chezmoi, then applies
# the dotfiles. The source repo is the remote tracked by the checked-out branch
# of the clone this script runs from; override it with DOTFILES_REPO=... if
# needed.
#
# Best effort: installs what permissions and prerequisites allow, skips the
# rest. Without root or passwordless sudo, asks once whether to use sudo;
# NO_ROOT=1 answers "no" up front (system packages are then skipped).
# No `set -e`: best effort, a failing step is reported and the next one runs.

# Default to the remote tracked by the clone this script lives in (origin for
# a plain clone). The -f guard skips `sh -c "$(curl ...)"`, where $0 is "sh"
# and dirname would be the cwd.
DOTFILES_REPO="${DOTFILES_REPO:-}"
if [ -z "$DOTFILES_REPO" ] && [ -f "$0" ]; then
  script_git() { git -C "$(dirname "$0")" "$@" 2>/dev/null; }
  remote="$(script_git config "branch.$(script_git branch --show-current).remote")"
  DOTFILES_REPO="$(script_git remote get-url "${remote:-origin}")"
fi

# System information, available for optional installers.
OS="$(uname -s)"
ARCH="$(uname -m)"

# UNATTENDED=1 guarantees no interactive prompt: any step that would otherwise
# ask for a password (e.g. changing the login shell without passwordless sudo)
# is skipped instead. Unset = best effort: try silently, prompt only if there is
# no other way. Mirrors Oh My Zsh's --unattended flag.
UNATTENDED="${UNATTENDED:-}"

# File whose first line is the password of the encrypted dotfiles (see
# unlock.sh), to unlock them without a prompt. Unset = ask, or skip these files
# if UNATTENDED.
export DOTFILES_PASSWORD_FILE="${DOTFILES_PASSWORD_FILE:-}"

# Where to fetch the SSH login keys to authorize. Empty by default, so no keys
# are authorized unless you opt in, e.g. with your GitHub account's public keys:
#   SSH_KEYS_URL=https://github.com/jujumo.keys
SSH_KEYS_URL="${SSH_KEYS_URL:-}"

has() { command -v "$1" >/dev/null 2>&1; }

# Checks prerequisites of a step; prints what is missing otherwise.
need() {
  for cmd in "$@"; do
    has "$cmd" || { echo "    skipped (missing $cmd)"; return 1; }
  done
}

# Root decision. Not using sudo is an explicit choice (answer n or NO_ROOT=1):
# a failed sudo (e.g. mistyped password) aborts instead of silently skipping.
NO_ROOT="${NO_ROOT:-}"
SUDO="sudo"
CAN_ROOT=0
if [ "$(id -u)" -eq 0 ]; then
  SUDO=""
  CAN_ROOT=1
elif [ -n "$NO_ROOT" ] || ! has sudo; then
  :
elif sudo -n true 2>/dev/null; then
  CAN_ROOT=1
elif [ -z "$UNATTENDED" ] && ( : </dev/tty ) 2>/dev/null; then
  printf 'Use sudo for system packages? [Y/n] '
  read -r answer </dev/tty || answer=n
  case "$answer" in
    n|N|no) ;;
    *) sudo -v || { echo "sudo failed; re-run and answer n (or NO_ROOT=1) to install without root."; exit 1; }
       CAN_ROOT=1 ;;
  esac
fi

### Installing basic packages #################################################################
echo "==> Installing basic packages (ca-certificates curl wget git openssh-client zsh nano)"
if [ "$CAN_ROOT" = 1 ] && has apt; then
  $SUDO apt update || true
  for package in ca-certificates curl wget git openssh-client zsh nano; do
    $SUDO apt install -y "$package" || echo "    $package: skip"
  done
else
  echo "    skipped (no root or no apt)"
fi

### Installing extra packages #################################################################
echo "==> Installing extra packages (tree, btop, screen, micro, chafa, unzip, bzip2, xz-utils, 7zip, build-essential, perl)"
if [ "$CAN_ROOT" = 1 ] && has apt; then
  for package in tree btop screen micro chafa unzip bzip2 xz-utils 7zip build-essential perl; do
    $SUDO apt install -y "$package" || echo "    $package: skip"
  done
else
  echo "    skipped (no root or no apt)"
fi

### Installing Oh My Zsh #################################################################
echo "==> Installing Oh My Zsh"
if [ ! -d "$HOME/.oh-my-zsh" ] && need curl git zsh; then
  # --keep-zshrc: do not generate a .zshrc; chezmoi owns it.
  # The jumo theme is shipped by chezmoi (see dot_oh-my-zsh/custom/themes).
  sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended --keep-zshrc \
    || echo "    Oh My Zsh: failed"
fi

### Installing chezmoi #################################################################
echo "==> Installing chezmoi"
if need curl git; then
  # Look in ~/.local/bin first: that is where we install it, and it is typically
  # not on PATH yet in the shell running this script, so relying on `command -v
  # chezmoi` alone would re-download it on every run.
  if [ -x "$HOME/.local/bin/chezmoi" ]; then
    CHEZMOI="$HOME/.local/bin/chezmoi"
  elif command -v chezmoi >/dev/null 2>&1; then
    CHEZMOI="chezmoi"
  else
    sh -c "$(curl -fsLS get.chezmoi.io)" -- -b "$HOME/.local/bin" \
      || echo "    chezmoi: install failed"
    CHEZMOI="$HOME/.local/bin/chezmoi"
  fi

  echo "==> Applying dotfiles with chezmoi"
  # `chezmoi init` only clones when the source directory is not already a git
  # repo, and it never pulls. On subsequent runs, update the remote if needed
  # and pull/apply the latest dotfiles.
  SOURCE_DIR="$("$CHEZMOI" source-path 2>/dev/null || echo "$HOME/.local/share/chezmoi")"

  fetched=0
  if [ -d "$SOURCE_DIR/.git" ]; then
    # The remote the checked-out branch pulls from (origin for a plain clone).
    branch="$(git -C "$SOURCE_DIR" branch --show-current 2>/dev/null)"
    remote="$(git -C "$SOURCE_DIR" config "branch.$branch.remote" 2>/dev/null)"
    remote="${remote:-origin}"
    current_url="$(git -C "$SOURCE_DIR" remote get-url "$remote" 2>/dev/null || true)"

    if [ -n "$DOTFILES_REPO" ] && [ "$current_url" != "$DOTFILES_REPO" ]; then
      git -C "$SOURCE_DIR" remote set-url "$remote" "$DOTFILES_REPO" 2>/dev/null \
        || git -C "$SOURCE_DIR" remote add "$remote" "$DOTFILES_REPO"
    fi

    "$CHEZMOI" update --apply=false && fetched=1 || echo "    chezmoi: update failed"
  elif [ -z "$DOTFILES_REPO" ]; then
    echo "    skipped (no repo: clone it first, or set DOTFILES_REPO)"
  else
    "$CHEZMOI" init "$DOTFILES_REPO" && fetched=1 || echo "    chezmoi: init failed"
  fi

  # Unlock the encrypted files (password asked once per machine), then apply.
  # `init` without a repo only regenerates chezmoi's config from the source.
  if [ "$fetched" = 1 ]; then
    [ ! -f "$SOURCE_DIR/unlock.sh" ] || CHEZMOI="$CHEZMOI" UNATTENDED="$UNATTENDED" sh "$SOURCE_DIR/unlock.sh"
    "$CHEZMOI" init --apply || echo "    chezmoi: apply failed"
  fi

  # Convenience symlink ~/chezmoi -> source directory. Relative target when
  # it is the default location so the link survives a moved/mounted $HOME.
  # Idempotent (-sfn), and never clobbers a real file or directory.
  if [ -d "$SOURCE_DIR" ]; then
    case "$SOURCE_DIR" in
      "$HOME/.local/share/chezmoi") link_target=".local/share/chezmoi" ;;
      *)                            link_target="$SOURCE_DIR" ;;
    esac
    if [ -L "$HOME/chezmoi" ] || [ ! -e "$HOME/chezmoi" ]; then
      ln -sfn "$link_target" "$HOME/chezmoi"
    else
      echo "    ~/chezmoi exists and is not a symlink: left untouched"
    fi
  fi
fi

# Authorize SSH login keys. Append-only and idempotent: each key is added just
# once and existing entries are left untouched.
if [ -n "$SSH_KEYS_URL" ] && need curl; then
  echo "==> Authorizing SSH login keys from $SSH_KEYS_URL"

  # Authorizing inbound keys implies wanting an SSH server to log into.
  if [ "$CAN_ROOT" = 1 ] && has apt; then
    $SUDO apt install -y openssh-server || echo "    openssh-server: skip"
  fi

  mkdir -p "$HOME/.ssh"
  chmod 700 "$HOME/.ssh"

  AUTH="$HOME/.ssh/authorized_keys"
  touch "$AUTH"
  chmod 600 "$AUTH"

  curl -fsSL "$SSH_KEYS_URL" | while IFS= read -r key; do
    [ -n "$key" ] || continue
    grep -qxF "$key" "$AUTH" || printf '%s\n' "$key" >> "$AUTH"
  done
fi

# Change the login shell to zsh.
ZSH_PATH="$(command -v zsh || true)"
current_shell="$(getent passwd "$(id -un)" | cut -d: -f7)"

if [ -n "$ZSH_PATH" ] && [ "$current_shell" != "$ZSH_PATH" ]; then
  echo "==> Setting zsh as the default shell"

  if [ "$(id -u)" -eq 0 ]; then
    chsh -s "$ZSH_PATH" "$(id -un)" || echo "    could not change shell"
  elif [ "$CAN_ROOT" = 1 ]; then
    sudo chsh -s "$ZSH_PATH" "$(id -un)" || echo "    could not change shell"
  elif [ -n "$UNATTENDED" ]; then
    echo "    skipped (would need a password); run later: chsh -s $ZSH_PATH"
  else
    chsh -s "$ZSH_PATH" "$(id -un)" \
      || echo "    could not change shell; run later: chsh -s $ZSH_PATH"
  fi
fi

### Installing AppMan #################################################################
echo "==> Installing AppMan (optional)"
if [ ! -x "$HOME/.local/bin/appman" ] && need curl; then
  AM_INSTALLER="$(mktemp "${TMPDIR:-/tmp}/AM-INSTALLER.XXXXXX")"

  {
    curl -fsSL -o "$AM_INSTALLER" \
      https://raw.githubusercontent.com/ivan-hc/AM/main/AM-INSTALLER
    chmod a+x "$AM_INSTALLER"
    # AM-INSTALLER calls tput unguarded; it aborts without a $TERM (true for
    # any non-interactive shell: cron, CI, this very script over SSH).
    TERM="${TERM:-dumb}" "$AM_INSTALLER" -i appman
  } >/dev/null 2>&1 || true

  rm -f "$AM_INSTALLER"
fi

# Look in ~/.local/bin first (where we just installed it, and typically not
# yet on PATH in this shell), else fall back to an existing `appman` on PATH.
if [ -x "$HOME/.local/bin/appman" ]; then
  APPMAN="$HOME/.local/bin/appman"
elif command -v appman >/dev/null 2>&1; then
  APPMAN="appman"
else
  APPMAN=""
fi

echo "==> Installing apps via AppMan (lazygit, fzf)"
if [ -n "$APPMAN" ]; then
  # On every start appman probes GitHub (one slow HEAD request each) for its
  # optional helper tools (7z, column, notify-send, ...) that are missing. We
  # don't need them; this marker is what appman itself writes when you decline.
  mkdir -p "$HOME/.local/share/AM"
  touch "$HOME/.local/share/AM/disable-dependencies-prompt"
  for app in lazygit fzf; do
    echo "    $app"
    # -y must come first: it's only recognized as $1, and makes appman
    # auto-answer its install prompts instead of hanging on stdin.
    "$APPMAN" -y -i "$app" >/dev/null 2>&1 </dev/null || echo "    $app: skip"
  done
else
  echo "    skipped (no appman)"
fi

### Installing Zellij #################################################################
echo "==> Installing Zellij (optional)"
if [ ! -x "$HOME/.local/bin/zellij" ] && need curl tar; then
  (
    case "$ARCH" in
      x86_64)        ZELLIJ_ARCH="x86_64" ;;
      aarch64|arm64) ZELLIJ_ARCH="aarch64" ;;
      *)             exit 0 ;;
    esac

    case "$OS" in
      Linux) ZELLIJ_SYS="unknown-linux-musl" ;;
      *)     exit 0 ;;
    esac

    mkdir -p "$HOME/.local/bin"

    curl -fsSL \
      "https://github.com/zellij-org/zellij/releases/latest/download/zellij-${ZELLIJ_ARCH}-${ZELLIJ_SYS}.tar.gz" |
      tar -xz -C "$HOME/.local/bin"

    chmod +x "$HOME/.local/bin/zellij"
  ) >/dev/null 2>&1 || true
fi

### Installing Yazi #################################################################
echo "==> Installing Yazi (optional)"
if [ ! -x "$HOME/.local/bin/yazi" ] && need curl; then
  (
    case "$ARCH" in
      x86_64)        YAZI_ARCH="x86_64" ;;
      aarch64|arm64) YAZI_ARCH="aarch64" ;;
      *)             exit 0 ;;
    esac
    [ "$OS" = "Linux" ] || exit 0

    YAZI_TMP="$(mktemp -d "${TMPDIR:-/tmp}/yazi.XXXXXX")"
    trap 'rm -rf "$YAZI_TMP"' EXIT
    mkdir -p "$HOME/.local/bin"

    curl -fsSL -o "$YAZI_TMP/yazi.zip" \
      "https://github.com/sxyazi/yazi/releases/latest/download/yazi-${YAZI_ARCH}-unknown-linux-musl.zip"
    # unzip may be missing (non-apt distros); python3 is a common fallback.
    if command -v unzip >/dev/null 2>&1; then
      unzip -q "$YAZI_TMP/yazi.zip" -d "$YAZI_TMP"
    else
      python3 -m zipfile -e "$YAZI_TMP/yazi.zip" "$YAZI_TMP"
    fi
    install -m 755 "$YAZI_TMP"/yazi-*/yazi "$YAZI_TMP"/yazi-*/ya "$HOME/.local/bin/"
  ) >/dev/null 2>&1 || echo "    yazi: skip"
fi

### Installing parallel #################################################################
echo "==> Installing GNU parallel (optional)"
# Perl script, so arch-independent; built from source into ~/.local (no root).
if [ ! -x "$HOME/.local/bin/parallel" ] && ! has parallel && need curl tar bzip2 make perl; then
  (
    PARALLEL_TMP="$(mktemp -d "${TMPDIR:-/tmp}/parallel.XXXXXX")"
    trap 'rm -rf "$PARALLEL_TMP"' EXIT

    curl -fsSL "https://ftpmirror.gnu.org/parallel/parallel-latest.tar.bz2" |
      tar -xj -C "$PARALLEL_TMP"
    cd "$PARALLEL_TMP"/parallel-*/ &&
      ./configure --prefix="$HOME/.local" &&
      make &&
      make install
  ) >/dev/null 2>&1 || echo "    parallel: skip"
fi

### Installing uv #################################################################
echo "==> Installing uv (optional)"
# Static binary, no root and no system python needed. UV_NO_MODIFY_PATH keeps
# the installer away from our rc files (chezmoi owns them).
if [ ! -x "$HOME/.local/bin/uv" ] && ! has uv && need curl; then
  curl -LsSf https://astral.sh/uv/install.sh |
    UV_NO_MODIFY_PATH=1 UV_UNMANAGED_INSTALL="$HOME/.local/bin" sh >/dev/null 2>&1 \
    || echo "    uv: failed"
fi

# Look in ~/.local/bin first (where we just installed it, and typically not
# yet on PATH in this shell), else fall back to an existing `uv` on PATH.
if [ -x "$HOME/.local/bin/uv" ]; then
  UV="$HOME/.local/bin/uv"
elif has uv; then
  UV="uv"
else
  UV=""
fi

### Installing uv tools #################################################################
echo "==> Installing tools via uv (trash-cli)"
if [ -n "$UV" ]; then
  if [ -x "$HOME/.local/bin/trash-put" ] || has trash-put; then
    echo "    trash-cli: already installed"
  else
    "$UV" tool install trash-cli >/dev/null 2>&1 </dev/null || echo "    trash-cli: failed"
  fi
else
  echo "    skipped (no uv)"
fi

### Installing direnv #################################################################
echo "==> Installing direnv (optional)"
# Static Go binary from GitHub releases; no root needed. Skipped if already
# present (e.g. from a distro package).
if [ ! -x "$HOME/.local/bin/direnv" ] && ! has direnv && need curl; then
  (
    case "$ARCH" in
      x86_64)        DIRENV_ARCH="amd64" ;;
      aarch64|arm64) DIRENV_ARCH="arm64" ;;
      *)             exit 0 ;;
    esac
    [ "$OS" = "Linux" ] || exit 0

    mkdir -p "$HOME/.local/bin"

    curl -fsSL -o "$HOME/.local/bin/direnv" \
      "https://github.com/direnv/direnv/releases/latest/download/direnv.linux-${DIRENV_ARCH}" &&
      chmod +x "$HOME/.local/bin/direnv"
  ) >/dev/null 2>&1 || echo "    direnv: skip"
fi

### Installing fzf #################################################################
echo "==> Installing fzf (optional)"
# Fallback for machines where AppMan has no fzf (e.g. Raspberry Pi): static Go
# binary from GitHub releases into ~/.local/bin, no root needed. Skipped if
# already present (AppMan symlink, distro package). The Oh My Zsh fzf plugin
# finds it on PATH (~/.local/bin is prepended in .zshrc) and runs `fzf --zsh`.
if [ ! -x "$HOME/.local/bin/fzf" ] && ! has fzf && need curl tar; then
  (
    case "$ARCH" in
      x86_64)        FZF_ARCH="amd64" ;;
      aarch64|arm64) FZF_ARCH="arm64" ;;
      armv7l)        FZF_ARCH="armv7" ;;
      *)             exit 0 ;;
    esac
    [ "$OS" = "Linux" ] || exit 0

    # The asset name embeds the version, so resolve the latest tag first by
    # following the /releases/latest redirect (no API call, no jq).
    FZF_VERSION="$(curl -fsSLI -o /dev/null -w '%{url_effective}' \
      https://github.com/junegunn/fzf/releases/latest)"
    FZF_VERSION="${FZF_VERSION##*/v}"
    [ -n "$FZF_VERSION" ] || exit 1

    mkdir -p "$HOME/.local/bin"
    curl -fsSL \
      "https://github.com/junegunn/fzf/releases/download/v${FZF_VERSION}/fzf-${FZF_VERSION}-linux_${FZF_ARCH}.tar.gz" |
      tar -xz -C "$HOME/.local/bin" fzf
    chmod +x "$HOME/.local/bin/fzf"
  ) >/dev/null 2>&1 || echo "    fzf: skip"
fi

### Installing lazygit #################################################################
echo "==> Installing lazygit (optional)"
# Fallback for machines where AppMan has no lazygit (e.g. Raspberry Pi): static
# Go binary from GitHub releases into ~/.local/bin, no root needed. Skipped if
# already present (AppMan symlink, distro package).
if [ ! -x "$HOME/.local/bin/lazygit" ] && ! has lazygit && need curl tar; then
  (
    case "$ARCH" in
      x86_64)        LAZYGIT_ARCH="x86_64" ;;
      aarch64|arm64) LAZYGIT_ARCH="arm64" ;;
      armv7l|armv6l) LAZYGIT_ARCH="armv6" ;;
      *)             exit 0 ;;
    esac
    [ "$OS" = "Linux" ] || exit 0

    # The asset name embeds the version, so resolve the latest tag first by
    # following the /releases/latest redirect (no API call, no jq).
    LAZYGIT_VERSION="$(curl -fsSLI -o /dev/null -w '%{url_effective}' \
      https://github.com/jesseduffield/lazygit/releases/latest)"
    LAZYGIT_VERSION="${LAZYGIT_VERSION##*/v}"
    [ -n "$LAZYGIT_VERSION" ] || exit 1

    mkdir -p "$HOME/.local/bin"
    curl -fsSL \
      "https://github.com/jesseduffield/lazygit/releases/download/v${LAZYGIT_VERSION}/lazygit_${LAZYGIT_VERSION}_linux_${LAZYGIT_ARCH}.tar.gz" |
      tar -xz -C "$HOME/.local/bin" lazygit
    chmod +x "$HOME/.local/bin/lazygit"
  ) >/dev/null 2>&1 || echo "    lazygit: skip"
fi

echo "==> Done. Start a new shell or run: exec zsh"
