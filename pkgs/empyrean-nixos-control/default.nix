{
  lib,
  python3Packages,
  python3,
  tree-sitter-grammars,
  qt6,
  writeTextFile,
  copyDesktopItems,
  makeDesktopItem,
  # what the engine runs
  coreutils,
  findutils,
  git,
  glib, # gio trash
  iproute2, # ss
  libnotify,
  nix,
  nvd,
  procps,
  systemd,
  util-linux,
}:

let
  # Its own tiny derivation: the polkit rule names this exact store path, and
  # it must not change every time the window does.
  helper = writeTextFile {
    name = "empyrean-control-helper";
    executable = true;
    destination = "/libexec/empyrean-control-helper";
    text = ''
      #!${python3.interpreter} -I
      ${builtins.readFile ./data/helper.py}'';
    checkPhase = ''
      ${python3.interpreter} -m py_compile $target
      rm -rf $out/libexec/__pycache__
    '';
  };
  helperPath = "${helper}/libexec/empyrean-control-helper";

  version = lib.head (
    lib.concatMap (l: lib.defaultTo [ ] (builtins.match ''__version__ = "(.*)"'' l)) (
      lib.splitString "\n" (builtins.readFile ./empyrean_control/__init__.py)
    )
  );

  # The compiled Nix grammar itself, not nixpkgs' Python package around it. That
  # package needs datamodel-code-generator, which nixpkgs marked broken in late
  # December 2026, and it stopped the whole system from building on 2026-12-25.
  grammar = "${tree-sitter-grammars.tree-sitter-nix}/parser";
in
python3Packages.buildPythonApplication {
  pname = "empyrean-nixos-control";
  inherit version;
  pyproject = true;

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./pyproject.toml
      ./data
      (lib.fileset.fileFilter (f: !f.hasExt "pyc") ./empyrean_control)
      (lib.fileset.fileFilter (f: f.hasExt "py") ./tests)
    ];
  };

  build-system = [ python3Packages.setuptools ];
  dependencies = [
    python3Packages.pyside6
    # read and edit .nix files without touching anything else in them
    python3Packages.tree-sitter
  ];

  nativeBuildInputs = [
    qt6.wrapQtAppsHook
    copyDesktopItems
  ];
  buildInputs = [
    qt6.qtbase
    qt6.qtdeclarative
    qt6.qtsvg
    qt6.qtwayland
  ];

  # Hand the Qt wrapper's arguments to the Python wrapper instead of wrapping twice.
  dontWrapQtApps = true;
  preFixup = ''
    makeWrapperArgs+=("''${qtWrapperArgs[@]}")
  '';
  # --suffix: the running system's own tools come first, so nix and git here
  # are never older than the ones that manage this computer.
  makeWrapperArgs = [
    "--set"
    "EMPYREAN_CONTROL_HELPER"
    helperPath
    "--set"
    "EMPYREAN_CONTROL_GRAMMAR"
    grammar
    "--suffix"
    "PATH"
    ":"
    (lib.makeBinPath [
      coreutils
      findutils
      git
      glib
      iproute2
      libnotify
      nix
      nvd
      procps
      systemd
      util-linux
    ])
  ];

  nativeCheckInputs = [
    python3Packages.pytestCheckHook
    git
  ];
  preCheck = ''
    export EMPYREAN_CONTROL_GRAMMAR=${grammar}
    export HOME=$TMPDIR QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software
    export QT_PLUGIN_PATH=${qt6.qtbase}/${qt6.qtbase.qtPluginPrefix}:${qt6.qtsvg}/${qt6.qtbase.qtPluginPrefix}
    export QML_IMPORT_PATH=${qt6.qtdeclarative}/${qt6.qtbase.qtQmlPrefix}
  '';

  desktopItems = [
    (makeDesktopItem {
      name = "empyrean-nixos-control";
      desktopName = "Empyrean Control Center";
      genericName = "System control center";
      comment = "See, change and look after this computer";
      exec = "empyrean-control";
      icon = "empyrean-nixos-control";
      categories = [
        "System"
        "Monitor"
      ];
      keywords = [
        "singularity"
        "empyrean"
        "manage"
        "control"
        "rebuild"
        "nixos"
        "update"
        "backup"
        "monitor"
      ];
      startupWMClass = "empyrean-nixos-control";
    })
  ];

  postInstall = ''
    install -Dm644 empyrean_control/data/empyrean-nixos-control.svg \
      $out/share/icons/hicolor/scalable/apps/empyrean-nixos-control.svg
    install -Dm644 data/LUCIDE-LICENSE $out/share/licenses/empyrean-nixos-control/lucide
  '';

  pythonImportsCheck = [ "empyrean_control" ];

  passthru = {
    inherit grammar;
    inherit helper;
    # Installed system-wide on its own, so other accounts get the rule but not the app.
    polkitPolicy = writeTextFile {
      name = "empyrean-control-polkit";
      destination = "/share/polkit-1/actions/org.empyrean.control.policy";
      text = builtins.replaceStrings [ "@helper@" ] [ helperPath ] (builtins.readFile ./data/policy.xml);
    };
  };

  meta = {
    description = "One place to see and run this NixOS computer";
    license = lib.licenses.gpl3Only;
    platforms = [ "x86_64-linux" ];
    mainProgram = "empyrean-control";
  };
}
