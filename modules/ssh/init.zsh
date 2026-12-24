#
# Provides for an easier use of SSH by setting up ssh-agent.
#
# Authors:
#   Sorin Ionescu <sorin.ionescu@gmail.com>
#

# Return if requirements are not found.
if (( ! $+commands[ssh-agent] )); then
  return 1
fi

# Set the path to the SSH directory.
_ssh_dir="$HOME/.ssh"

# Set the path to the environment file if not set by another module.
_ssh_agent_env="${_ssh_agent_env:-${XDG_CACHE_HOME:-$HOME/.cache}/prezto/ssh-agent.env}"

# Set the path to the persistent authentication socket if not set by another module.
_ssh_agent_sock="${_ssh_agent_sock:-${XDG_CACHE_HOME:-$HOME/.cache}/prezto/ssh-agent.sock}"

# Start ssh-agent if not started.
if [[ ! -S "$SSH_AUTH_SOCK" ]]; then
  # Export environment variables.
  source "$_ssh_agent_env" 2> /dev/null

  # Start ssh-agent if not started.
  if ! ps -U "$LOGNAME" -o pid,ucomm | grep -q -- "${SSH_AGENT_PID:--1} ssh-agent"; then
    mkdir -p "$_ssh_agent_env:h"
    eval "$(print -l "${(@)${(f)"$(ssh-agent)"}:#echo *}" | tee "$_ssh_agent_env")"
  fi
fi

# Create a persistent SSH authentication socket.
if [[ -S "$SSH_AUTH_SOCK" && "$SSH_AUTH_SOCK" != "$_ssh_agent_sock" ]]; then
  mkdir -p "$_ssh_agent_sock:h"
  ln -sf "$SSH_AUTH_SOCK" "$_ssh_agent_sock.$$"
  mv -f "$_ssh_agent_sock.$$" "$_ssh_agent_sock"
  export SSH_AUTH_SOCK="$_ssh_agent_sock"
fi

# Load the identities the agent lacks, without ever asking for a passphrase.
#
# Dozens of shells may start at the same moment (tmux restoring its panes after
# a reboot). A passphrase typed into one of them does not release the others,
# which then never reach their first prompt. An identity that cannot be loaded
# silently is therefore left to the first ssh that needs it (AddKeysToAgent in
# ssh_config).
function _ssh_load_identities {
  emulate -L zsh
  setopt EXTENDED_GLOB

  local agent_list identity key_type key_blob rest line
  local -a patterns identities missing public_keys
  local -A fingerprints
  local -i agent_status index

  agent_list="$(ssh-add -l 2> /dev/null < /dev/null)"
  agent_status=$?

  # 1 is an agent without identities, 2 an agent out of reach.
  (( agent_status > 1 )) && return

  # sshd sets SSH_AUTH_SOCK but not SSH_AGENT_PID when it forwards an agent.
  # Topping up one that is in use would hand this host's keys to the machine the
  # user connected from.
  if (( agent_status == 0 )) && [[ -n "$SSH_CONNECTION" && -z "$SSH_AGENT_PID" ]]; then
    return
  fi

  zstyle -a ':prezto:module:ssh:load' identities 'patterns'
  if (( ! $#patterns )); then
    # The files ssh-add loads when it is given none.
    patterns=(id_rsa id_ecdsa id_ecdsa_sk id_ed25519 id_ed25519_sk)
  fi

  # A pattern such as id_* also matches the public halves.
  identities=("$1"/${^~patterns}(N))
  identities=(${(u)identities:#*.pub})

  # A single ssh-keygen covers every .pub file. It skips lines it cannot parse,
  # so the comment is replaced by an index that tells whose fingerprint it is.
  for (( index = 1; index <= $#identities; index++ )); do
    identity="$identities[index]"
    if [[ -r "$identity.pub" ]] && read -r key_type key_blob rest < "$identity.pub"; then
      public_keys+=("$key_type $key_blob $index")
    else
      # Only the OpenSSH key format has a readable public part. An encrypted PEM
      # key yields nothing, and counts as missing.
      line="$(ssh-keygen -lf "$identity" 2> /dev/null < /dev/null)"
      fingerprints[$identity]="${${line#* }%% *}"
    fi
  done
  if (( $#public_keys )); then
    for line in ${(f)"$(print -rl -- $public_keys | ssh-keygen -lf - 2> /dev/null)"}; do
      line="${line#* }"
      fingerprints[$identities[${${line#* }%% *}]]="${line%% *}"
    done
  fi

  _ssh_find_missing
  (( agent_status == 0 && ! $#missing )) && return

  # Apple's ssh-add keeps passphrases in the login keychain. This loads every
  # key that has one there, never prompts, and exits 0 even if there was none.
  if [[ "$OSTYPE" == darwin* && "$commands[ssh-add]" == /usr/bin/ssh-add ]]; then
    ssh-add --apple-load-keychain > /dev/null 2>&1 < /dev/null
    agent_list="$(ssh-add -l 2> /dev/null < /dev/null)"
    _ssh_find_missing
  fi

  # What remains can only be loaded if it has no passphrase. Neither stdin from
  # /dev/null nor SSH_ASKPASS_REQUIRE=never prevents the prompt: ssh-add then
  # opens /dev/tty. Forcing an askpass program that fails does. OpenSSH before
  # 8.4 ignores SSH_ASKPASS_REQUIRE, but uses askpass if DISPLAY is set and stdin
  # is not a terminal.
  if (( $#missing )); then
    DISPLAY="${DISPLAY:-none}" SSH_ASKPASS="${commands[false]:-/bin/false}" \
      SSH_ASKPASS_REQUIRE=force ssh-add $missing > /dev/null 2>&1 < /dev/null
  fi
}

# Sets the caller's 'missing' from its 'identities', 'fingerprints' and
# 'agent_list'.
function _ssh_find_missing {
  # A certificate is listed under the fingerprint of its key, but does not stand
  # in for it on a server that knows only the key.
  local -a held=(${${${(f)agent_list}:#*-CERT\)}#* })
  held=(${held%% *})

  missing=()
  for identity in $identities; do
    (( ${held[(Ie)${fingerprints[$identity]:-unknown}]} )) || missing+=("$identity")
  done
}

_ssh_load_identities "$_ssh_dir"

# Clean up.
unfunction _ssh_{load_identities,find_missing}
unset _ssh_dir _ssh_agent_{env,sock}
