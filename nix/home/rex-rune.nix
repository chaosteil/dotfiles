{ config, lib, ... }:

let
  # Ghostty reads local.conf last, so the host can override the base colours.
  lines = lib.splitString "\n" (
    builtins.readFile ../../ghostty/.config/ghostty/config
    + "\n"
    + config.xdg.configFile."ghostty/local.conf".text
  );
  isColour =
    line:
    builtins.match "(foreground|background|palette|cursor-color|cursor-text|selection-background|selection-foreground) *=.*" line
    != null;

  # The font name is quoted and the other values here are numbers.
  setting =
    key:
    let
      prefix = "${key} = ";
      line = lib.last (lib.filter (lib.hasPrefix prefix) lines);
    in
    builtins.fromJSON (lib.removePrefix prefix line);

  appearance = {
    chrome_theme = "custom:Pierre";
    match_system_appearance = false;
    terminal_theme = "follow_chrome";
    terminal_theme_chosen = true;
    font_family = setting "font-family";
    # Rune accepts 8–48 pt. Without the unit it reads old sizes as pixels.
    font_size = lib.max 8 (setting "font-size");
    font_size_unit = "pt";
    terminal.font.ligatures = true;
    pane_padding = setting "window-padding-x";
    interface = {
      pane_padding_vertical = setting "window-padding-y";
      background_opacity = setting "background-opacity";
      # Hyprland controls the blur radius. Rune can only request blur.
      background_blur = if setting "background-blur-radius" > 0 then 100 else 0;
    };
  };
in
{
  xdg.configFile."rex-rune/themes/Pierre.ghostty".text = lib.concatLines (lib.filter isColour lines);

  # Rune saves hosts and sessions in this file too. Merge just the appearance
  # and keep the file writable. linkGeneration creates the theme directory.
  home.activation.rexRuneAppearance = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    if [[ ! -v DRY_RUN ]]; then
      (
        cd ${lib.escapeShellArg "${config.xdg.configHome}/rex-rune"} || exit 1
        tmp=$(mktemp .workspace.XXXXXX)
        trap 'rm -f "$tmp"' EXIT
        if [[ -e workspace.json ]]; then
          cat workspace.json
        else
          echo '{}'
        fi | jq -es --argjson appearance ${lib.escapeShellArg (builtins.toJSON appearance)} '
          if length == 1 and (.[0] | type) == "object" then .[0] * $appearance
          else error("Expected a single object in rex-rune/workspace.json") end
        ' > "$tmp"
        if ! cmp -s "$tmp" workspace.json; then
          mv "$tmp" workspace.json
        fi
      )
    fi
  '';
}
