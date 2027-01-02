# The agent runtime images, as an attribute set of tag to image: `latest`
# holds the tools together, `base` holds none, and the others add one tool
# to `base`.
#
# Two consumers: Apple `container` on macOS (aarch64-linux)
# and Docker on a remote Linux host (x86_64-linux). Runs as the
# non-root `agent` user (uid 1000) — Claude Code hard-rejects bypass mode
# as root, and nothing in here needs root. No sudo in the image.
#
# The autonomous tool configs are baked from jpe-nix/nix-ai's
# lib.renderAutonomous.files — the only place they are ever rendered.
# Per-repo toolchains are NOT baked in; the target repo's own flake
# devShell supplies them via `nix develop` (nix is in the image). The
# common repo-check toolchain IS baked
# (nix/agent-image-toolchain.nix): jobs run repo checks with no network
# even when the target repo has no flake devShell.
{
  lib,
  dockerTools,
  runCommand,
  writeShellApplication,
  writeTextDir,
  antigravityCli,
  bashInteractive,
  cacert,
  claude-code,
  codex,
  coreutils,
  curl,
  findutils,
  cursorAgent,
  gh,
  ghq,
  git,
  git-town,
  gitleaks,
  gnugrep,
  jq,
  nix,
  nodejs_24,
  openbao,
  opencode,
  qwenCode,
  ripgrep,
  vikunjaMcp,
  zammadMcp,
  renderAutonomous,
  repoCheckToolchain,
  zcodeWeb,
  sharedInstructions,
}:

