#!/usr/bin/env zsh
#
# Tests which identities the ssh module loads at startup, and that it never waits
# for a passphrase. Needs no ssh-agent, key or keychain: ssh-add, ssh-keygen and
# ssh-agent are stubs, and HOME is a temporary directory.
#
# Usage: zsh modules/ssh/tests/run.zsh [init.zsh]
#
# With an argument, another version of the module is tested instead.
#

emulate -R zsh
setopt EXTENDED_GLOB
zmodload zsh/net/socket zsh/zselect || exit 1

typeset init="${1:-${0:A:h:h}/init.zsh}"
init="${init:A}"
typeset root="$(mktemp -d "${TMPDIR:-/tmp}/ssh-test.XXXXXX")" || exit 1
# zsh does not hash commands in a PATH entry containing '..', and would find the
# real ssh-add instead of the stub.
root="${root:A}"
typeset stubs="$root/stubs"
typeset -i time_limit=5 failures=0
trap 'rm -rf -- "$root"' EXIT

mkdir -p "$stubs"

# The agent is the directory $FAKE/agent, one file per "fingerprint type". The
# keychain is $FAKE/keychain, one identity per line.
cat > "$stubs/ssh-add" <<'STUB'
#!/usr/bin/env zsh
print -r -- "ssh-add ${(j: :)@:t}" >> "$FAKE/log"
[[ -e "$FAKE/agent" ]] || exit 2

function add {
  local key type
  read -r key < "$1"
  : > "$FAKE/agent/$key (ED25519)"
}

case "$1" in
  (-l)
    held=("$FAKE"/agent/*(N:t))
    (( $#held )) || { print 'The agent has no identities.'; exit 1 }
    print -rl -- "256 SHA256:"${^${held/ / a comment }}
    ;;
  (--apple-load-keychain)
    [[ "$OSTYPE_FAKE" == darwin* ]] || exit 1
    while read -r name; do add "$HOME/.ssh/$name"; done < "$FAKE/keychain"
    ;;
  (*)
    # As ssh-add does when it is given no file.
    (( $# )) || set -- "$HOME"/.ssh/id_(rsa|ed25519)(N)
    for file; do
      [[ -r "$file" ]] || continue
      if [[ "$(<"$file")" == *encrypted* ]]; then
        # Any other combination ends in a prompt, on /dev/tty or in a window.
        if [[ "$SSH_ASKPASS_REQUIRE" != force || "$SSH_ASKPASS" != */false ]]; then
          print -r -- "PROMPT $file:t" >> "$FAKE/log"
          print $$ >> "$FAKE/waiting"
          exec sleep 60
        fi
      else
        add "$file"
      fi
    done
    ;;
esac
STUB

cat > "$stubs/ssh-keygen" <<'STUB'
#!/usr/bin/env zsh
print -r -- "ssh-keygen ${(j: :)@:t}" >> "$FAKE/log"
[[ "$1" == -lf ]] || exit 1
if [[ "$2" == - ]]; then
  while read -r type key comment; do
    [[ "$type" == ssh-* ]] && print -r -- "256 SHA256:$key $comment (ED25519)"
  done
else
  [[ "$(<"$2")" == *PEM* ]] && exit 255
  read -r key < "$2"
  print -r -- "256 SHA256:$key no comment (ED25519)"
fi
STUB

