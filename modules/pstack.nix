{
  config,
  inputs,
  pkgs,
  ...
}:
let
  codexPlugin = "${inputs.pstack-codex}/plugins/pstack";
  codexManifest = builtins.fromJSON (builtins.readFile "${codexPlugin}/.codex-plugin/plugin.json");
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
  home.file."${config.programs.claude-code.configDir}/skills/pstack".source =
    "${inputs.pstack-claude}/harness/pstack/claude-code";

  xdg.configFile."opencode/skills" = {
    source = "${inputs.pstack-opencode}/skills";
    recursive = true;
  };
  xdg.configFile."opencode/agents" = {
    source = "${inputs.pstack-opencode}/.opencode/agents";
    recursive = true;
  };
}
