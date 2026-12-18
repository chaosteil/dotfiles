{
  config,
  inputs,
  lib,
  pkgs,
  user,
  standalone,
  link,
  namedPackages,
  ...
}:

let
  # The instructions for every coding agent. Each harness reads the same
  # file through its own link.
  agentInstructions = link "agents/AGENTS.md";
  workspaceRoot = "${config.home.homeDirectory}/code/workspaces";
  kache = lib.getExe pkgs.kache;

  # The name that programs.claude-code gives to its settings file.
  claudeSettings = "${config.programs.claude-code.configDir}/settings.json";

  agentLaunchers =
    map
      (
        name:
        pkgs.writeShellScriptBin name ''
          exec ${pkgs.bash}/bin/bash ${../../agents/bin/agent} ${name} ${config.local.defaultAgent} "$@"
        ''
      )
      [
        "agent"
        "slop"
      ];

  codexHooks = pkgs.writeText "codex-hooks.json" (
    builtins.toJSON {
      hooks = import ./codex-hooks.nix {
        inherit lib;
        bin = "${config.home.profileDirectory}/bin";
      };
    }
  );

  symposiumConfigSource = pkgs.writeText "symposium-config.toml" "auto-update = \"off\"\n";
  symposiumCodexHooks = pkgs.runCommandLocal "symposium-codex-hooks.json" { } ''
    export HOME="$TMPDIR/home"
    export XDG_CONFIG_HOME="$HOME/.config"
    mkdir -p "$XDG_CONFIG_HOME/symposium"
    install -m 644 ${symposiumConfigSource} "$XDG_CONFIG_HOME/symposium/config.toml"
    ${lib.getExe pkgs.symposium} init --add-agent codex --hook-scope global
    cp "$HOME/.codex/hooks.json" "$out"
  '';

  skills = {
    simple-english = "${inputs.skill-simple-english}/skills/simple-english";
    jujutsu = "${inputs.skill-jujutsu}/jujutsu";
    bevy = "${inputs.skill-bevy}/plugins/tsal/skills/bevy";
    frontend-slides = "${inputs.skill-frontend-slides}/plugins/frontend-slides/skills/frontend-slides";
    jujutsu-stacks = ../../agents/skills/jujutsu-stacks;
    jujutsu-workspaces = ../../agents/skills/jujutsu-workspaces;
    rex-diagram = ../../agents/skills/rex-diagram;
    rex-codeview = "${inputs.codeview}/skills/rex-codeview";
  };