cat > "$stubs/ssh-agent" <<'STUB'
#!/usr/bin/env zsh
print -r -- ssh-agent >> "$FAKE/log"
print -r -- "SSH_AUTH_SOCK=$FAKE/sock; export SSH_AUTH_SOCK;"
print -r -- "SSH_AGENT_PID=1; export SSH_AGENT_PID;"
print -r -- "echo Agent pid 1;"
STUB
chmod +x "$stubs"/*

# One shell starting up. The module recognises Apple's ssh-add by its path, which
# is therefore faked; the function keeps the real one from being run.
cat > "$root/shell.zsh" <<'SHELL'
path=("$STUBS" $path)
if [[ "$APPLE" == yes ]]; then
  function ssh-add { "$STUBS/ssh-add" "$@" }
  commands[ssh-add]=/usr/bin/ssh-add
fi
OSTYPE="$OSTYPE_FAKE"
(( $#IDENTITIES )) && zstyle ':prezto:module:ssh:load' identities ${=IDENTITIES}
function pmodload_like { source "$INIT" }
pmodload_like
print -r -- "returned $?" >> "$FAKE/log"
SHELL

# identity NAME [encrypted] [PEM] [nopub]
function identity {
  rm -f "$fake/home/.ssh/$1.pub"
  print -rl -- "key-$1" "${@:2}" > "$fake/home/.ssh/$1"
  (( ${@[(I)nopub]} )) || print -r -- "ssh-ed25519 key-$1 a comment" > "$fake/home/.ssh/$1.pub"
}

function holds { local name; for name; do : > "$fake/agent/key-$name (ED25519)"; done }
function keychain { print -rl -- "$@" > "$fake/keychain" }

# Starts a case: a clean HOME, two encrypted identities, an empty agent.
function begin {
  title="$1"
  problems=()
  fake="$root/$(( ++number ))"
  mkdir -p "$fake/home/.ssh" "$fake/agent"
  : > "$fake/log"
  : > "$fake/keychain"
  zsocket -l "$fake/sock" && exec {REPLY}>&-
  identity id_rsa encrypted
  identity id_ed25519 encrypted
  environment=(
    HOME="$fake/home" LOGNAME="${LOGNAME:-$(id -un)}" PATH="$PATH" TERM=dumb
    XDG_CACHE_HOME="$fake/cache" SSH_AUTH_SOCK="$fake/sock"
    FAKE="$fake" STUBS="$stubs" INIT="$init"
    IDENTITIES='id_rsa id_ed25519' APPLE=yes OSTYPE_FAKE=darwin25.0
  )
}

# Runs COUNT shells at once and kills those still running at the time limit.
function start {
  local -a pids returned
  local -i deadline=$(( SECONDS + time_limit ))
  repeat ${1:-1}; do
    env -i $environment zsh -f "$root/shell.zsh" < /dev/null >> "$fake/output" 2>&1 &
    pids+=($!)
  done
  while (( $#pids )); do
    pids=(${(f)"$(for pid in $pids; do kill -0 $pid 2> /dev/null && print $pid; done)"})
    if (( SECONDS >= deadline && $#pids )); then
      problems+=("$#pids shell(s) still waiting after ${time_limit}s")
      kill -KILL $pids $(cat "$fake/waiting")
      break
    fi
    zselect -t 5
  done 2> /dev/null
  wait 2> /dev/null
  log=("${(@f)$(<"$fake/log")}")
  returned=(${(M)log:#returned 0})
  (( $#returned == ${1:-1} )) || problems+=("$#returned of ${1:-1} shell(s) got past the module")
  [[ -s "$fake/output" ]] && problems+=("printed: $(<"$fake/output")")
  (( ${log[(I)PROMPT*]} )) && problems+=("asked for a passphrase")
}

function expect_agent {
  local -a held=("$fake"/agent/*(N:t)) wanted=(${(o)@})
  held=(${(o)${held#key-}%% *})
  [[ "$held" == "$wanted" ]] || problems+=("agent holds '$held', not '$wanted'")
}

# The files ssh-add was asked to add, over all calls.
function expect_attempted {
  local -a calls=(${${(M)log:#ssh-add*}#ssh-add}) wanted=(${(o)@})
  calls=(${(ou)=calls:# -*})
  [[ "$calls" == "$wanted" ]] || problems+=("tried to add '$calls', not '$wanted'")
}

function expect_calls {
  local -a calls=(${(M)log:#$~1})
  (( $#calls <= $2 )) || problems+=("'$1' ran $#calls times, more than $2")
}

function finish {
  if (( $#problems )); then
    print -r -- "FAIL  $title"
    print -rl -- "      "$^problems
    (( failures++ ))
  else
    print -r -- "ok    $title"
  fi
}

typeset title fake
typeset -i number
typeset -a problems environment log

begin 'empty agent, keychain supplies both: both loaded'
keychain id_rsa id_ed25519
start; expect_agent id_rsa id_ed25519; expect_attempted; finish

begin 'empty agent, keychain supplies one: the other is tried silently'
keychain id_ed25519
start; expect_agent id_ed25519; expect_attempted id_rsa; finish

begin 'empty agent, keychain supplies one: the other loads if it has no passphrase'
keychain id_ed25519; identity id_rsa
start; expect_agent id_rsa id_ed25519; finish

begin 'empty agent, empty keychain: nothing waits'
start; expect_agent; expect_attempted id_rsa id_ed25519; finish

begin 'agent holds one of two, keychain has the other: it is loaded'
holds id_ed25519; keychain id_rsa
start; expect_agent id_rsa id_ed25519; expect_attempted; finish

begin 'agent holds one of two, no passphrase needed: only the other is added'
holds id_ed25519; identity id_rsa; identity id_ed25519
start; expect_agent id_rsa id_ed25519; expect_attempted id_rsa; finish

begin 'agent holds both: nothing is added, at most one ssh-add and one ssh-keygen run'
holds id_rsa id_ed25519
start; expect_agent id_rsa id_ed25519
expect_calls 'ssh-add*' 1; expect_calls 'ssh-keygen*' 1; finish

begin 'no .pub file, agent holds the key: nothing is added'
rm "$fake/home/.ssh/id_rsa.pub"; holds id_rsa id_ed25519
start; expect_calls 'ssh-add*' 1; finish

begin 'no .pub file, agent lacks the key: it is added'
identity id_rsa nopub; holds id_ed25519
start; expect_agent id_rsa id_ed25519; expect_attempted id_rsa; finish

begin 'no .pub file, encrypted PEM key: tried silently'
identity id_rsa encrypted PEM nopub; holds id_ed25519
start; expect_agent id_ed25519; expect_attempted id_rsa; finish

begin 'unreadable .pub file does not shift the other fingerprints'
print 'not a key' > "$fake/home/.ssh/id_rsa.pub"; holds id_ed25519
start; expect_attempted id_rsa; finish

begin 'agent holds only the certificate: the key is added'
identity id_rsa; holds id_ed25519; : > "$fake/agent/key-id_rsa (RSA-CERT)"
start; expect_attempted id_rsa; finish

begin 'pattern: matches private keys only'
environment+=(IDENTITIES='id_*'); holds id_ed25519; identity id_rsa
start; expect_agent id_rsa id_ed25519; expect_attempted id_rsa; finish

begin 'configured identity without a file: ignored'
environment+=(IDENTITIES='id_ed25519 id_absent'); holds id_ed25519
start; expect_calls 'ssh-add*' 1; finish

begin 'no identities configured: the default files are used'
environment+=(IDENTITIES=); identity id_rsa; holds id_ed25519; identity id_other
start; expect_agent id_rsa id_ed25519; expect_attempted id_rsa; finish

begin 'other ssh-add on macOS: keychain not used, nothing waits'
environment+=(APPLE=no); keychain id_rsa id_ed25519; identity id_ed25519
start; expect_agent id_ed25519; expect_calls '*keychain*' 0; finish

begin 'Linux, empty agent: nothing waits'
environment+=(APPLE=no OSTYPE_FAKE=linux-gnu); identity id_ed25519
start; expect_agent id_ed25519; expect_attempted id_rsa id_ed25519; finish

begin 'Linux, askpass program configured: it is not opened'
environment+=(APPLE=no OSTYPE_FAKE=linux-gnu DISPLAY=:0 SSH_ASKPASS=/bin/sh SSH_ASKPASS_REQUIRE=prefer)
start; expect_agent; finish

begin 'agent started by the module: identities are loaded into it'
environment+=(SSH_AUTH_SOCK= APPLE=no OSTYPE_FAKE=linux-gnu); identity id_rsa; identity id_ed25519
start; expect_calls ssh-agent 1; expect_agent id_rsa id_ed25519; finish

begin 'forwarded agent in use: no key of this host is added'
environment+=(SSH_CONNECTION='192.0.2.1 1 192.0.2.2 22' APPLE=no); holds id_ed25519; identity id_rsa
start; expect_agent id_ed25519; expect_attempted; finish

begin 'agent out of reach: nothing is tried'
rmdir "$fake/agent"
start; expect_calls 'ssh-add*' 1; finish

begin 'sixteen shells at once: same result, nothing waits'
keychain id_ed25519
start 16; expect_agent id_ed25519; finish

print
if (( failures )); then
  print -r -- "$failures of $number failed"
  exit 1
fi
print -r -- "$number passed"
