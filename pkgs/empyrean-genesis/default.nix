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
  netcoredbg,
  nixd,
  python3Packages,
  ripgrep,
  rojo,
  ruff,
  runCommand,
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
    rojo # syncs Roblox projects with Studio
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

  # The Luau server with everything Roblox has, and its descriptions. The version
  # for plugins, as in VS Code: games may not use all of it, but nothing is missing.
  roblox = writeShellScriptBin "luau-lsp" ''
    if [ "$1" = lsp ]; then
      shift
      set -- lsp --definitions=@roblox=${luau-lsp.src}/scripts/globalTypes.PluginSecurity.d.luau \
        --docs=${luau-lsp.src}/scripts/api-docs/en-us.json "$@"
    fi
    exec ${lib.getExe luau-lsp} "$@"
  '';

  # Lets a C# program wait for its debugger, see data/wait.cs.
  sharpWait = runCommand "genesis-wait" { sdk = dotnetCorePackages.sdk_10_0; } ''
    root=$sdk/share/dotnet
    export HOME=$TMPDIR DOTNET_CLI_TELEMETRY_OPTOUT=1
    mkdir $out
    $root/dotnet $root/sdk/*/Roslyn/bincore/csc.dll -nologo -target:library -optimize+ -deterministic \
      -out:$out/genesis-wait.dll $(printf -- '-r:%s ' $root/packs/Microsoft.NETCore.App.Ref/*/ref/net10.0/*.dll) ${./data/wait.cs}
  '';

  # They know what a name means: suggestions, errors, definitions. Each starts
  # with the first file of its language and ends with the last.
  servers = [
    basedpyright
    clang-tools
    csharp
    jdt-language-server
    roblox
    netcoredbg # the C# debugger
    nixd
    python3Packages.debugpy # the Python debugger
    typescript-language-server
    vscode-langservers-extracted
  ];
in
stdenv.mkDerivation {
  passthru = {
    inherit
      engine
      servers
      csharp
      roblox
      sharpWait
      ;
  };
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
    "-DGENESIS_SHARP_WAIT=${sharpWait}/genesis-wait.dll"
  ];
  # The Java debugger is a plugin of the Java server; its name has the version in it.
  preConfigure = ''
    cmakeFlagsArray+=("-DGENESIS_JAVA_DEBUG=$(echo ${vscode-extensions.vscjava.vscode-java-debug}/share/vscode/extensions/vscjava.vscode-java-debug/server/com.microsoft.java.debug.plugin-*.jar)")
  '';

  doCheck = true;
  nativeCheckInputs = tools;
  checkPhase = ''
    runHook preCheck
    export HOME=$TMPDIR QT_QPA_PLATFORM=offscreen
    export QT_PLUGIN_PATH=${kdePackages.qtbase}/${kdePackages.qtbase.qtPluginPrefix}:${kdePackages.qtsvg}/${kdePackages.qtbase.qtPluginPrefix}
    ./genesis-tests
    runHook postCheck
  '';

  # Nix only keeps what it can read in the program. Qt's own kind of text hides a
  # path from it, and a cleanup would then delete the debuggers.
  postFixup = ''
    for need in ${sharpWait} ${vscode-extensions.vscjava.vscode-java-debug} ${vscode-extensions.vscode-icons-team.vscode-icons}; do
      grep -aqF "$need" $out/bin/.empyrean-genesis-wrapped || { echo "not kept: $need"; exit 1; }
    done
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
