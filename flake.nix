{
  description = "Nix-built OCI runtime for fully autonomous AI coding agents — the container is the permission boundary";

  inputs = {
    pins.url = "github:jpe-nix/jpe-nix-inputs-pins?ref=v0";
    nixpkgs.follows = "pins/nixpkgs-unstable";
    ai-llm-prompts = {
      url = "github:jpe-ai-agents/ai-llm-prompts?ref=v1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-ai = {
      url = "github:jpe-nix/nix-ai?ref=v8";
      inputs.ai-llm-prompts.follows = "ai-llm-prompts";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.nixpkgs-unstable.follows = "nixpkgs";
      inputs.llm-agents.inputs.nixpkgs.follows = "nixpkgs";
    };
    llm-agents = {
      url = "github:numtide/llm-agents.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    pyproject-nix = {
      url = "github:pyproject-nix/pyproject.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    pyproject-build-systems = {
      url = "github:pyproject-nix/build-system-pkgs";
      inputs.pyproject-nix.follows = "pyproject-nix";
      inputs.uv2nix.follows = "uv2nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    uv2nix = {
      url = "github:pyproject-nix/uv2nix";
      inputs.pyproject-nix.follows = "pyproject-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    zammadMcpSrc = {
      url = "github:basher83/Zammad-MCP/v1.2.0";
      flake = false;
    };
  };

  outputs =
    {
      self,
      pins,
      nixpkgs,
      nix-ai,
      ai-llm-prompts,
      llm-agents,
      pyproject-nix,
      pyproject-build-systems,
      uv2nix,
      zammadMcpSrc,
    }:
    let
      inherit (nixpkgs) lib;

      # The image is Linux-only (OCI); the CLI runs anywhere the runtimes do.
      linuxSystems = [
        "aarch64-linux"
        "x86_64-linux"
      ];
      allSystems = linuxSystems ++ [ "aarch64-darwin" ];
      forSystems = systems: f: lib.genAttrs systems f;

      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          # claude-code and cursor-cli are unfree.
          config.allowUnfreePredicate =
            pkg:
            lib.elem (lib.getName pkg) [
              "claude-code"
              "cursor-cli"
            ];
        };
    in
    {
      lib = {
        # Egress allowlist consumed by the Docker host's egress proxy and the
        # architecture docs.
        egressDomains = import ./nix/egress-domains.nix;
        # Task profiles (required environment variables per profile); baked
        # into the image and the CLI, exported for docs and consumers.
        taskProfiles = import ./nix/task-profiles.nix;
        # Repo groups: named sets of repos, exported for docs and consumers.
        repoGroups = import ./nix/repo-groups.nix;
      };

      homeManagerModules.untrusted-job = import ./nix/untrusted-job-module.nix;
      homeManagerModules.zcode-job = self.homeManagerModules.untrusted-job;

      packages = forSystems allSystems (
        system:
        let
          pkgs = pkgsFor system;
          zammadMcpPackage = pkgs.callPackage ./nix/zammad-mcp.nix {
            inherit pyproject-nix pyproject-build-systems uv2nix;
            src = zammadMcpSrc;
          };
          repoCheckToolchain = pkgs.callPackage ./nix/agent-image-toolchain.nix { };
        in
        {
          agent-cli = pkgs.callPackage ./nix/agent-cli.nix { };
          agent-dispatch = pkgs.callPackage ./nix/agent-dispatch.nix { };
          ci-resolver = pkgs.writeShellApplication {
            name = "ci-resolver";
            runtimeInputs = [
              pkgs.git
              pkgs.python3
            ];
            text = ''
              exec python3 ${./scripts/ci-resolver.py} "$@"
            '';
          };
          zammad-mcp = zammadMcpPackage;
          untrusted-job = pkgs.callPackage ./nix/untrusted-job.nix { };
          zcode-job = self.packages.${system}.untrusted-job;
          default = self.packages.${system}.agent-cli;
        }
        // lib.optionalAttrs (lib.elem system linuxSystems) (
          let
            npmMcpPackages = import "${nix-ai.outPath}/modules/mcp/packages-npm.nix" { inherit pkgs; };
            images = pkgs.callPackages ./nix/agent-image.nix {
              renderAutonomous = nix-ai.lib.renderAutonomous;
              sharedInstructions = "${ai-llm-prompts}/auto-ai-agent/instructions/AGENTS.md";
              inherit repoCheckToolchain;
              zcodeWeb = nix-ai.packages.${system}.zcode-web;
              vikunjaMcp = npmMcpPackages.vikunja-mcp;
              zammadMcp = zammadMcpPackage;
              inherit (pkgs) opencode;
              cursorAgent = pkgs.cursor-cli;
              qwenCode = llm-agents.packages.${system}.qwen-code;
              antigravityCli = llm-agents.packages.${system}.antigravity-cli;
            };
          in
          {
            agent-image = images.latest;
            # Every image under its tag: one build for the workflow.
            agent-images = pkgs.linkFarm "agent-images" images;
          }
          // lib.mapAttrs' (tag: lib.nameValuePair "agent-image-${tag}") (removeAttrs images [ "latest" ])
        )
      );

      devShells = forSystems allSystems (
        system:
        let
          pkgs = pkgsFor system;
        in
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              bats
              nixfmt
              shellcheck
            ];
          };
        }
      );

      formatter = forSystems allSystems (system: (pkgsFor system).nixfmt);

      checks = import ./nix/checks.nix {
        inherit
          allSystems
          forSystems
          lib
          linuxSystems
          nix-ai
          pkgsFor
          self
          ;
      };
    };
}
