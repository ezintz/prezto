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

A starting shell compares the fingerprints of the identities above with those in
the agent and loads only the missing ones. Those without a passphrase are loaded
silently. For the others, it depends on the `ssh-add` found first in `$PATH`.

**On Linux, and with an `ssh-add` other than Apple's** (such as Homebrew's
OpenSSH on macOS), the shell asks for the passphrases: in the terminal, or
through the program in `SSH_ASKPASS` if there is a display or
`SSH_ASKPASS_REQUIRE` is `force`.

- If several shells start at once, only one asks. The others go on without the
  key, which they can use as soon as the passphrase has been entered, since they
  share the agent. No other shell asks while that prompt is open.
- If you decline, the next shell asks again, even if the agent holds other keys.
  List only the identities you want in the agent in the setting above.
- A shell that is not interactive, or has neither a terminal nor an askpass
  program, does not ask.
- If zsh was built without its `zsh/system` module, every shell asks for itself.

**With Apple's `ssh-add` on macOS**, a starting shell never asks. Every key whose
passphrase is in the login keychain is loaded, whether it is named in the setting
or not; any other key that needs a passphrase stays out of the agent. To be asked
by the first `ssh` that uses the key, and have the key added to the agent and its
passphrase to the keychain, add this to _`~/.ssh/config`_:

```
Host *
  AddKeysToAgent yes
  UseKeychain yes
```

To load a key without connecting anywhere, run
`ssh-add --apple-use-keychain ~/.ssh/id_ed25519`. Until one of the two has
happened, agent forwarding and programs that use only the agent do not have the
key.

Further details:

- An identity removed with `ssh-add -d` is loaded again by the next shell if that
  is possible without a passphrase.
- A key without a _`.pub`_ file is recognized in the agent if it is in the
  OpenSSH format. An older encrypted PEM key is not, so its passphrase is asked for
  only while the agent is empty; create the file with `ssh-keygen -y` to avoid
  that.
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
touch your agent, keys or keychain. They need zsh 5.4 or later; the module does
not.

## Authors

_The authors of this module should be contacted via the [issue tracker][3]._

[Sorin Ionescu](https://github.com/sorin-ionescu)

[1]: https://www.openssh.com
[2]: https://www.openbsd.org/cgi-bin/man.cgi?query=ssh-agent&sektion=1
[3]: https://github.com/sorin-ionescu/prezto/issues
