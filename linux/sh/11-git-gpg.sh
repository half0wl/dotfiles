#!/usr/bin/env bash
# https://github.com/half0wl/dotfiles
#
# 11-git-gpg.sh
#
# Sign every git commit and tag with a GPG key, set up in one run:
# installs GnuPG and a desktop passphrase prompt, links the gpg-agent
# config (passphrase cached for up to a week), imports your key from a
# backup or creates a new one, and points git at its signing subkey.
#
# Usage:
#   ./11-git-gpg.sh [--dry-run] [--yes] [--import=FILE] [--backup-dir=DIR]
#
#   --import=FILE     use the keys in FILE, a backup made by this script
#   --backup-dir=DIR  back up new keys to DIR; required whenever a key is
#                     created
#
# Config (symlinked from conf/):
#   ~/.gnupg/gpg-agent.conf    gnupg/gpg-agent.conf
#
# Written (per machine, not tracked):
#   ~/.gitconfig.local         user.signingkey, commit.gpgsign, tag.gpgSign
#                              (read through the [include] at the end of
#                              conf/git/gitconfig)
#
# Notes:
#   * Keys are for git's user.name and user.email. A usable signing subkey
#     already in the keyring is used as is. Otherwise --import brings yours
#     in, or a new pair is made: a main key that only certifies subkeys,
#     plus a signing subkey (expiry: MAIN_EXPIRY and SUB_EXPIRY below).
#   * gpg asks for the passphrase in a desktop prompt: to set it on a new
#     key, then for the subkey and the backup unless it is still cached.
#   * A backup is two files, named after the main key's fingerprint:
#       gpg-<FPR>-secret.asc   main key and subkeys (the --import FILE)
#       gpg-<FPR>.rev          revocation certificate
#     Existing backup files are never overwritten.
#   * Imported keys are marked as yours (ultimate trust), as gpg does for
#     keys it creates.
#   * The signing key is the newest usable signing subkey for git's
#     user.email. Its ID ends in "!" so gpg uses exactly that subkey.
#   * Machines without ~/.gitconfig.local commit unsigned, as before.
#   * The cached passphrase is shared by everything running as you
#     (agents, GUI git clients): while it is cached, any of them can sign
#     without asking.
#
# After creating a key (manual; the script prints these with <FPR> filled
# in):
#   1. Add the public key to GitHub (user.email must be verified there):
#
#        gh auth refresh -h github.com -s write:gpg_key
#        gpg --armor --export <FPR> | gh gpg-key add -
#
#   2. Test:
#
#        git commit --allow-empty -m "test signing"
#        git log --show-signature -1
#
# Later:
#   * New machine: ./11-git-gpg.sh --import=<DIR>/gpg-<FPR>-secret.asc
#   * Yearly, before the subkey expires: extend it, then re-upload the
#     public key (`gh gpg-key delete` the old copy first):
#
#        gpg --quick-set-expire <FPR> 1y '*'

set -euo pipefail
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/_lib.sh"

# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------

PACKAGES=(
  gnupg
  pinentry-qt
)

KEY_ALGO=ed25519
MAIN_EXPIRY=6y
SUB_EXPIRY=1y

GNUPG_HOME="$HOME/.gnupg"
AGENT_CONF="$GNUPG_HOME/gpg-agent.conf"
REVOCS_DIR="$GNUPG_HOME/openpgp-revocs.d"
GIT_LOCAL="$HOME/.gitconfig.local"

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------

IMPORT_FILE=""
KEY_BACKUP_DIR=""

parse_args() {
  local arg
  for arg in "${ARGS[@]}"; do
    case $arg in
      --import=?*) IMPORT_FILE=${arg#--import=} ;;
      --backup-dir=?*) KEY_BACKUP_DIR=${arg#--backup-dir=} ;;
      *) die "unknown argument: $arg (try --help)" ;;
    esac
  done
  if [[ -n $IMPORT_FILE && ! -r $IMPORT_FILE ]]; then
    die "--import: cannot read $IMPORT_FILE"
  fi
  if [[ -n $KEY_BACKUP_DIR ]]; then
    check_backup_dir
  fi
}

# The backup has to outlive a reboot, so not in memory.
check_backup_dir() {
  local dir=$KEY_BACKUP_DIR
  [[ -d $dir && -w $dir ]] ||
    die "--backup-dir: $dir is not a folder you can write to"
  case $(stat -f -c %T -- "$dir") in
    tmpfs | ramfs) die "--backup-dir: $dir is in memory, gone at reboot" ;;
  esac
}