in
{
  # Symlink into the repository.
  _module.args.link =
    path: config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/dotfiles/${path}";

  programs.home-manager.enable = standalone;

  home.username = user;
  home.homeDirectory =
    if pkgs.stdenv.hostPlatform.isDarwin then "/Users/${user}" else "/home/${user}";

  # The Home Manager release that this configuration follows. Read the
  # release notes before you change it.
  home.stateVersion = "26.05";

  # The package names are in packages.nix. The rust toolchain is not a
  # plain nixpkgs name, so it stays here.
  home.packages = [
    (pkgs.rust-bin.stable.latest.default.override {
      extensions = [
        "rust-src"
        "rust-analyzer"
      ];
    })
    pkgs.program-status
    # The agent hooks run these from the profile, see codex-hooks.nix.
    pkgs.agent-neighbours
    pkgs.codex-session-start
    pkgs.codex-program-status
    pkgs.agent-panes
    pkgs.codeview-zoom
    pkgs.rex-diagram
  ]
  ++ agentLaunchers
  ++ namedPackages (import ./packages.nix ++ config.local.apps);

  programs.cargo = {
    enable = true;
    package = null; # rust-bin already supplies Cargo.
    settings = {
      build.rustc-wrapper = kache;
      # Native tests share compiler slots across concurrent workspaces.
      target.${pkgs.stdenv.hostPlatform.rust.rustcTarget}.runner = "${kache} test-runner";
      # Match kache init for native dependencies without changing cross compilers.
      env = {
        HOST_CC = "${kache} cc";
        HOST_CXX = "${kache} c++";
        CC_KNOWN_WRAPPER_CUSTOM = "kache";
      };
    };
  };

  # init.lua of Rex loads the chaoshub action from here.
  xdg.dataFile."chaoshub/rex/chaoshub.lua".source = "${inputs.chaoshub}/contrib/rex/chaoshub.lua";

  xdg.configFile = {
    "home-manager".source = link "nix";
    "fish/config.fish".enable = false;

    "kache/config.toml".source = (pkgs.formats.toml { }).generate "kache.toml" {
      cache = {
        # Split the usual 5% disk budget between interactive builds and Codex.
        local_max_share = 2;
        gc_max_age_hours = 30 * 24;
        auto_clean_unused_units_days = 30;
        # Switching branches can bring back an older Cargo.lock.
        auto_clean_outdated_units = false;
        # Keep whole target directories. Some also contain captures and release ZIPs.
        auto_clean_orphaned_targets = false;
        auto_clean_idle_targets_days = 0;
        auto_recover_targets = false;
      };
    };

    "atuin".source = link "atuin/.config/atuin";
    "fish".source = link "fish/.config/fish";
    "nvim".source = link "nvim/.config/nvim";
    # Separate links, because linux.nix adds ghostty/local.conf.
    "ghostty/config".source = link "ghostty/.config/ghostty/config";
    "ghostty/shaders".source = link "ghostty/.config/ghostty/shaders";
    "zellij".source = link "zellij/.config/zellij";
    # The Rex server on Linux reads it too.
    "rex".source = link "rex/.config/rex";
    # Rex plugins. Not in ~/.config/rex, which links to this repository.
    "rex-plugins/rex-thumbs".source = inputs.rex-thumbs;
    "opencode/AGENTS.md".source = agentInstructions;

    # jj reads config.toml first and then conf.d/*.toml in name order. The
    # repository keeps config.toml, and this module writes the identity into
    # conf.d. A value in conf.d wins. Each entry is a separate link, because
    # a link of the whole directory has no space for the generated file.
    "jj/config.toml".source = link "jj/.config/jj/config.toml";
    "jj/conf.d/10-identity.toml".source = (pkgs.formats.toml { }).generate "jj-identity.toml" (
      let
        prefix = config.local.bookmarkPrefix;
      in
      {
        user = {
          name = config.local.fullName;
          email = config.local.email;
        };
        templates.git_push_bookmark = ''"${prefix}/" ++ change_id.short()'';
        # Only the bookmarks under "<prefix>/upstream/" are immutable.
        revset-aliases."immutable_heads()" =
          "builtin_immutable_heads() | (bookmarks(glob:'${prefix}/upstream/*'))";
      }
      # Only add this section if we have a signingKey.
      // lib.optionalAttrs (config.local.signingKey != null) {
        # Sign on push only (revsets.git-sign-on-push), so Secretive asks once per push.
        signing = {
          backend = "ssh";
          behavior = "drop";
          key = config.local.signingKey;
        };
        # In an SSH session, sign with the first key of the forwarded agent.
        # The shell writes it at login (see fish/.config/fish/conf.d/50-secretive.fish).
        "--scope" = [
          {
            "--when".environments = [ "SSH_CONNECTION" ];
            signing.key = "~/.ssh/forwarded-signing.pub";
          }
        ];
      }
    );
  };

  home.file = {
    # Claude Code imports the instructions from ~/.agents, see
    # programs.claude-code below.
    ".agents/AGENTS.md".source = agentInstructions;
    ".codex/AGENTS.md".source = agentInstructions;
    ".gemini/AGENTS.md".source = agentInstructions;
    ".claude/skills/program-status".source = link "agents/claude/plugins/program-status";
    ".gitconfig".source = link "git/.gitconfig";
    ".gitignore_global".source = link "git/.gitignore_global";
    ".oh-my-zsh".source = link "zsh/.oh-my-zsh";
    ".config/starship.toml".source = link "starship/.config/starship.toml";
    ".config/starship-jj".source = link "starship/.config/starship-jj";
    ".tmux.conf".source = link "tmux/.tmux.conf";

    ".tmux/plugins/tmux-cpu".source = "${pkgs.tmuxPlugins.cpu}/share/tmux-plugins/cpu";
    ".tmux/plugins/tmux-sensible".source = "${pkgs.tmuxPlugins.sensible}/share/tmux-plugins/sensible";
    ".tmux/plugins/tmux-pain-control".source =
      "${pkgs.tmuxPlugins.pain-control}/share/tmux-plugins/pain-control";
    ".tmux/plugins/tmux-nova".source = "${pkgs.tmuxPlugins.tmux-nova}/share/tmux-plugins/tmux-nova";
    ".zshenv".source = link "zsh/.zshenv";
    ".zshrc".source = link "zsh/.zshrc";

    # The agentHooks activation writes this file.
    "${claudeSettings}".enable = false;
  }
  # Codex, Gemini CLI, OpenCode, Copilot CLI, and Cursor read the skills
  # in ~/.agents/skills. Each skill is one link to its directory.
  // lib.mapAttrs' (
    name: source: lib.nameValuePair ".agents/skills/${name}" { inherit source; }
  ) skills;

  programs.codex = {
    enable = true;
    # Codex keeps the trust of each hook in config.toml, so the file must
    # stay writable.
    mutableSettings = true;
    rules.jj-workspaces = ../../agents/codex/jj-workspaces.rules;
    settings = {
      # Nix installs and updates Codex.
      check_for_update_on_startup = false;
      features.daemon_auto_start = true;
      # Commands can write to the folder of the session and to the
      # workspaces of AGENTS.md, and can use the network, for example to
      # push. Other writes still ask first.
      sandbox_mode = "workspace-write";
      approval_policy = "on-request";
      approvals_reviewer = "auto_review";
      sandbox_workspace_write = {
        network_access = true;
        writable_roots = [ workspaceRoot ];
      };
      # Sandboxed sessions share a writable store, separate from shell builds.
      # Cargo keeps the default target directory in each checkout.
      shell_environment_policy.set = {
        KACHE_CACHE_DIR = "${workspaceRoot}/.kache";
        # The daemon needs a private socket directory in the sandbox.
        KACHE_RUNTIME_DIR = "${workspaceRoot}/.kache-runtime";
        KACHE_MAX_SHARE = "3";
      };
    };
  };

  # Claude Code reads only ~/.claude/skills. The module makes one link
  # for each skill, so unmanaged skills can stay in the same directory.
  programs.claude-code = {
    enable = true;

    # Claude Code reads CLAUDE.md, not AGENTS.md. Here we force it.
    context = ''
      @${config.home.homeDirectory}/.agents/AGENTS.md
    '';

    inherit skills;

    hooksDir = ../../agents/claude/hooks;

    settings =
      let
        hook = name: {
          hooks = [
            {
              type = "command";
              command = "${config.home.homeDirectory}/.claude/hooks/${name}";
            }
          ];
        };
        # Keep the Rex layout: subagent panes and repo columns.
        panes = extra: {
          hooks = [
            (
              {
                type = "command";
                command = "${lib.getExe pkgs.agent-panes} hook claude";
              }
              // extra
            )
          ];
        };
      in
      {
        model = "claude-opus-5-5[1m]";
        effortLevel = "xhigh";
        modelSettings."claude-opus-5-5".effortLevel = "high";
        theme = "dark";
        agentPushNotifEnabled = true;
        remoteControlAtStartup = true;
        skipDangerousModePermissionPrompt = true;
        enabledPlugins = {
          "rust-analyzer-lsp@claude-plugins-official" = true;
          "pyright-lsp@claude-plugins-official" = true;
        };

        env.CLAUDE_CODE_SUBAGENT_MODEL = "opus";

        attribution = {
          commit = "";
          pr = "";
          sessionUrl = false;
        };

        hooks = {
          # Tell Claude when other agents work in the same repository.
          SessionStart = [
            (hook "session-start.sh" // { matcher = "startup|resume"; })
            (panes { async = true; })
          ];
          PostToolUse = [
            # Let the codeview review fill the Rex window.
            {
              matcher = "Bash";
              hooks = [
                {
                  type = "command";
                  command = lib.getExe pkgs.codeview-zoom;
                }
              ];
            }
            (panes { async = true; })
          ];
          UserPromptSubmit = [ (panes { async = true; }) ];
          SubagentStart = [ (panes { timeout = 5; }) ];
          SubagentStop = [ (panes { timeout = 5; }) ];
          SessionEnd = [ (panes { async = true; }) ];
          # A worktree in a jj repository is a jj workspace.
          WorktreeCreate = [ (hook "worktree-create.sh") ];
          WorktreeRemove = [ (hook "worktree-remove.sh") ];
        };
      };
  };

  # Symposium adds its own hooks to the Claude Code settings, so the file
  # must be a normal file. Write the generated settings, then let
  # Symposium add its hooks.
  home.activation.agentHooks =
    let
      symposiumConfig = "${config.xdg.configHome}/symposium/config.toml";
    in
    lib.hm.dag.entryAfter [ "linkGeneration" "codexMutableSettings" ] ''
      run mkdir -p "$HOME/.claude"
      run install -m 644 ${config.home.file.${claudeSettings}.source} "$HOME/.claude/settings.json"

      # The hooks that Claude starts find the symposium config through
      # XDG_CONFIG_HOME. The activation can have no value for it.
      export XDG_CONFIG_HOME="${config.xdg.configHome}"

      # Symposium must not update itself over the nix binary. Write the
      # file only once: init keeps the settings in it, and the user can add
      # plugin consent there.
      if [[ ! -e "${symposiumConfig}" ]]; then
        run mkdir -p "${config.xdg.configHome}/symposium"
        run install -m 644 ${symposiumConfigSource} "${symposiumConfig}"
      fi

      run ${lib.getExe pkgs.bash} ${../../agents/codex/merge-hooks.sh} \
        "$HOME/.codex/hooks.json" ${codexHooks} ${symposiumCodexHooks} \
        ${lib.escapeShellArg "${config.xdg.stateHome}/dotfiles/codex-hooks.json"} ${lib.getExe pkgs.jq}

      run ${lib.getExe pkgs.symposium} init --add-agent claude --add-agent codex --hook-scope global || warnEcho "Symposium did not register its hooks."
    '';

  home.activation.codexRemoteControl = lib.hm.dag.entryAfter [ "codexMutableSettings" ] ''
    run env CODEX_HOME="$HOME/.codex" ${lib.getExe config.programs.codex.package} \
      app-server daemon enable-remote-control
  '';

  programs.fish.enable = true;
  programs.man.package = pkgs.man;
  programs.neovim = {
    enable = true;
    sideloadInitLua = true;
    initLua = ''
      vim.g.dotfiles_default_agent = "${config.local.defaultAgent}"
    '';
    package = inputs.neovim-nightly-overlay.packages.${pkgs.stdenv.hostPlatform.system}.default;
    extraPackages = with pkgs; [
      bash-language-server
      claude-agent-acp
      codex-acp
      config.programs.codex.package
      delve
      dockerfile-language-server
      eslint_d
      go-tools
      gopls
      lua-language-server
      markdown-oxide
      markdownlint-cli
      nixd
      nixfmt
      oxfmt
      prettierd
      pyright
      shellcheck
      shfmt
      stylua
      superhtml
      tailwindcss-language-server
      taplo
      typescript-language-server
      vscode-langservers-extracted
      yaml-language-server
      yamlfix
      yamllint
      zls
    ];
  };
}
