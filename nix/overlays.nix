# Overlays for every nixpkgs instance: the standalone home-manager one on Linux
# (mkPkgs in the flake) and the nix-darwin one.
inputs: [
  inputs.rust-overlay.overlays.default

  (
    final: prev:
    prev.lib.optionalAttrs prev.stdenv.hostPlatform.isDarwin {
      # Jolt needs MTLPipelineOptionBindingInfo from SDK 15. Build only the
      # library for Blender. The samples and viewer need Xcode's Metal compiler.
      # Remove once the lock includes https://github.com/NixOS/nixpkgs/pull/604936.
      jolt-physics = prev.jolt-physics.overrideAttrs (old: {
        buildInputs = (old.buildInputs or [ ]) ++ [ final.apple-sdk_15 ];
        cmakeFlags = (old.cmakeFlags or [ ]) ++ [
          (prev.lib.cmakeBool "TARGET_SAMPLES" false)
          (prev.lib.cmakeBool "TARGET_VIEWER" false)
          (prev.lib.cmakeBool "TARGET_UNIT_TESTS" false)
          (prev.lib.cmakeBool "TARGET_HELLO_WORLD" false)
          (prev.lib.cmakeBool "TARGET_PERFORMANCE_TEST" false)
        ];
      });

      blender =
        let
          # Blender pins a revision of OpenTimelineIO that builds for both
          # arm64 and x86_64. Nix supplies Minizip and Imath only for the host.
          opentimelineio = prev.opentimelineio.overrideAttrs (old: {
            # Blender and the libraries live in separate store paths, so
            # @loader_path cannot find the libraries beside the executable.
            nativeBuildInputs = old.nativeBuildInputs ++ [ final.fixDarwinDylibNames ];
            cmakeFlags = old.cmakeFlags ++ [
              (prev.lib.cmakeFeature "CMAKE_OSX_ARCHITECTURES" prev.stdenv.hostPlatform.darwinArch)
            ];
          });

          # Blender 5.3 removed the Xcode 15 linker workaround. Skip the
          # hunk for that block in the nixpkgs patch to platform_apple.cmake.
          updatePatch =
            patch:
            if baseNameOf patch == "darwin.patch" then
              final.runCommand "blender-darwin.patch" { } ''
                sed '/^@@ -411,12 +403,12 @@/,/^diff --git /{ /^diff --git /!d; }' ${patch} > "$out"
              ''
            else
              patch;
        in
        (prev.blender.override { inherit opentimelineio; }).overrideAttrs (old: {
          patches = map updatePatch old.patches;
          # nixpkgs disables Xcode detection. Skip flags for Xcode 26.4 and up.
          cmakeFlags = old.cmakeFlags ++ [ (prev.lib.cmakeFeature "XCODE_VERSION" "0") ];
        });
    }
  )

  # These apps keep the code signature of the vendor. macOS refuses to open an
  # app when the bundle does not agree with that signature. Each patch below
  # removes a change that the nixpkgs build makes to a signed file.
  (_final: prev: {
    # The zip holds the resource fork of Resources/IntroShot.png as a separate
    # "._IntroShot.png" file, and unzip writes it into the app. This file is
    # not in the sealed manifest, so macOS reports "the app is damaged".
    scroll-reverser = prev.scroll-reverser.overrideAttrs (old: {
      postInstall = (old.postInstall or "") + ''
        find "$out/Applications" -name '._*' -delete
      '';
    });

    # The fixup step writes nix store paths to the shebang lines of the shipped
    # scripts, for example Resources/senddoc and the Python framework. macOS
    # sees the new contents of these sealed files and refuses to open the app.
    libreoffice-bin = prev.libreoffice-bin.overrideAttrs (_: {
      dontPatchShebangs = true;
    });
  })

  (_final: prev: {
    # GKE access
    google-cloud-sdk =
      (prev.google-cloud-sdk.withExtraComponents.override { inherit (prev) google-cloud-sdk; })
        [ prev.google-cloud-sdk.components.gke-gcloud-auth-plugin ];
  })

  # LLVM 23 added a filesystem argument before the environment variable
  # in ParseCommandLineOptions. Use the default filesystem in both tools.
  (_final: prev: {
    nixd =
      if prev.nixd.version == "2.9.4" && prev.lib.versionAtLeast prev.llvmPackages.llvm.version "23" then
        prev.nixd.overrideAttrs (old: {
          postPatch = (old.postPatch or "") + ''
            substituteInPlace tools/nixd.cpp \
              --replace-fail '"NIXD_FLAGS"' 'nullptr, "NIXD_FLAGS"'
            substituteInPlace tools/nixd-attrset-eval.cpp \
              --replace-fail '"NIXD_NIXPKGS_EVAL_FLAGS"' 'nullptr, "NIXD_NIXPKGS_EVAL_FLAGS"'
          '';
        })
      else
        prev.nixd;
  })

  # Rust 1.100 rejects dyn Parser in git-url-parse 0.6.0. Spell out the
  # four output types in Moon's writable copy of the crate.
  (_final: prev: {
    moon =
      if prev.moon.version == "2.6.10" then
        prev.moon.overrideAttrs (old: {
          prePatch = (old.prePatch or "") + ''
            patch -d "$cargoDepsCopy"/source-registry-*/git-url-parse-0.6.0 -p1 \
              < ${./patches/git-url-parse-0.6.0.patch}
          '';
        })
      else
        prev.moon;
  })

  # The host EGL platform files name the NVIDIA plugins by soname only. Add
  # /run/opengl-driver/lib to the RUNPATH so that nix programs find them.
  (final: prev: {
    linuxPackages = prev.linuxPackages.extend (
      _lfinal: lprev: {
        nvidiaPackages = lprev.nvidiaPackages // {
          mkDriver =
            args:
            (lprev.nvidiaPackages.mkDriver args).overrideAttrs (old: {
              libPath = old.libPath + ":${final.addDriverRunpath.driverLink}/lib";
            });
        };
      }
    );
  })

  # The NVENC encoders of OBS start obs-nvenc-test to find the GPU. nixpkgs
  # adds /run/opengl-driver/lib to the RUNPATH of the OBS libraries and
  # plugins, but not of this program. Without it, the program does not find
  # libnvidia-encode.so.1, and OBS shows no NVENC encoders.
  (_final: prev: {
    obs-studio = prev.obs-studio.overrideAttrs (old: {
      postFixup = (old.postFixup or "") + ''
        addDriverRunpath $out/bin/.obs-nvenc-test-wrapped
      '';
    });
  })

  # The Linux client of Spotify has no setting for hardware acceleration. Its
  # GPU process used approximately 623 MiB of VRAM. Spotify is a CEF app, so
  # the Chromium switch --disable-gpu turns off GPU drawing. The package
  # wraps share/spotify/spotify, and bin/spotify links to it. The desktop file
  # starts spotify from the PATH, so it also gets the flag. The macOS package
  # is a signed app bundle without this wrapper, so it stays as it is.
  (_final: prev: {
    spotify =
      if prev.stdenv.hostPlatform.isLinux then
        prev.spotify.overrideAttrs (old: {
          postFixup = (old.postFixup or "") + ''
            wrapProgramShell $out/share/spotify/spotify --add-flags "--disable-gpu"
          '';
        })
      else
        prev.spotify;
  })

  # Stem darkening makes small text a little bolder, as macOS does. FreeType
  # applies it only to glyphs from the auto-hinter, which the Linux defaults of
  # Ghostty use. Other apps keep the FreeType default, because stem darkening
  # without linear alpha blending makes text heavy and fuzzy. The D-Bus and
  # systemd files start ghostty by its store path, so they get the wrapper path.
  # https://freetype.org/freetype2/docs/reference/ft2-properties.html#no-stem-darkening
  (final: prev: {
    ghostty = final.symlinkJoin {
      name = "ghostty-${prev.ghostty.version}";
      paths = [ prev.ghostty ];
      nativeBuildInputs = [ final.makeWrapper ];
      postBuild = ''
        wrapProgram $out/bin/ghostty \
          --set FREETYPE_PROPERTIES "autofitter:no-stem-darkening=0"
        for f in share/dbus-1/services/com.mitchellh.ghostty.service \
          share/systemd/user/app-com.mitchellh.ghostty.service; do
          rm "$out/$f"
          substitute "${prev.ghostty}/$f" "$out/$f" \
            --replace-fail "${prev.ghostty}" "$out"
        done
      '';
      inherit (prev.ghostty) meta;
    };
  })

  # FHS sandboxes have their own /usr, so the host /etc files that point into
  # /usr do not resolve. Give them the host time zone, fonts, icons and
  # themes, and open links through the portal, outside the sandbox.
  (final: prev: {
    buildFHSEnv =
      args:
      prev.buildFHSEnv (
        finalAttrs:
        let
          attrs = prev.lib.toFunction args finalAttrs;
          # Mount points in the read-only /usr. buildEnv drops empty dirs.
          hostMounts = final.runCommandLocal "fhs-host-mounts" { } ''
            mkdir -p "$out/share/fonts" "$out/share/fontconfig"
            touch "$out/share/fonts/.keep" "$out/share/fontconfig/.keep"
          '';
        in
        attrs
        // {
          targetPkgs =
            pkgs:
            (attrs.targetPkgs or (_: [ ])) pkgs
            ++ [
              pkgs.tzdata
              pkgs.xdg-utils
              hostMounts
            ];
          extraBwrapArgs = (attrs.extraBwrapArgs or [ ]) ++ [
            "--ro-bind-try /usr/share/fonts /usr/share/fonts"
            "--ro-bind-try /usr/share/fontconfig /usr/share/fontconfig"
            "--ro-bind-try /usr/share/icons /.host-share/icons"
            "--ro-bind-try /usr/share/themes /.host-share/themes"
          ];
          profile = (attrs.profile or "") + ''
            export XDG_DATA_DIRS="$XDG_DATA_DIRS:/.host-share"
            export NIXOS_XDG_OPEN_USE_PORTAL=1
          '';
        }
      );
  })

  # Agent hooks use these tools. program-status reports the state of an agent
  # to the terminal. agent-neighbours lists the other agents in a repository.
  # agent-panes keeps the Rex layout of an agent.
  # codeview-zoom lets a codeview review fill the Rex window. rex-diagram
  # draws a diagram and shows it in a Rex pane beside the agent. jj and git
  # come from the PATH. rex comes from REX_BIN_DIR, else from the PATH.
  (final: _prev: {
    program-status = final.writeShellApplication {
      name = "program-status";
      runtimeInputs = [
        final.coreutils
        final.perl
        final.ps
      ];
      text = builtins.readFile ../agents/bin/program-status;
    };
    agent-neighbours = final.writeShellApplication {
      name = "agent-neighbours";
      runtimeInputs = [
        final.coreutils
        final.jq
        final.lsof
        final.ps
      ];
      text = builtins.readFile ../agents/bin/agent-neighbours;
    };
    codex-session-start = final.writeShellApplication {
      name = "codex-session-start";
      runtimeInputs = [ final.agent-neighbours ];
      text = builtins.readFile ../agents/codex/session-start;
    };
    codex-program-status = final.writeShellApplication {
      name = "codex-program-status";
      runtimeInputs = [
        final.jq
        final.program-status
      ];
      text = builtins.readFile ../agents/codex/program-status;
    };
    agent-panes = final.writeShellApplication {
      name = "agent-panes";
      # The script reads a state file that does not exist on the first run,
      # and it continues after that read. The errexit default of
      # writeShellApplication stops the script there, so the hook writes no
      # state and opens no pane. Keep only the two options that the script
      # sets itself.
      bashOptions = [
        "nounset"
        "pipefail"
      ];
      runtimeInputs = [
        final.coreutils
        final.flock
        final.jq
      ];
      runtimeEnv.AGENT_PANES_LUA = ../agents/rex/agent-panes.lua;
      text = builtins.readFile ../agents/rex/agent-panes;
    };
    codeview-zoom = final.writeShellApplication {
      name = "codeview-zoom";
      runtimeInputs = [
        final.coreutils
        final.jq
      ];
      text = builtins.readFile ../agents/rex/codeview-zoom;
    };
    rex-diagram = final.writeShellApplication {
      name = "rex-diagram";
      runtimeInputs = [
        final.coreutils
        final.nodejs
        final.librsvg
        final.python3
      ];
      runtimeEnv = {
        ROUGH_JS = "${
          final.fetchzip {
            url = "https://registry.npmjs.org/roughjs/-/roughjs-4.6.6.tgz";
            hash = "sha256-OUXgHn+PGBQFQUMx2/QrFKYGmuF9shddpgaiMMsoJOI=";
          }
        }/bundled/rough.cjs.js";
        FONTCONFIG_FILE = final.makeFontsConf { fontDirectories = [ final.excalifont ]; };
        REX_DIAGRAM_RENDER = ../agents/rex/rex-diagram-render.cjs;
        REX_DIAGRAM_VIEW = ../agents/rex/rex-diagram-view.py;
      };
      text = builtins.readFile ../agents/rex/rex-diagram;
    };
  })

  # The pinned release supplies the symposium command and its Cargo package manager.
  # The nixpkgs package still uses cargo-agents as its main command.
  (final: _prev: {
    symposium = final.rustPlatform.buildRustPackage {
      pname = "symposium";
      inherit ((final.lib.importTOML "${inputs.symposium}/Cargo.toml").package) version;
      src = inputs.symposium;
      cargoLock.lockFile = "${inputs.symposium}/Cargo.lock";
      doCheck = false;
      meta.mainProgram = "symposium";
    };
  })

  # pr-agent is not in nixpkgs. chaoshub runs it from the PATH. The ask tool of
  # chaoshub reads the Python from the shebang of bin/pr-agent, so bin/pr-agent
  # is a Python script and not a wrapper. The upstream pins are exact, and
  # nixpkgs has close versions, so the build relaxes all pins. Only the GitHub
  # provider is in. To update, change the version and the hash.
  (final: _prev: {
    pr-agent =
      let
        ps = final.python3Packages;
        lib = ps.buildPythonPackage rec {
          pname = "pr-agent";
          version = "0.51.0";
          pyproject = true;
          src = ps.fetchPypi {
            pname = "pr_agent";
            inherit version;
            hash = "sha256-ntiLZPd8MordftTeJAxgCTf7OxE/pKu0GmLtTB7Hwic=";
          };
          postPatch = ''
            substituteInPlace pyproject.toml \
              --replace-fail 'setuptools==84.2.1' setuptools \
              --replace-fail 'wheel==0.48.0' wheel
          '';
          build-system = [
            ps.setuptools
            ps.wheel
          ];
          dependencies = with ps; [
            aiohttp
            anthropic
            certifi
            dynaconf
            fastapi
            filelock
            gitpython
            gunicorn
            html2text
            jinja2
            langfuse
            litellm
            loguru
            openai
            opentelemetry-api
            opentelemetry-exporter-otlp-proto-http
            opentelemetry-sdk
            prometheus-client
            pydantic
            pydantic-settings
            pygithub
            pyjwt
            pyyaml
            regex
            starlette
            starlette-context
            tenacity
            tiktoken
            ujson
            unidiff
            urllib3
            uvicorn
            uvicorn-worker
          ];
          pythonRelaxDeps = true;
          pythonImportsCheck = [
            "pr_agent.cli"
            "pr_agent.git_providers.github_provider"
          ];
        };
        env = final.python3.withPackages (_: [ lib ]);
      in
      final.writeTextFile {
        name = "pr-agent-${lib.version}";
        destination = "/bin/pr-agent";
        executable = true;
        text = ''
          #!${env}/bin/python3
          import sys
          from pr_agent.cli import run
          sys.exit(run())
        '';
        meta.mainProgram = "pr-agent";
      };
  })

  # CurseForge is not in nixpkgs. The wrapper runs the upstream AppImage in
  # an FHS sandbox. The desktop file starts AppRun, so the
  # wrapper points it at the wrapped program. The desktop file also makes
  # CurseForge the handler of the curseforge:// links of the website. The
  # app cannot update itself in the nix store. To update, change the
  # version and the hash. The version is in the macOS URL of
  # https://formulae.brew.sh/cask/curseforge.
  (final: _prev: {
    curseforge =
      let
        pname = "curseforge";
        version = "1.328.0-43478";
        src = final.fetchurl {
          url = "https://curseforge.overwolf.com/electron/linux/CurseForge-${version}.AppImage";
          hash = "sha256-OSG5vHmY654luaHC+0gKb0Bdjxnn012z+rGqX5MX40w=";
        };
        contents = final.appimageTools.extract { inherit pname version src; };
      in
      final.appimageTools.wrapType2 {
        inherit pname version src;
        extraInstallCommands = ''
          install -Dm444 ${contents}/curseforge.desktop $out/share/applications/curseforge.desktop
          substituteInPlace $out/share/applications/curseforge.desktop \
            --replace-fail "Exec=AppRun" "Exec=curseforge"
          cp -r ${contents}/usr/share/icons $out/share/icons
        '';
        meta.mainProgram = "curseforge";
      };
  })

  # Fonts from the private repository. The attribute is lazy, so nix
  # fetches the input only for a host that reads this package.
  (final: _prev: {
    private-assets = final.runCommandLocal "private-assets" { } ''
      mkdir -p "$out/share/fonts/truetype"
      cp -r ${inputs.private-assets}/fonts/. "$out/share/fonts/truetype/"
    '';
  })
]
