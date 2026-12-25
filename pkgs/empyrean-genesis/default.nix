{
  lib,
  stdenv,
  cmake,
  kdePackages,
  makeDesktopItem,
  copyDesktopItems,
  bash,
  coreutils,
  luau,
  ripgrep,
  ruff,
}:

let
  # Small tools Genesis needs. Java, .NET, Node and gcc are not here: it uses the
  # ones this computer already has.
  tools = [
    bash
    coreutils
    luau
    ripgrep
    ruff
  ];
in
stdenv.mkDerivation {
  pname = "empyrean-genesis";
  version = "0.1.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./CMakeLists.txt
      ./src
      ./data
      ./tests
    ];
  };

  nativeBuildInputs = [
    cmake
    kdePackages.wrapQtAppsHook
    copyDesktopItems
  ];
  buildInputs = with kdePackages; [
    qtbase
    qtsvg
    qtwayland
    ktexteditor
    kparts
    kcoreaddons
    kdbusaddons
    syntax-highlighting
    konsole # the terminal inside the window
  ];

  doCheck = true;
  nativeCheckInputs = tools;
  checkPhase = ''
    runHook preCheck
    export HOME=$TMPDIR QT_QPA_PLATFORM=offscreen
    export QT_PLUGIN_PATH=${kdePackages.qtbase}/${kdePackages.qtbase.qtPluginPrefix}
    ./genesis-tests
    runHook postCheck
  '';

  # --suffix: the computer's own tools come first.
  qtWrapperArgs = [
    "--suffix PATH : ${lib.makeBinPath tools}"
    "--prefix XDG_DATA_DIRS : ${placeholder "out"}/share"
  ];

  desktopItems = [
    (makeDesktopItem {
      name = "empyrean-genesis";
      desktopName = "Empyrean Genesis";
      genericName = "Code editor";
      comment = "Write, run and fix code";
      exec = "empyrean-genesis %F";
      icon = "empyrean-genesis";
      categories = [
        "Development"
        "TextEditor"
      ];
      keywords = [
        "code"
        "java"
        "python"
        "ide"
        "programming"
      ];
      mimeTypes = [
        "text/plain"
        "inode/directory"
      ];
      startupWMClass = "empyrean-genesis";
    })
  ];

  meta = {
    description = "A light code editor made for this computer";
    license = lib.licenses.gpl3Only;
    platforms = [ "x86_64-linux" ];
    mainProgram = "empyrean-genesis";
  };
}
