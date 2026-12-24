# SSH

Provides for an easier use of [SSH][1] by setting up [_ssh-agent_][2].

## Settings

### Identities

To load multiple identities, add the following line to
_`${ZDOTDIR:-$HOME}/.zpreztorc`_:

```sh
zstyle ':prezto:module:ssh:load' identities 'id_rsa' 'id_dsa' 'id_github'
```

The names are relative to _`~/.ssh`_ and may be patterns, which should match
private keys only (a match ending in _`.pub`_ is ignored). Without this setting,
the files `ssh-add` loads by default are used: _`id_rsa`_, _`id_ecdsa`_,
_`id_ecdsa_sk`_, _`id_ed25519`_ and _`id_ed25519_sk`_.

### Passphrases

A starting shell never asks for a passphrase, neither in the terminal nor
through an askpass program. It compares the fingerprints of the identities above
with those in the agent and tries to load only the missing ones:

- With Apple's `ssh-add` on macOS, every key whose passphrase is in the login
  keychain is loaded, whether it is named in the setting or not.
- Whatever is still missing is loaded if it has no passphrase.
- An identity that needs a passphrase stays out of the agent.

To be asked for that passphrase by the first `ssh` that uses the key, and have
the key added to the agent then, add this to _`~/.ssh/config`_:

```
Host *
  AddKeysToAgent yes
```

On macOS, also add `UseKeychain yes` to have the passphrase kept in the keychain
(Apple's `ssh` only; others reject the option unless `IgnoreUnknown UseKeychain`
precedes it). To load a key without connecting anywhere, run
`ssh-add ~/.ssh/id_ed25519` yourself. Until one of the two has happened, agent
forwarding and programs that use only the agent do not have the key.

**On Linux, and with an `ssh-add` other than Apple's**, this differs from the
original Prezto, which asks for passphrases when a shell starts and the agent is
empty, and opens the program in `SSH_ASKPASS` if there is a display. Here,
nothing asks until the first `ssh` or your own `ssh-add`.

Further details:

- An identity removed with `ssh-add -d` is loaded again by the next shell if that
  is possible without a passphrase.
- A key without a _`.pub`_ file is recognized in the agent if it is in the
  OpenSSH format. An older encrypted PEM key is not, and every new shell tries to
  load it; create the file with `ssh-keygen -y` to avoid that.
- `ssh-add` loads a certificate (_`id_rsa-cert.pub`_) along with its key. A
  certificate renewed while the key is in the agent is not picked up; run
  `ssh-add` yourself.
- In an SSH session with a forwarded agent that already holds a key, nothing is
  added, so that the keys of the remote host do not end up in the agent of the
  machine you connected from.

## Tests

```sh
zsh modules/ssh/tests/run.zsh
```

The tests replace `ssh-add`, `ssh-keygen` and `ssh-agent` with stubs and do not
touch your agent, keys or keychain.

## Authors

_The authors of this module should be contacted via the [issue tracker][3]._

[Sorin Ionescu](https://github.com/sorin-ionescu)

[1]: https://www.openssh.com
[2]: https://www.openbsd.org/cgi-bin/man.cgi?query=ssh-agent&sektion=1
[3]: https://github.com/sorin-ionescu/prezto/issues