# ---------------------------------------------------------------------------
# Key lookups
# ---------------------------------------------------------------------------
#
# gpg --with-colons fields used: 2 validity, 5 key ID, 6 created,
# 10 fingerprint (on "fpr" lines), 12 capabilities (lowercase: the key's
# own), 15 "#" when the secret part is not on this machine.

NAME=""
EMAIL=""

_secret_keys() {
  gpg --batch --with-colons --list-secret-keys -- "<$EMAIL>" \
    2>/dev/null || true
}

# ID of the newest usable signing (sub)key; empty if there is none.
signing_key() {
  _secret_keys | awk -F: '
    ($1 == "sec" || $1 == "ssb") && $12 ~ /s/ && $2 !~ /[erdi]/ &&
      $15 != "#" && $6 > newest { newest = $6; id = $5 }
    END { print id }
  '
}

# Fingerprint of the newest usable main key whose secret part is here;
# empty if there is none.
main_key() {
  _secret_keys | awk -F: '
    $1 == "sec" {
      take = $2 !~ /[erdi]/ && $15 != "#" && $6 > newest
      if (take) newest = $6
      next
    }
    $1 == "fpr" && take { fpr = $10 }
    { take = 0 }
    END { print fpr }
  '
}

# ---------------------------------------------------------------------------
# Plan: what the key step will do, decided before anything changes so a
# missing --backup-dir stops the run up front
# ---------------------------------------------------------------------------

KEY_PLAN="" # use | subkey | import | create

plan_key() {
  NAME=$(git config --global user.name || true)
  EMAIL=$(git config --global user.email || true)
  [[ -n $NAME && -n $EMAIL ]] ||
    die "set git's user.name and user.email first"

  if [[ -n $(signing_key) ]]; then
    KEY_PLAN=use
  elif [[ -n $(main_key) ]]; then
    KEY_PLAN=subkey
  elif [[ -n $IMPORT_FILE ]]; then
    KEY_PLAN=import
  else
    KEY_PLAN=create
  fi

  if [[ $KEY_PLAN == use && -n $IMPORT_FILE ]]; then
    info "$EMAIL already has a signing key; --import is not needed"
  fi
  if [[ $KEY_PLAN == subkey || $KEY_PLAN == create ]] &&
    [[ -z $KEY_BACKUP_DIR ]]; then
    die "$EMAIL needs a new signing key: pass --backup-dir=DIR to back" \
      "it up (or --import=FILE to use an existing one)"
  fi
}

# ---------------------------------------------------------------------------
# Steps
# ---------------------------------------------------------------------------

install_packages() {
  step "Packages"
  apt_ensure "${PACKAGES[@]}"
}

link_configs() {
  step "Configs"
  local home
  home=$(pretty "$GNUPG_HOME")
  # gpg warns about a home folder others can read.
  if [[ ! -d $GNUPG_HOME ]]; then
    apply "create $home (private)" install -d -m 700 "$GNUPG_HOME"
  elif [[ $(stat -c %a "$GNUPG_HOME") != 700 ]]; then
    apply "make $home private" chmod 700 "$GNUPG_HOME"
  else
    skip "$home is private"
  fi

  LINK_CHANGED=0
  link_conf gnupg/gpg-agent.conf "$AGENT_CONF"
  if ((LINK_CHANGED)); then
    apply "gpg-agent: reload config" gpgconf --reload gpg-agent
  fi
}

_set_trust() { printf '%s:6:\n' "$1" | gpg --import-ownertrust; }

import_key() {
  apply_tty "import keys from $(pretty "$IMPORT_FILE")" \
    gpg --import -- "$IMPORT_FILE"
  if ((DRY_RUN)); then return 0; fi

  local fpr
  fpr=$(main_key)
  if [[ -z $fpr ]]; then
    warn "no main key for $EMAIL in $(pretty "$IMPORT_FILE"); trust" \
      "left as is"
  elif gpg --export-ownertrust | grep -q "^$fpr:6:"; then
    skip "$fpr already trusted as yours"
  else
    apply "trust $fpr as yours" _set_trust "$fpr"
  fi
}

create_main_key() {
  local uid="$NAME <$EMAIL>" msg
  msg="create main key for $uid ($KEY_ALGO, certify only, expires in"
  msg+=" $MAIN_EXPIRY)"
  confirm "create a new GPG key for $uid?" Y ||
    die "no key created (--import=FILE uses an existing one)"
  apply_tty "$msg" \
    gpg --quick-generate-key "$uid" "$KEY_ALGO" cert "$MAIN_EXPIRY"
}

