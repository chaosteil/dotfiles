# The system layer of a Linux host, applied as root by system-manager.
{
  config,
  inputs,
  lib,
  pkgs,
  user,
  host,
  hostName,
  ...
}:

let
  enableHostUnits = import ./host-units.nix lib;

  # Host files add more with hostUnits.
  commonUnits = [
    {
      unit = "nix-daemon.service";
      wantedBy = "multi-user.target";
    }
    {
      unit = "systemd-timesyncd.service";
      wantedBy = "sysinit.target";
      alias = [ "dbus-org.freedesktop.timesync1.service" ];
    }
    {
      unit = "fstrim.timer";
      wantedBy = "timers.target";
    }
    {
      unit = "nftables.service";
      wantedBy = "multi-user.target";
    }
    {
      unit = "tailscaled.service";
      wantedBy = "multi-user.target";
    }
  ];

  units = commonUnits ++ (host.hostUnits or [ ]);
  startUnits = map (u: u.unit) (lib.filter (u: u.wantedBy or null != null) units);

  usesGreetd = lib.any (u: u.unit == "greetd.service") (host.hostUnits or [ ]);

  # Send the session output to the journal (-t hyprland), not the VT.
  hyprlandSession = pkgs.writeText "hyprland-nix.desktop" ''
    [Desktop Entry]
    Name=Hyprland (nix)
    Exec=/usr/bin/systemd-cat --identifier=hyprland /home/${user}/.nix-profile/bin/start-hyprland
    DesktopNames=Hyprland
    Type=Application
  '';

  # The mode of the first monitor and the refresh rate of each monitor, so
  # the greeter uses the same modes as Hyprland.
  monitors = host.monitors or [ ];
  greeterConfig = (pkgs.formats.toml { }).generate "greeter.toml" {
    output = {
      inherit (lib.head monitors) width height;
      refresh_rate = lib.concatMapStringsSep "; " (
        m: "${m.output}:${toString (builtins.floor (m.refreshRate + 0.5))}"
      ) monitors;
    };
  };
in
{
  system-manager.allowAnyDistro = true;

  # Keep the host in charge of users, mount, PATH and system packages.
  services.userborn.enable = false;
  security.wrappers.mount.enable = false;
  security.wrappers.umount.enable = false;
  environment.etc."profile.d/system-manager-path.sh".enable = false;
  environment.etc."environment.d/10-system-manager.conf".enable = false;
  systemd.services.system-manager-path.enable = lib.mkForce false;
  system-manager.linkCurrentSystem = false;

  # Drop the reference to the disabled userborn.service. Upstream uses mkForce.
  systemd.services.suid-sgid-wrappers.after = lib.mkOverride 40 [ "run-wrappers.mount" ];

  # Link the GPU drivers that Home Manager builds.
  systemd.tmpfiles.settings."10-gpu"."/run/opengl-driver"."L+".argument =
    "${inputs.self.homeConfigurations."${user}@${hostName}".config.targets.genericLinux.gpu.drivers}";

  # nixpkgs PAM (the lock screen) calls this path.
  security.wrappers.unix_chkpwd = {
    setuid = true;
    owner = "root";
    group = "root";
    source = "${pkgs.pam}/bin/unix_chkpwd";
  };

  systemd.tmpfiles.settings."10-session" = lib.mkIf ((host.desktop or null) == "hyprland") {
    "/usr/share/wayland-sessions/hyprland-nix.desktop"."L+".argument = "${hyprlandSession}";
  };

  systemd.tmpfiles.settings."10-greeter" = lib.mkIf (usesGreetd && monitors != [ ]) {
    "/var/lib/noctalia-greeter/greeter.toml"."L+".argument = "${greeterConfig}";
  };

  systemd.tmpfiles.settings."20-units" = enableHostUnits units;

  # The links above enable the host units, but do not start them. A switch
  # starts a new unit and restarts a unit with a changed unit file. The unit
  # list is in ExecStart, so a changed list starts the units again.
  systemd.services.host-units-start = {
    description = "Start the enabled host units";
    wantedBy = [ "system-manager.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "/usr/bin/systemctl start --no-block ${lib.escapeShellArgs startUnits}";
    };
  };

  # The ruleset path is in ExecStart, so changed rules load on a switch.
  systemd.services.nftables-load = {
    description = "Load the nftables ruleset of system-manager";
    wantedBy = [ "system-manager.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "/usr/bin/nft -f ${config.environment.etc."nftables.conf".source}";
    };
  };

  # Home Manager collects the garbage of the user. Root keeps the
  # system-manager generations, so root collects too.
  systemd.services.nix-gc = {
    description = "Collect the nix garbage of root";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "/usr/bin/nix-collect-garbage --delete-older-than 30d";
    };
  };
  systemd.timers.nix-gc = {
    description = "Collect the nix garbage of root weekly";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "weekly";
      Persistent = true;
    };
  };

  # Unlocks gnome-keyring at login. A broken file blocks only the graphical login.
  environment.etc."pam.d/greetd" = lib.mkIf usesGreetd {
    text = builtins.readFile ./pam/greetd;
    replaceExisting = true;
  };

  # Not the nix module: Arch owns the nix package and the daemon.
  # warn-dirty is off, because jj keeps the git tree dirty.
  environment.etc."nix/nix.conf" = {
    text = ''
      build-users-group = nixbld
      experimental-features = nix-command flakes
      auto-optimise-store = true
      # Limit simultaneous build directories during large flake updates.
      max-jobs = 4
      # Collect unused paths between weekly runs without expiring generations.
      min-free = 16G
      max-free = 32G
      warn-dirty = false
    '';
    replaceExisting = true;
  };

  environment.etc."nftables.conf" = {
    text = builtins.readFile ./nftables.conf;
    replaceExisting = true;
  };

  # A short press of the power button does nothing (the cat steps on it).
  # A long press still turns the machine off, because the firmware does it.
  environment.etc."systemd/logind.conf.d/10-power-key.conf".text = ''
    [Login]
    HandlePowerKey=ignore
  '';

  # A GPU driver hang can freeze the screen and the VTs while the kernel runs.
  # The Alt+SysRq keys still work. If a task stays blocked for longer than
  # hung_task_timeout_secs (120 s), the kernel panics and reboots after 10 s.
  environment.etc."sysctl.d/90-hang-recovery.conf".text = ''
    kernel.sysrq = 1
    kernel.hung_task_panic = 1
    kernel.panic = 10
  '';

  # The file path is in ExecStart, so changed settings load on a switch.
  systemd.services.sysctl-load = {
    description = "Load the sysctl settings of system-manager";
    wantedBy = [ "system-manager.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "/usr/lib/systemd/systemd-sysctl ${config.environment.etc."sysctl.d/90-hang-recovery.conf".source}";
    };
  };

  # VIA (usevia.app) changes the keymap of the QK80 MK2 through its hidraw
  # node. Its configurator sends the screen and LED panel data through the
  # USB serial port. The uaccess tag gives the user of the active seat access.
  # It must come before 73-seat-late.rules. udev reads the new rule by itself,
  # but a keyboard that is connected gets it only when you plug it in again.
  environment.etc."udev/rules.d/70-via-keyboards.rules".text = ''
    KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="514b", ATTRS{idProduct}=="4d02", TAG+="uaccess"
    KERNEL=="ttyACM*", SUBSYSTEM=="tty", ATTRS{idVendor}=="514b", ATTRS{idProduct}=="4d02", TAG+="uaccess"
  '';

}
