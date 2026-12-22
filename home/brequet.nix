{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  # Hand-editable files stay in the repo working copy: `link` symlinks them
  # out of the store (via mkOutOfStoreSymlink) instead of copying their
  # content in, so editors write straight through to ~/dotfiles.
  dotfiles = "${config.home.homeDirectory}/dotfiles";
  link = path: config.lib.file.mkOutOfStoreSymlink "${dotfiles}/${path}";

  # Zen 1.23.3b's x86_64 tarball was re-uploaded upstream after the flake
  # pinned its hash. Use the real hash of the released asset (matches the
  # GitHub release digest) until the flake catches up:
  # https://github.com/youwen5/zen-browser-flake/pull/23
  # The version check makes this override expire on the next Zen release.
  zenUnwrapped = inputs.zen-browser.packages.${pkgs.stdenv.hostPlatform.system}.zen-browser-unwrapped;
  zen-browser = pkgs.callPackage "${inputs.zen-browser}/zen-browser.nix" {
    zen-browser-unwrapped =
      if zenUnwrapped.version == "1.23.3b" then
        zenUnwrapped.overrideAttrs (old: {
          src = pkgs.fetchurl {
            inherit (old.src) url;
            hash = "sha256-uyBF0+IWVNQP6EElAJLurf0sH8gx7vtQkiJ3PIvcoUk=";
          };
        })
      else
        zenUnwrapped;
  };
in

{
  home.stateVersion = "26.05";

  # Home-manager 26.11 deprecates enabling cursor generation implicitly via
  # `home.pointerCursor` settings (catppuccin's cursor module sets those).
  home.pointerCursor.enable = true;

  # Binaries built outside Nix (`cargo install`) land in ~/.cargo/bin;
  # NixOS doesn't add that directory to PATH on its own.
  home.sessionPath = [ "$HOME/.cargo/bin" ];

  # fiche reads the vault location from the environment; it's not a secret,
  # so it can be set declaratively here.
  home.sessionVariables = {
    FICHE_VAULT_PATH = "${config.home.homeDirectory}/Documents/vault";
    # Terminal tools (git, systemctl edit, yazi's default openers) follow
    # EDITOR; hx replaces the nano the session used to inherit.
    EDITOR = "hx";
    VISUAL = "hx";
  };

  # Shells source hm-session-vars.sh and get the values above, but niri
  # keybinds, Noctalia and D-Bus-activated apps only inherit the systemd user
  # environment, which reads environment.d at user-manager start (login).
  systemd.user.sessionVariables = {
    EDITOR = "hx";
    VISUAL = "hx";
  };

  xdg.configFile = {
    "zed/settings.json".source = link "home/zed/settings.json";
    "zed/keymap.json".source = link "home/zed/keymap.json";
    "starship.toml".source = link "home/starship/starship.toml";
    "niri/config.kdl".source = link "home/niri/config.kdl";
    # Global opencode config, versioned in the repo and editable in place.
    "opencode/AGENTS.md".source = link "home/agents/AGENTS.md";
    "opencode/opencode.jsonc".source = link "home/opencode/opencode.jsonc";
    # The generated hm-session-vars script skips itself when this marker is
    # inherited (e.g. imported into the systemd user environment by some app),
    # which would leave PATH and session variables unapplied in fish. conf.d is
    # sourced before config.fish, so clear the marker before that happens.
    "fish/conf.d/hm-session-vars-marker.fish".text = ''
      set -e __HM_SESS_VARS_SOURCED
    '';
  };

  # Same out-of-store trick so skills stay editable in place while being
  # versioned in this repo.
  home.file.".agents/skills".source = link "home/agents/skills";

  # OpenChamber rewrites preferences.json atomically (temp file + rename), so a
  # symlink would be replaced by a regular file on every save. Seed it on a
  # fresh install instead and leave the live file under the app's control.
  home.activation.openchamberPreferences = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if [[ ! -e "$HOME/.config/openchamber/preferences.json" ]]; then
      run mkdir -p -m 700 "$HOME/.config/openchamber"
      run install -m 600 ${./openchamber/preferences.json} "$HOME/.config/openchamber/preferences.json"
    fi
  '';

  catppuccin = {
    enable = true;
    # Explicitly true to match `enable` and silence catppuccin/nix's
    # deprecation notice; when autoEnable was unset it defaulted to `enable`.
    autoEnable = true;
    flavor = "mocha";
    accent = "mauve";
    cursors.enable = true;
    # The starship port generates ~/.config/starship.toml; we manage that file
    # ourselves from the repo instead.
    starship.enable = false;
  };

  programs = {
    fish = {
      enable = true;
      # Create a directory (with its parents) then enter it.
      functions.mkcd = ''
        if test (count $argv) -ne 1
          echo "usage: mkcd <directory>" >&2
          return 1
        end
        mkdir -p -- $argv[1]; and cd -- $argv[1]
      '';
      # `rebuild` builds as the user (who owns the git flake) and elevates
      # only activation, so root never has to read the checkout. `rollback`
      # activates the previous generation when a switch goes wrong.
      shellAliases = {
        rebuild = "nixos-rebuild switch --sudo --flake ~/dotfiles#ideapad";
        rollback = "sudo nixos-rebuild switch --rollback";
        # eza is enabled above; long formats keep the per-file git column.
        # `lla` and `lt` mirror the aliases the eza module injects, so every
        # spelling gets the same flags.
        ls = "eza --icons --group-directories-first";
        ll = "eza -l --icons --group-directories-first --git";
        la = "eza -la --icons --group-directories-first --git";
        lla = "eza -la --icons --group-directories-first --git";
        lt = "eza --tree --level=2 --icons";
        tree = "eza --tree --level=2 --icons";
        ".." = "cd ..";
        "..." = "cd ../..";
      };
      # opencode, fiche and OpenChamber all read OPENCODE_API_KEY. The key
      # lives outside the Nix store in ~/.secrets (mode 600). fish exports it
      # at login; niri-session then imports the login environment into the
      # systemd user manager, so GUI apps inherit it too.
      shellInit = ''
        if test -s ~/.secrets/opencode-api-key
          set -gx OPENCODE_API_KEY (cat ~/.secrets/opencode-api-key)
        else if status is-interactive
          bash ${./secrets/ensure-opencode-key.sh}
          if test -s ~/.secrets/opencode-api-key
            set -gx OPENCODE_API_KEY (cat ~/.secrets/opencode-api-key)
          end
        end

        # glab reads GITLAB_TOKEN. Like the OpenCode key, the PAT stays
        # outside the store in ~/.secrets; `gitlab-token` below saves it.
        if test -s ~/.secrets/gitlab-token
          set -gx GITLAB_TOKEN (cat ~/.secrets/gitlab-token)
        end

        # Jira Cloud REST credentials: the base URL, account email and API
        # token stay outside the public dotfiles repo in ~/.secrets. `jira-env`
        # exports them; missing details are prompted for at an interactive
        # login, and `jira-token` below saves or replaces them.
        if not jira-env; and status is-interactive
          bash ${./secrets/ensure-jira-config.sh}
          jira-env
        end
      '';
      # Register a GitLab personal access token: the script prompts with
      # hidden input and writes ~/.secrets/gitlab-token. `gitlab-token
      # --force` replaces a saved token; this shell exports it right away.
      functions.gitlab-token = ''
        bash ${./secrets/ensure-gitlab-token.sh} $argv
        or return
        if test -s ~/.secrets/gitlab-token
          set -gx GITLAB_TOKEN (cat ~/.secrets/gitlab-token)
          echo "GITLAB_TOKEN exported for this shell."
        end
      '';
      # Export the Jira Cloud trio when all three files exist. Fish autoloads
      # this, so shellInit and `jira-token` can both call it.
      functions.jira-env = ''
        for f in ~/.secrets/jira-url ~/.secrets/jira-email ~/.secrets/jira-api-token
          test -s $f; or return 1
        end
        set -gx JIRA_URL (cat ~/.secrets/jira-url)
        set -gx JIRA_EMAIL (cat ~/.secrets/jira-email)
        # Many Jira tools read JIRA_USERNAME instead of JIRA_EMAIL.
        set -gx JIRA_USERNAME $JIRA_EMAIL
        set -gx JIRA_API_TOKEN (cat ~/.secrets/jira-api-token)
      '';
      # Register Jira Cloud details: the script prompts with hidden input and
      # writes ~/.secrets. `jira-token --force` re-asks (Enter keeps the saved
      # URL or email); this shell exports the values right away.
      functions.jira-token = ''
        bash ${./secrets/ensure-jira-config.sh} $argv
        or return
        if jira-env
          echo "JIRA_URL, JIRA_EMAIL and JIRA_API_TOKEN exported for this shell."
        end
      '';
    };
    starship = {
      enable = true;
      enableTransience = true;
    };
    ghostty = {
      enable = true;
      settings = {
        font-family = "JetBrainsMono Nerd Font";
        font-size = 12;
      };
    };
    # Video playback. Mesa's radeonsi VA-API driver is already installed by
    # hardware.graphics, so hwdec gives GPU decode on the Radeon 780M; gpu-next
    # is the modern Wayland-friendly renderer. Position is remembered per file.
    mpv = {
      enable = true;
      config = {
        hwdec = "auto-safe";
        vo = "gpu-next";
        save-position-on-quit = true;
      };
    };
    btop.enable = true;
    yazi.enable = true;
    bat.enable = true;
    eza.enable = true;
    helix.enable = true;
    zoxide.enable = true;
    fzf = {
      enable = true;
      # Home-manager 26.11 wants fzf >= 0.73 for this, nixpkgs 26.11 has 0.72.
      # We don't use nushell, so drop the integration instead of bumping fzf.
      enableNushellIntegration = false;
    };
    fd.enable = true;
    gh.enable = true;
    # Host aliases only, no secrets (the private keys stay outside the repo
    # under ~/.ssh). `win` is the alias the tv-windows-laptop skill uses.
    # `enableDefaultConfig` is going away upstream, so the defaults it used
    # to inject are spelled out below (same values OpenSSH itself uses).
    ssh = {
      enable = true;
      enableDefaultConfig = false;
      settings = {
        "*" = {
          ForwardAgent = false;
          AddKeysToAgent = "no";
          Compression = false;
          ServerAliveInterval = 0;
          ServerAliveCountMax = 3;
          HashKnownHosts = false;
          UserKnownHostsFile = "~/.ssh/known_hosts";
          ControlMaster = "no";
          ControlPath = "~/.ssh/master-%r@%n:%p";
          ControlPersist = "no";
        };
        win = {
          HostName = "192.168.1.67";
          User = "batbo";
          IdentityFile = "~/.ssh/id_ed25519";
        };
        oracle = {
          HostName = "144.24.193.235";
          User = "opc";
          IdentityFile = "~/.ssh/oracle_ssh-key-2022-05-30.key";
        };
      };
    };
    # Global identity only; programs.gh adds the GitHub credential helper by
    # default, which is why ~/.config/git/config also has credential entries.
    git = {
      enable = true;
      settings.user = {
        name = "brequet";
        email = "requet.baptiste@gmail.com";
      };
    };
    # Vicinae launcher (raycast-like), bound on Mod+Space. Target niri.service
    # so its daemon only runs in the niri session.
    vicinae = {
      enable = true;
      systemd = {
        enable = true;
        target = "niri.service";
      };
    };
    # Noctalia shell for the niri session. Its systemd unit is hand-wired in
    # the host config: the HM module's unit targets graphical-session.target,
    # which would start it in any graphical session.
    # Settings land in ~/.config/noctalia/config.toml; the Settings GUI keeps
    # writing runtime overrides to ~/.local/state/noctalia/settings.toml.
    noctalia = {
      enable = true;
      settings = {
        shell.font_family = "JetBrainsMono Nerd Font";
        # Noctalia becomes the polkit agent in the niri session.
        shell.polkit_agent = true;
        theme = {
          mode = "dark";
          source = "builtin";
          builtin = "Catppuccin";
        };
        # Noctalia notes: full-height side panel of plain .md files that lives
        # inside the synced Obsidian vault. Plugin settings go in the
        # [plugin_settings."<id>"] table; the Settings GUI still layers runtime
        # overrides on top via ~/.local/state/noctalia/settings.toml.
        plugins.enabled = [ "noctalia/notes" ];
        plugin_settings."noctalia/notes".notes_dir = "~/Documents/vault/10_Personal/Notes";
        # Idle policy, timed from the last input event: screen off at 5 min,
        # lock at 10, lock + suspend at 30. Defining behaviors here replaces
        # Noctalia's seeded (disabled) ones, so all three are spelled out.
        # Returning from screen-off wakes the monitors; idle inhibitors
        # (video playback, caffeine) are honoured.
        idle = {
          behavior_order = [
            "screen-off"
            "lock"
            "lock-and-suspend"
          ];
          behavior = {
            "screen-off" = {
              enabled = true;
              timeout = 300;
              action = "screen_off";
            };
            lock = {
              enabled = true;
              timeout = 600;
              action = "lock";
            };
            "lock-and-suspend" = {
              enabled = true;
              timeout = 1800;
              action = "lock_and_suspend";
            };
          };
        };
      };
    };
  };

  home.packages = with pkgs; [
    zen-browser
    chromium
    # Wayland helpers; Noctalia provides the bar, notifications, tray and
    # mixer, Vicinae is the launcher, Noctalia the brightness OSD.
    xwayland-satellite
    obsidian
    qbittorrent
    ripgrep
    # GitLab CLI; `gitlab-token` stores the PAT in ~/.secrets and fish exports
    # it as GITLAB_TOKEN.
    glab
    # Official 7-Zip (`7zz`): zip/7z archives, read-only rar.
    _7zz
    opencode
    openchamber
    # Pi Roam alpha server (repacked from upstream's dropdown pieces in pkgs/).
    pi-roam
    package-version-server
    # Nix language server, used by the Zed Nix extension.
    nixd
  ];
}
