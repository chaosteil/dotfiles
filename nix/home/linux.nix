{
  config,
  inputs,
  lib,
  pkgs,
  namedPackages,
  ...
}:

let
  rex = inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  imports = [
    ./hyprland.nix
    ./camera-light.nix
    ./rex-rune.nix
  ];

  targets.genericLinux.enable = true;

  # Arch keeps bash as the login shell. An interactive bash starts fish,
  # except when fish started it, for example `bash` at a fish prompt.
  # https://wiki.archlinux.org/title/Fish#Modify_.bashrc_to_drop_into_fish
  # The block comes after nix.sh from targets.genericLinux. Then bash finds fish
  # also when its start PATH has no ~/.nix-profile/bin, as in a user service.
  programs.bash = {
    enable = true;
    initExtra = lib.mkAfter ''
      if [[ $(ps -o comm= -p $PPID) != fish ]]; then
        if shopt -q login_shell; then
          exec fish --login
        else
          exec fish
        fi
      fi
    '';
  };

  # Home Manager builds the drivers. system-manager links them.
  targets.genericLinux.gpu.nvidia = lib.mkIf (config.local.nvidia != null) {
    enable = true;
    inherit (config.local.nvidia) version sha256;
  };

  # system-manager owns /run/opengl-driver, not the setup package of the module.
  home.activation.checkExistingGpuDrivers = lib.mkForce (
    lib.hm.dag.entryAnywhere ''
      existing=$(readlink /run/opengl-driver || true)
      if [[ "$existing" != "${config.targets.genericLinux.gpu.drivers}" ]]; then
        warnEcho "/run/opengl-driver does not point to the GPU drivers of this configuration."
        warnEcho "Run:"
        warnEcho "  system-manager switch --flake ~/dotfiles/nix --sudo"
      fi
    ''
  );

  # Buncha desktop apps
  home.packages =
    namedPackages [
      "blender"
      "chatgpt"
      "discord"
      "firefox-bin"
      "ghostty"
      "godot"
      "google-chrome"
      "gvfs"
      "hyprshot"
      "linux-wallpaperengine"
      "loupe"
      "obs-studio"
      "openscad-unstable"
      "playerctl"
      "slack"
      "solidcraft"
      "spotify"
      "thunar"
      "todoist-electron"
      "tumbler"
      "vlc"
      "wl-clipboard"
      "zoom-us"
    ]
    ++ [
      inputs.system-manager.packages.${pkgs.stdenv.hostPlatform.system}.default
      rex
      inputs.rex-rune.packages.${pkgs.stdenv.hostPlatform.system}.default
      # Thunar's exo-open needs the helper, but not the Xfce desktop settings.
      (pkgs.linkFarm "xfce4-mime-helper" {
        "bin/xfce4-mime-helper" = lib.getExe' pkgs.xfce4-settings "xfce4-mime-helper";
      })
    ]
    ++ [
      pkgs.noto-fonts
      pkgs.noto-fonts-cjk-sans
      pkgs.noto-fonts-color-emoji
      pkgs.nerd-fonts.symbols-only
    ]
    ++ lib.optional config.local.privateAssets pkgs.private-assets
    # Uses nix, pacman, jj and the switch commands from the user PATH.
    ++ lib.optional (config.local.nvidia != null) (
      pkgs.writeShellApplication {
        name = "nvidia-sync";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.gnused
          pkgs.gnugrep
          pkgs.jq
        ];
        text = builtins.readFile ../scripts/nvidia-sync;
      }
    );

  gtk = {
    enable = true;
    theme = {
      name = "adw-gtk3-dark";
      package = pkgs.adw-gtk3;
    };
    iconTheme = {
      name = "Papirus-Dark";
      package = pkgs.papirus-icon-theme;
    };
  };

  # hyprland.nix reads enable.
  home.pointerCursor = {
    enable = true;
    package = pkgs.bibata-cursors;
    name = "Bibata-Modern-Classic";
    size = 24;
    gtk.enable = true;
  };

  dconf.settings."org/gnome/desktop/interface".color-scheme = "prefer-dark";

  qt = {
    enable = true;
    platformTheme.name = "gtk3";
  };

  # The nix NVIDIA libraries must match the host driver.
  home.activation.checkNvidiaVersion = lib.mkIf (config.local.nvidia != null) (
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      if ! grep -qF ' ${config.local.nvidia.version} ' /proc/driver/nvidia/version 2>/dev/null; then
        warnEcho "The NVIDIA driver is not version ${config.local.nvidia.version}."
        warnEcho "Run nvidia-sync. Then reboot the computer."
      fi
    ''
  );

  fonts.fontconfig.enable = true;

  home.sessionVariables.TERMINAL = "rex-rune";
  systemd.user.sessionVariables.TERMINAL = "rex-rune";
  xdg.terminal-exec = {
    enable = true;
    settings.default = [
      "dev.shuv.rex-rune.desktop"
      "com.mitchellh.ghostty.desktop"
    ];
  };

  # Thunar's Open Terminal Here starts the helper in the chosen directory.
  xdg.configFile."xfce4/helpers.rc".text = "TerminalEmulator=rex-rune\n";
  xdg.dataFile."xfce4/helpers/rex-rune.desktop".text = ''
    [Desktop Entry]
    Version=1.0
    Type=X-XFCE-Helper
    Name=Rex Rune
    Icon=dev.shuv.rex-rune
    X-XFCE-Category=TerminalEmulator
    X-XFCE-Binaries=rex-rune;
    X-XFCE-Commands=%B --dir .;
    X-XFCE-CommandsWithParameter=%B --dir . -e %s;
  '';

  # 10.5pt on macOS (72 DPI) is 7.875pt on Linux (96 DPI).
  xdg.configFile."ghostty/local.conf".text = ''
    font-size = 7.875
  '';

  # The gcr-ssh-agent.socket unit of the host (from gcr-4).
  home.sessionVariables.SSH_AUTH_SOCK = "$XDG_RUNTIME_DIR/gcr/ssh";
  systemd.user.sessionVariables.SSH_AUTH_SOCK = "\${XDG_RUNTIME_DIR}/gcr/ssh";
  xdg.configFile."systemd/user/sockets.target.wants/gcr-ssh-agent.socket".source =
    config.lib.file.mkOutOfStoreSymlink "/usr/lib/systemd/user/gcr-ssh-agent.socket";

  # gvfs gives Thunar USB mounts and the trash.
  home.sessionVariables.GIO_EXTRA_MODULES = "${pkgs.gvfs}/lib/gio/modules";
  systemd.user.sessionVariables.GIO_EXTRA_MODULES = "${pkgs.gvfs}/lib/gio/modules";
  # dbus-broker starts these services only through their systemd units.
  systemd.user.packages = [
    pkgs.gvfs
    pkgs.tumbler
  ];

  # Rex also joins the tailnet as its own device, <hostname>-rex. Sign it in
  # once with "rex server tailscale login".
  # A restart kills all Rex panes. This includes the shell that runs the
  # switch, so the switch stops before it can start Rex again. Thus the switch
  # keeps the old server. Restart it yourself to use a new Rex version.
  systemd.user.services.rex = {
    Unit = {
      Description = "Rex server";
      X-SwitchMethod = "keep-old";
    };
    Service = {
      ExecStart = "${lib.getExe rex} server run --tailscale --tailscale-hostname %H-rex";
      Restart = "on-failure";
    };
    Install.WantedBy = [ "default.target" ];
  };

  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;
    settings."*".AddKeysToAgent = "yes";
  };

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };

  xdg.mimeApps = {
    enable = true;
    defaultApplications = {
      "x-scheme-handler/rex" = "dev.shuv.rex-rune.desktop";
      "image/avif" = "org.gnome.Loupe.desktop";
      "image/gif" = "org.gnome.Loupe.desktop";
      "image/jpeg" = "org.gnome.Loupe.desktop";
      "image/png" = "org.gnome.Loupe.desktop";
      "image/webp" = "org.gnome.Loupe.desktop";
      "x-scheme-handler/http" = "firefox.desktop";
      "x-scheme-handler/https" = "firefox.desktop";
      "x-scheme-handler/chrome" = "firefox.desktop";
      "text/html" = "firefox.desktop";
      "application/x-extension-htm" = "firefox.desktop";
      "application/x-extension-html" = "firefox.desktop";
      "application/x-extension-shtml" = "firefox.desktop";
      "application/xhtml+xml" = "firefox.desktop";
      "application/x-extension-xhtml" = "firefox.desktop";
      "application/x-extension-xht" = "firefox.desktop";
      "x-scheme-handler/claude-cli" = "claude-code-url-handler.desktop";
      "x-scheme-handler/codex" = "chatgpt.desktop";
    };
  };
}
