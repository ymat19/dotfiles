{
  config,
  inputs,
  pkgs,
  ...
}:
let
  codexPlugin = "${inputs.pstack-codex}/plugins/pstack";
  codexManifest = builtins.fromJSON (builtins.readFile "${codexPlugin}/.codex-plugin/plugin.json");

  # 上流は poteto-mode をユーザーの /pstack:poteto-mode からしか呼べないようにしているが、
  # CLAUDE.md は作業の最初にエージェント自身が読み込むことを求めている。この印があると
  # Skill ツールが拒否し、エージェントが読み込まずに作業を進めてしまうため外す。
  pstackClaude = pkgs.runCommand "pstack-claude-code" { } ''
    cp -r ${inputs.pstack-claude}/harness/pstack/claude-code $out
    chmod -R u+w $out
    sed -i '/^disable-model-invocation: true$/d' $out/skills/poteto-mode/SKILL.md
  '';
in
{
  home.packages = [ pkgs.bun ];

  programs.codex.settings = {
    marketplaces.open-pstack = {
      source_type = "local";
      source = toString inputs.pstack-codex;
    };
    plugins."pstack@open-pstack".enabled = true;
  };

  # Codex はバージョンのディレクトリをたどるため、ルートをシンボリックリンクにしない。
  home.file.".codex/plugins/cache/open-pstack/pstack/${codexManifest.version}" = {
    source = codexPlugin;
    recursive = true;
  };

  # Claude Code は skills ディレクトリ内のプラグインを pstack@skills-dir として読み込む。
  home.file."${config.programs.claude-code.configDir}/skills/pstack".source = pstackClaude;

  xdg.configFile."opencode/skills" = {
    source = "${inputs.pstack-opencode}/skills";
    recursive = true;
  };
  xdg.configFile."opencode/agents" = {
    source = "${inputs.pstack-opencode}/.opencode/agents";
    recursive = true;
  };
}
