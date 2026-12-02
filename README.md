# Chaosteil's Dotfiles

## Description

The configuration files of my machines, with the setup for a new one.

[nix](https://nixos.org/download/) applies everything. The header of
`nix/flake.nix` has the steps. The same flake serves macOS (nix-darwin
with home-manager) and Linux (home-manager for the user, and
[system-manager](https://github.com/numtide/system-manager) for the
system layer in `nix/system/`: GPU drivers, units and the firewall).

To set up a new Arch machine, see [`setup/arch-nix/`](setup/arch-nix/README.md).

## Layout

- `nix/`: the flake. `nix/hosts/` has one file for each machine.
  `nix/home/` has the home-manager modules, `nix/darwin/` the nix-darwin
  modules and `nix/system/` the system-manager modules.
- `agents/`: the instructions, hooks and skills for the coding agents.
  home-manager links them into `~/.agents`, `~/.claude`, `~/.codex` and
  `~/.gemini`.
- `setup/arch-nix/`: the Arch packages that the nix layers need, and the
  install script.
- The other directories hold the configuration of one program each, for
  example `fish/` and `nvim/`. Each one mirrors the home directory.
  home-manager links the files from `nix/home/`.

## Coding agents

Codex is the default in Fish, Zsh, and Neovim. For a machine that uses
Claude, add `defaultAgent = "claude";` to its file in `nix/hosts/`.
Apply the new configuration with the usual Home Manager or nix-darwin
command in [the flake](nix/flake.nix).

```sh
agent 'Explain this change'
slop 'Explain this change'
agent --agent claude 'Explain this change'
slop --agent claude 'Explain this change'
agent --agent claude -- --agent implementer 'Implement the approved plan'
```

With Codex, both commands use the same approval configuration as direct
`codex` launches. The guardian reviews eligible requests to leave the
sandbox. [Codex auto-review](https://learn.chatgpt.com/docs/sandboxing/auto-review)

With Claude, `slop` requests Claude's `auto` permission mode and passes
through CLI errors. If auto mode is unavailable, Claude starts in Manual
mode. Use Claude's mode indicator or `/permissions` to see the active mode.
[Claude permission modes](https://code.claude.com/docs/en/permission-modes)

Codex uses the Sol `implementer` for approved plans. Claude uses its own
`implementer`. The Codex rule permits `jj workspace add -r <base> -- <path>`
with `default@` or `default@-` as the base. See the
[shared agent instructions](agents/AGENTS.md).

### Neovim

Open chat with `:CodeCompanionChat`. Press `ga` in a new chat to select
Codex or Claude Code. Select text and use `:CodeCompanion` for inline edits.
Codex reuses a working ChatGPT sign-in. If the installed CodeCompanion
revision differs from the lock file, use `:Lazy restore codecompanion.nvim`
and restart Neovim. Copilot supplies automatic completion.
[CodeCompanion documentation](https://github.com/olimorris/codecompanion.nvim/blob/f52f9cadc668620e6e95e5d5b59240535bf5474d/doc/codecompanion.txt)

The Codex adapter uses its own sandbox and approval mode. Its default
mode uses auto-review. The adapter uses the current project as its
workspace root. It starts with network access off. Use `:CodexTerminal`
for a native session with the managed write roots, network access, and
guardian. [Codex adapter modes](https://github.com/agentclientprotocol/codex-acp/blob/v2.8.0/src/AgentMode.ts)

### Desktop and remote control

Open ChatGPT from the applications menu to use Codex on Linux or macOS.
The `chatgpt` package contains the official OpenAI desktop app. Linux
also accepts `codex:` links.
[Linux desktop app](https://learn.chatgpt.com/docs/linux/linux-app) ·
[Package sources](https://github.com/NixOS/nixpkgs/blob/619c39f6eac5d1ed6b8f073a9414baf7034b2356/pkgs/by-name/ch/chatgpt/source.json)

Home Manager enables remote control for the managed Codex daemon.
To start that daemon, use `codex remote-control start`. If you need a
manual pairing code, use `codex remote-control pair`.
[Codex remote control](https://learn.chatgpt.com/docs/developer-commands?surface=cli#cli-codex-remote-control)

### Pull request reviews

Chaoshub uses Open Code Review or PR-Agent for Rex pull request reviews.
A native Codex backend requires a change in Chaoshub.
[Chaoshub review backends](https://github.com/chaosteil/chaoshub/blob/1c1eb9d743affe8f8d5fe02389fd0125a87cc521/docs/review-agents.md)

## Screenshot

![environment!](./screenshot.png)
![linux environment!](./linuxscreen.png)
