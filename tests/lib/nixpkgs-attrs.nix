# =============================================
#   archenemy - tests/lib/nixpkgs-attrs.nix (woła je tests/nixpkgs-attrs.sh)
#   Atrybuty nix/packages.nix w PRAWDZIWYM drzewie nixpkgs, bez budowania:
#     - każdy atrybut istnieje, jest derywacją i daje drvPath (unfree
#       dozwolone — brave, discord; broken/insecure/usunięty alias = błąd);
#     - atrybut istniejący tylko jako alias nixpkgs (allowAliases = false go
#       nie widzi) = „ok-alias”: działa, ale nixpkgs może go kiedyś usunąć;
#     - gdy wszystkie są w porządku: import samego nix/packages.nix z tym
#       nixpkgs, nazwy grup i drvPath każdego elementu każdej grupy;
#     - wersje atrybutów z `versions` (np. hyprland dla programs.hyprland).
#   Wynik (nix-instantiate --eval --strict --json): lista napisów
#   „stan<TAB>atrybut<TAB>szczegół”, stan: ok | ok-alias | missing | throws |
#   not-derivation | no-drvpath | groups | group | version.
#   Argumenty (--argstr): nixpkgs i packagesNix (ścieżki bezwzględne),
#   attrs i versions (nazwy rozdzielone spacją).
# =============================================
{ nixpkgs, packagesNix, attrs, versions ? "" }:
let
  # Ścieżka z napisu: /. + "/a/b" = /a/b.
  nixpkgsPath = /. + nixpkgs;
  pkgs = import nixpkgsPath {
    config = { allowUnfree = true; };
    overlays = [ ];
  };
  noAliases = import nixpkgsPath {
    config = { allowUnfree = true; allowAliases = false; };
    overlays = [ ];
  };
  lib = pkgs.lib;
  words = s: builtins.filter (w: w != "") (lib.splitString " " s);
  line = state: attr: detail: "${state}\t${attr}\t${detail}";

  checkAttr = attr:
    let
      path = lib.splitString "." attr;
      has = builtins.tryEval (lib.hasAttrByPath path pkgs);
      value = lib.getAttrFromPath path pkgs;
      isDrv = builtins.tryEval (lib.isDerivation value);
      drvPath = builtins.tryEval value.drvPath;
      direct = builtins.tryEval (lib.hasAttrByPath path noAliases);
      state = if direct.success && direct.value then "ok" else "ok-alias";
    in
    if !has.success then line "throws" attr "-"
    else if !has.value then line "missing" attr "-"
    else if !isDrv.success then line "throws" attr "-"
    else if !isDrv.value then line "not-derivation" attr "-"
    else if !drvPath.success then line "no-drvpath" attr "-"
    else line state attr (value.name or "-");

  results = map checkAttr (words attrs);
  allOk = builtins.all (r: lib.hasPrefix "ok" r) results;

  # Tylko po pełnym sukcesie: brak atrybutu w imporcie to błąd, którego
  # tryEval nie łapie (przerwałby całą ewaluację bez listy wyników).
  set = import (/. + packagesNix) { inherit pkgs; };
  members = g: if g == "optional" then builtins.attrValues set.optional else set.${g};
  groupLine = g:
    let drvs = members g;
    in line "group" g (toString (builtins.length (builtins.deepSeq (map (d: d.drvPath) drvs) drvs)));
  groupLines =
    if !allOk then [ ]
    else [ (line "groups" "-" (lib.concatStringsSep " " (builtins.attrNames set))) ]
      ++ map groupLine [ "core" "fonts" "build" "optional" ];

  versionLine = attr:
    let
      path = lib.splitString "." attr;
      v = builtins.tryEval (
        if lib.hasAttrByPath path pkgs then (lib.getAttrFromPath path pkgs).version or "-" else "-");
    in
    line "version" attr (if v.success then v.value else "-");
in
results ++ groupLines ++ map versionLine (words versions)
