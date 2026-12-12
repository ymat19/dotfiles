{
  pkgs,
  lib,
  inputs,
  ...
}:

let
  upstream = inputs.claude-desktop.packages.${pkgs.stdenv.hostPlatform.system};

  # 公式バンドルは子プロセスの PATH を root 所有のシステムディレクトリの固定リストに絞るが、
  # そこに NixOS のユーザー別プロファイル /etc/profiles/per-user/<user>/bin が無い。
  # home-manager で入れたコマンド（vivaldi 等）が見えず、xdg-open がシステムの Firefox に
  # フォールバックする。環境変数では上書きできないので、上流の hostHelpers と同じく
  # app.asar 展開直後にリテラルを書き換え、展開・再パック・jsc 破棄の手順に相乗りする
  narrowedPathTail = ''"/run/current-system/profile/bin"]'';
  perUserProfileBin = ''"/etc/profiles/per-user/"+(()=>{try{return require("os").userInfo().username}catch{return""}})()+"/bin"'';
  extractStep = ''asar extract "$resources/app.asar" "$work/app"'';

  claude-desktop = upstream.claude-desktop.overrideAttrs (old: {
    postInstall =
      assert lib.assertMsg (lib.hasInfix extractStep old.postInstall)
        "claude-desktop: 上流の postInstall から app.asar の展開手順が見つからない";
      builtins.replaceStrings [ extractStep ] [
        ''
          ${extractStep}

          files=$(grep -rlF --include='*.js' ${lib.escapeShellArg narrowedPathTail} "$work/app" || true)
          if [[ -z $files ]]; then
            echo "claude-desktop: 絞り込み PATH のリストが app.asar に見つからない" >&2
            exit 1
          fi
          for f in $files; do
            substituteInPlace "$f" --replace-fail ${lib.escapeShellArg narrowedPathTail} \
              ${lib.escapeShellArg ''"/run/current-system/profile/bin",${perUserProfileBin}]''}
            patched+=("$f")
          done
        ''
      ] old.postInstall;
  });
in
{
  # Claude Desktop (非公式 Linux ビルド: aaddrick/claude-desktop-debian)
  # 公式は macOS/Windows のみ。Linux は CLI が公式パスだが、GUI も使いたいので導入。
  # MCP サーバーを使うため FHS 環境版 (claude-desktop-fhs) を選択。
  home.packages = [
    (upstream.claude-desktop-fhs.override { inherit claude-desktop; })
  ];
}
