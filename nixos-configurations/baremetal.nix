{
  config,
  lib,
  pkgs,
  username,
  homeDirectory,
  onWSL,
  envName,
  ...
}:
{
  # Bootloader.
  boot = {
    loader = {
      efi.canTouchEfiVariables = true;
      systemd-boot.enable = true;
      timeout = 1;
    };
  };

  # Enable CUPS to print documents.
  services.printing.enable = true;

  # Enable sound with pipewire.
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    # If you want to use JACK applications, uncomment this
    #jack.enable = true;

    # use the example session manager (no others are packaged yet so this is enabled by default,
    # no need to redefine it in your config for now)
    #media-session.enable = true;
  };

  services.avahi = {
    enable = true;
    nssmdns4 = true;
  };

  # nixpkgs の slack は更新が滞りがちで、かつ Slack は deb 版の自動アップデートを持たない。
  # nixpkgs 側の追従を待つとバージョンが古いまま固定されるため、公式配布 deb を直接指定する。
  nixpkgs.overlays = [
    (final: prev: {
      slack = prev.slack.overrideAttrs (_: rec {
        version = "4.52.155";
        src = prev.fetchurl {
          url = "https://downloads.slack-edge.com/desktop-releases/linux/x64/${version}/slack-desktop-${version}-amd64.deb";
          hash = "sha256-lmU2Am9a/NHHWjld3dh7lZZYCTH2WbQM67Ias63XGy8=";
        };
      });
    })
  ];

  environment.systemPackages = lib.mkAfter (
    with pkgs;
    [
      vlc
      # xdgOpenUsePortal のセッション変数は再ログインまで起動中のアプリに届かないので、
      # xdg-open 自体も portal に固定する
      (lib.hiPrio (
        writeShellScriptBin "xdg-open" ''
          export NIXOS_XDG_OPEN_USE_PORTAL=1
          exec ${xdg-utils}/bin/xdg-open "$@"
        ''
      ))
    ]
    ++ lib.optionals (pkgs.stdenv.hostPlatform.isx86_64) [
      google-chrome
      slack
    ]
  );

  # Enable touchpad support (enabled default in most desktopManager).
  # services.xserver.libinput.enable = true;

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  networking.networkmanager.enable = true;

  time.timeZone = "Asia/Tokyo";

  i18n.defaultLocale = "ja_JP.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "ja_JP.UTF-8";
    LC_IDENTIFICATION = "ja_JP.UTF-8";
    LC_MEASUREMENT = "ja_JP.UTF-8";
    LC_MONETARY = "ja_JP.UTF-8";
    LC_NAME = "ja_JP.UTF-8";
    LC_NUMERIC = "ja_JP.UTF-8";
    LC_PAPER = "ja_JP.UTF-8";
    LC_TELEPHONE = "ja_JP.UTF-8";
    LC_TIME = "ja_JP.UTF-8";
  };

  fonts = {
    packages = with pkgs; [
      noto-fonts-cjk-serif
      noto-fonts-cjk-sans
      noto-fonts-color-emoji
      nerd-fonts.fira-code
      unifont_upper
    ];
    fontDir.enable = true;
    fontconfig = {
      defaultFonts = {
        serif = [
          "Noto Serif CJK JP"
          "Noto Color Emoji"
        ];
        sansSerif = [
          "Noto Sans CJK JP"
          "Noto Color Emoji"
        ];
        monospace = [
          "FiraCode Nerd Font"
          "Noto Sans Mono CJK JP"
          "Unifont Upper"
          "Noto Color Emoji"
        ];
        emoji = [ "Noto Color Emoji" ];
      };
    };
  };

  users.users.${username} = {
    isNormalUser = true;
    description = "nixos";
    extraGroups = [
      "networkmanager"
      "wheel"
      "input"
      "ydotool"
    ];
    shell = pkgs.zsh;
    ignoreShellProgramCheck = true;
    packages = with pkgs; [
    ];
  };

  programs.firefox.enable = true;

  programs.niri.enable = true;
  programs.dms-shell.enable = true;
  services.displayManager.dms-greeter = {
    enable = true;
    compositor.name = "niri"; # Or "hyprland" or "sway"
    configHome = homeDirectory;
  };

  # FHS サンドボックス（Steam / Claude Desktop）内の xdg-open がブラウザを直接起動すると、
  # 起動中の Vivaldi を検知できず同じプロファイルで二重起動する。portal 経由で外側に開かせる
  xdg.portal.xdgOpenUsePortal = true;

  environment.sessionVariables = {
    NIXOS_OZONE_WL = "1";
  };

  security.pam.services.hyprlock = { };
  security.pam.services.greetd.enableGnomeKeyring = true;

  virtualisation = {
    docker = {
      enable = true;
      rootless = {
        enable = true;
        setSocketVariable = true; # $DOCKER_HOSTを設定
      };
    };
  };

  nix.gc = {
    automatic = true;
    dates = "daily"; # 毎日GC
    options = "--delete-older-than 7d"; # 7日以上前の世代を削除
  };

  hardware.bluetooth.enable = true; # enables support for Bluetooth
  hardware.bluetooth.powerOnBoot = true; # powers up the default Bluetooth controller on boot

  programs.virt-manager.enable = true;
  users.groups.libvirtd.members = [ "${username}" ];
  virtualisation.libvirtd.enable = true;
  virtualisation.spiceUSBRedirection.enable = true;
}