let
  homeDir = "/home/agent";
  # Keep the shared module beside both importing scripts in one store path.
  scripts = ../scripts;

  zcodeWebSupervisor = writeShellApplication {
    name = "zcode-web-supervisor";
    runtimeInputs = [
      nodejs_24
      zcodeWeb
    ];
    text = ''
      export ZCODE_WEB_CLIENT=${lib.escapeShellArg "${zcodeWeb}/share/zcode-web/client.mjs"}
      exec node ${scripts}/zcode-web-supervisor.mjs
    '';
  };

  zcodeWebTask = writeShellApplication {
    name = "zcode-web-task";
    runtimeInputs = [
      nodejs_24
      zcodeWeb
    ];
    text = ''
      export ZCODE_WEB_CLIENT=${lib.escapeShellArg "${zcodeWeb}/share/zcode-web/client.mjs"}
      exec node ${scripts}/zcode-web-task.mjs "$@"
    '';
  };

  zammadMcpWrapper = writeShellApplication {
    name = "sandbox-zammad-mcp";
    runtimeInputs = [
      coreutils
      zammadMcp
    ];
    text = builtins.readFile ../scripts/zammad-mcp.sh;
  };

  toolPackages = [
    claude-code
    codex
    zcodeWeb
    zcodeWebSupervisor
    zcodeWebTask
    vikunjaMcp
    zammadMcpWrapper
    opencode
    cursorAgent
    qwenCode
  ];

  basePackages = [
    bashInteractive
    cacert
    coreutils
    curl
    findutils
    gh
    ghq
    git
    git-town
    gitleaks # pre-push staged-diff secret scan in the entrypoint
    gnugrep
    jq
    nix
    nodejs_24
    openbao
    ripgrep
  ]
  ++ repoCheckToolchain.checkToolchain;

  mkEntrypoint =
    runtimeInputs:
    writeShellApplication {
      name = "agent-entrypoint";
      inherit runtimeInputs;
      text = builtins.readFile ../scripts/entrypoint.sh;
    };

  # Bake every autonomous config from the single nix-ai source. The attrset
  # is path -> contents, so a new tool config added upstream lands here
  # without changes.
  autonomousFiles = builtins.removeAttrs renderAutonomous.files [
    ".config/opencode/opencode.json"
  ];

  configFiles = lib.mapAttrs (
    path: contents: writeTextDir "${lib.removePrefix "/" homeDir}/${path}" contents
  ) autonomousFiles;

  # Task profiles (the environment variables each profile requires),
  # checked by the entrypoint.
  profilesFile = writeTextDir "${lib.removePrefix "/" homeDir}/.agent-profiles.json" (
    builtins.toJSON (import ./task-profiles.nix)
  );

  # The Agent configs, with this image's entrypoint, and their templates.
  baoAgentFiles =
    entrypoint:
    lib.attrValues (
      lib.mapAttrs' (
        name: _:
        let
          path = "etc/openbao-agent/${lib.optionalString (lib.hasSuffix ".ctmpl" name) "templates/"}${name}";
        in
        lib.nameValuePair path (
          writeTextDir path (
            lib.replaceStrings [ "@AGENT_ENTRYPOINT@" ] [ "${entrypoint}/bin/agent-entrypoint" ] (
              builtins.readFile (../templates/bao-agent + "/${name}")
            )
          )
        )
      ) (builtins.readDir ../templates/bao-agent)
    );

  # The section "Native first" of the shared instructions; its text lives only in the catalog.
  nativeFirst =
    let
      after = lib.elemAt (lib.splitString "\n## Native first" (builtins.readFile sharedInstructions)) 1;
    in
    "\n## Native first" + lib.head (lib.splitString "\n## " after);

  # One text for every job tool, at the path where each tool looks for it.
  jobInstructions =
    lib.genAttrs
      [
        ".claude/CLAUDE.md"
        ".codex/AGENTS.md"
        ".config/opencode/AGENTS.md"
        ".qwen/QWEN.md"
        ".zcode/AGENTS.md"
      ]
      (
        path:
        writeTextDir "${lib.removePrefix "/" homeDir}/${path}" (
          builtins.readFile ../templates/AGENTS.md + nativeFirst
        )
      );

  etcFiles = runCommand "agent-etc" { } ''
    mkdir -p $out/etc
    cat > $out/etc/passwd <<EOF
    root:x:0:0:root:/root:${bashInteractive}/bin/bash
    agent:x:1000:1000:agent:${homeDir}:${bashInteractive}/bin/bash
    nobody:x:65534:65534:nobody:/nonexistent:/bin/false
    EOF
    cat > $out/etc/group <<EOF
    root:x:0:
    agent:x:1000:
    nobody:x:65534:
    EOF
    echo "hosts: files dns" > $out/etc/nsswitch.conf
    # Hosts read their dispatcher and resolver from here, so the image digest pins them too.
    ln -s ${scripts} $out/etc/agent-sandbox-scripts
    # Caches, Nix result links and editor/OS files never reach an agent
    # commit: the publish step stages with `git add -A`. An explicit list with
    # no generic names; a repository's own build output belongs in its own
    # .gitignore.
    printf '%s\n' .DS_Store __pycache__/ '*.py[cod]' .pytest_cache/ .mypy_cache/ .ruff_cache/ .tox/ \
      node_modules/ /result .direnv/ '*.swp' '*.swo' > $out/etc/gitignore
    cat > $out/etc/gitconfig <<'EOF'
    [core]
      excludesFile = /etc/gitignore
    [pull]
      rebase = true
    [rebase]
      updateRefs = true
      autoStash = true
    [push]
      autoSetupRemote = true
    [branch]
      autoSetupMerge = simple
    [git-town]
      perennial-regex = ^(main|develop)$
      ship-strategy = api
    EOF
  '';

  mkAgentImage =
    {
      tag,
      entrypoint,
      contents,
      env ? [ ],
      layeringPipeline ? null,
    }:
    dockerTools.streamLayeredImage {
      name = "ghcr.io/jpe-nix/nix-agent-sandbox/agent";
      inherit tag contents layeringPipeline;

      fakeRootCommands = ''
        mkdir -p ./home/agent/work ./tmp
        chown -R 1000:1000 ./home/agent
        chmod 1777 ./tmp
      '';

      config = {
        User = "1000:1000";
        WorkingDir = "${homeDir}/work";
        Entrypoint = [ "${entrypoint}/bin/agent-entrypoint" ];
        Env = [
          "HOME=${homeDir}"
          "USER=agent"
          # The refusal guard in the entrypoint keys off this; it exists only
          # inside this image, never on a host.
          "AGENT_SANDBOX=1"
          "SSL_CERT_FILE=${cacert}/etc/ssl/certs/ca-bundle.crt"
          "NIX_SSL_CERT_FILE=${cacert}/etc/ssl/certs/ca-bundle.crt"
          "GIT_SSL_CAINFO=${cacert}/etc/ssl/certs/ca-bundle.crt"
          # nixpkgs git reads its system config from its own store path; point it at the image's.
          "GIT_CONFIG_SYSTEM=/etc/gitconfig"
          # Packages can't run their own install scripts; npm and npx both read this.
          "NPM_CONFIG_IGNORE_SCRIPTS=true"
        ]
        ++ env
        ++ [
          "AGENT_MCP_VIKUNJA_COMMAND=${vikunjaMcp}/bin/vikunja-mcp"
          "AGENT_MCP_ZAMMAD_COMMAND=${zammadMcp}/bin/sandbox-zammad-mcp"
          "AGENT_MCP_ZAMMAD_ARGS=[]"
          "PATH=/bin:/usr/bin"
        ];
      };
    };

  # This is the bundled provider catalog consumed alongside ZCode's
  # personal provider config (see nix-ai modules/zcode/web.nix).
  zcodeEnv = [
    "ZCODE_BUILTIN_PROVIDER_CONFIG_FILE=${zcodeWeb}/lib/zcode/apps/zcode-cli/packages/cli/dist/provider/zcode-builtin.json"
  ];

  # A tool's own packages are found through /bin, so a tool update leaves the base as it is.
  baseEntrypoint = mkEntrypoint basePackages;
  baseContents = [
    vikunjaMcp
    zammadMcpWrapper
  ]
  ++ basePackages
  ++ baoAgentFiles baseEntrypoint
  ++ [
    profilesFile
    etcFiles
  ];

  # One image per tool: the base plus the tool's packages and the files under its home directory.
  mkToolImage =
    tag:
    {
      packages ? [ ],
      home ? null,
      env ? [ ],
    }:
    mkAgentImage {
      inherit tag env;
      entrypoint = baseEntrypoint;
      contents =
        packages
        ++ lib.optionals (home != null) (
          lib.attrValues (lib.filterAttrs (path: _: lib.hasPrefix home path) (configFiles // jobInstructions))
        )
        ++ baseContents;
      # Every image puts the base's store paths in the same layers, so the tool images share them.
      # fromImage would store the paths that a tool has in common with the base a second time.
      layeringPipeline = [
        [
          "subcomponent_out"
          (map toString baseContents)
        ]
        [
          "over"
          "main"
          [
            "pipe"
            [
              [ "popularity_contest" ]
              [
                "limit_layers"
                80
              ]
            ]
          ]
        ]
        [
          "over"
          "rest"
          [
            "pipe"
            [
              [ "popularity_contest" ]
              [
                "limit_layers"
                20
              ]
            ]
          ]
        ]
      ];
    };
in
lib.mapAttrs mkToolImage {
  base = { };
  codex = {
    packages = [ codex ];
    home = ".codex/";
  };
  agy.packages = [ antigravityCli ];
  zcode = {
    packages = [
      zcodeWeb
      zcodeWebSupervisor
      zcodeWebTask
    ];
    home = ".zcode/";
    env = zcodeEnv;
  };
  qwen-code = {
    packages = [ qwenCode ];
    home = ".qwen/";
  };
  opencode = {
    packages = [ opencode ];
    home = ".config/opencode/";
  };
  cursor.packages = [ cursorAgent ];
}
// {
  # Every tool except Antigravity in one image.
  latest =
    let
      entrypoint = mkEntrypoint (toolPackages ++ basePackages);
    in
    mkAgentImage {
      tag = "latest";
      inherit entrypoint;
      env = zcodeEnv;
      contents =
        toolPackages
        ++ basePackages
        ++ lib.attrValues configFiles
        ++ baoAgentFiles entrypoint
        ++ lib.attrValues jobInstructions
        ++ [
          profilesFile
          etcFiles
        ];
    };
}
