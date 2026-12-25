{
  lib,
  stdenv,
  cmake,
  kdePackages,
  makeDesktopItem,
  writeShellScriptBin,
  copyDesktopItems,
  bash,
  coreutils,
  basedpyright,
  clang-tools,
  csharp-ls,
  dotnetCorePackages,
  git,
  jdt-language-server,
  luau,
  luau-lsp,
  nixd,
  ripgrep,
  ruff,
  typescript-language-server,
  vscode-extensions,
  vscode-langservers-extracted,
}:

let
  # Kate's engine with a caret and scrolling that glide, as in VS Code. Only this
  # program uses it. After a KDE update that breaks the patch: engine/README.md.
  engine = kdePackages.ktexteditor.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./engine/glide.patch ];
  });

  # Small tools Genesis needs. Java, .NET, Node and gcc are not here: it uses the
  # ones this computer already has.
  tools = [
    bash
    coreutils
    git
    luau
    ripgrep
    ruff
  ];

  # The C# server runs on .NET 11, projects here use .NET 10: it gets both.
  csharp =
    let
      both = dotnetCorePackages.combinePackages [
        dotnetCorePackages.sdk_10_0
        dotnetCorePackages.sdk_11_0
      ];
    in
    writeShellScriptBin "csharp-ls" ''
      export DOTNET_ROOT=${both}/share/dotnet PATH=${both}/bin:$PATH DOTNET_CLI_TELEMETRY_OPTOUT=1
      exec ${lib.getExe csharp-ls} "$@"
    '';

  # They know what a name means: suggestions, errors, definitions. Each starts
  # with the first file of its language and ends with the last.
  servers = [
    basedpyright
    clang-tools
    csharp
    jdt-language-server
    luau-lsp
    nixd
    typescript-language-server
    vscode-langservers-extracted
  ];
in
stdenv.mkDerivation {
  passthru = { inherit engine servers csharp; };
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
    engine
    kparts
    ki18n
    kxmlgui
    kcoreaddons
    kdbusaddons
    syntax-highlighting
    konsole # the terminal inside the window
  ];

  # The file icons of VS Code's most used icon set (MIT).
  cmakeFlags = [
    "-DGENESIS_ICONS=${vscode-extensions.vscode-icons-team.vscode-icons}/share/vscode/extensions/vscode-icons-team.vscode-icons"
  ];

  doCheck = true;
  nativeCheckInputs = tools;
  checkPhase = ''
    runHook preCheck
    export HOME=$TMPDIR QT_QPA_PLATFORM=offscreen
    export QT_PLUGIN_PATH=${kdePackages.qtbase}/${kdePackages.qtbase.qtPluginPrefix}:${kdePackages.qtsvg}/${kdePackages.qtbase.qtPluginPrefix}
    ./genesis-tests
    runHook postCheck
  '';

  # --suffix: the computer's own tools come first.
  qtWrapperArgs = [
    "--suffix PATH : ${lib.makeBinPath (tools ++ servers)}"
    "--prefix XDG_DATA_DIRS : ${placeholder "out"}/share"
  ];

  desktopItems = [
    (makeDesktopItem {
      name = "empyrean-genesis";
      desktopName = "Empyrean Code Editor";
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
        "idle"
        "genesis"
        "empyrean"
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