add_subkey() {
  local fpr msg="add a signing subkey ($KEY_ALGO, expires in $SUB_EXPIRY)"
  fpr=$(main_key)
  if [[ -z $fpr ]] && ((DRY_RUN)); then
    would "$msg"
    return 0
  fi
  [[ -n $fpr ]] || die "no usable main key for $EMAIL to add a subkey to"
  apply_tty "$msg" gpg --quick-add-key "$fpr" "$KEY_ALGO" sign "$SUB_EXPIRY"
}

# Write to a temporary name first, so a cancelled prompt leaves no partial
# backup behind.
_export_secret() { # fpr file
  (umask 077 && gpg --armor --export-secret-keys -- "$1" >"$2.part") || {
    rm -f -- "$2.part"
    return 1
  }
  mv -- "$2.part" "$2"
}

backup_key() {
  local fpr secret rev
  fpr=$(main_key)
  if [[ -z $fpr ]] && ((DRY_RUN)); then
    would "back up the keys to $(pretty "$KEY_BACKUP_DIR")"
    return 0
  fi
  [[ -n $fpr ]] || die "no usable main key for $EMAIL to back up"

  secret="$KEY_BACKUP_DIR/gpg-$fpr-secret.asc"
  rev="$KEY_BACKUP_DIR/gpg-$fpr.rev"
  [[ ! -e $secret ]] ||
    die "$secret already exists; move it away, then run this again"
  apply_tty "back up main key and subkeys → $secret" \
    _export_secret "$fpr" "$secret"

  if [[ -e $rev ]]; then
    skip "$rev already backed up"
  elif [[ -e $REVOCS_DIR/$fpr.rev ]]; then
    apply "back up revocation certificate → $rev" \
      install -m 600 "$REVOCS_DIR/$fpr.rev" "$rev"
  else
    warn "no revocation certificate for $fpr on this machine; keep the" \
      "one from your first backup"
  fi
}

setup_key() {
  step "Signing key"
  case $KEY_PLAN in
    use)
      skip "$EMAIL already has a signing key"
      return 0
      ;;
    import)
      import_key
      if ((DRY_RUN)) || [[ -n $(signing_key) ]]; then return 0; fi
      [[ -n $KEY_BACKUP_DIR ]] ||
        die "$(pretty "$IMPORT_FILE") has no usable signing subkey;" \
          "adding one needs --backup-dir=DIR"
      ;;
    create) create_main_key ;;
  esac
  add_subkey
  backup_key
}

# git_local_set KEY VALUE -- set KEY in ~/.gitconfig.local if it differs.
git_local_set() {
  local cur label
  cur=$(git config --file "$GIT_LOCAL" --get "$1" || true)
  label="$(pretty "$GIT_LOCAL") $1"
  if [[ $cur == "$2" ]]; then
    skip "$label = $2"
  else
    apply "$label: ${cur:-(unset)} → $2" \
      git config --file "$GIT_LOCAL" "$1" "$2"
  fi
}

configure_git() {
  step "Git signing"
  local key
  key=$(signing_key)
  if [[ -z $key ]] && ((DRY_RUN)); then
    would "turn on signing in $(pretty "$GIT_LOCAL") with the new key"
    return 0
  fi
  [[ -n $key ]] || die "no usable signing key for $EMAIL"

  ok "signing key for $EMAIL: $key"
  git_local_set user.signingkey "$key!"
  git_local_set commit.gpgsign true
  git_local_set tag.gpgSign true

  if git config --global --type=path --get-all include.path |
    grep -qxF "$GIT_LOCAL"; then
    ok "git reads $(pretty "$GIT_LOCAL")"
  else
    warn "git does not read $(pretty "$GIT_LOCAL"): add an [include]" \
      "for it to ~/.gitconfig"
  fi
}

print_next_steps() {
  if [[ $KEY_PLAN != create ]] || ((DRY_RUN)); then return 0; fi
  local fpr
  fpr=$(main_key)
  step "Next (manual)"
  info "add the public key to GitHub (user.email must be verified there):"
  detail "gh auth refresh -h github.com -s write:gpg_key"
  detail "gpg --armor --export $fpr | gh gpg-key add -"
  info "then test:"
  detail "git commit --allow-empty -m \"test signing\""
  detail "git log --show-signature -1"
}

main() {
  lib_init "Sign git commits with GPG" "$@"
  parse_args
  require_user
  require_cmd gpg git
  plan_key
  need_sudo

  install_packages
  link_configs
  setup_key
  configure_git
  print_next_steps
}

main "$@"
