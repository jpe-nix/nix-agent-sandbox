{
  allSystems,
  forSystems,
  lib,
  linuxSystems,
  nix-ai,
  pkgsFor,
  self,
}:
forSystems allSystems (
  system:
  let
    pkgs = pkgsFor system;
    zcodeWeb = nix-ai.packages.${system}.zcode-web;
  in
  {
    agent-cli = self.packages.${system}.agent-cli;
    ci-resolver =
      pkgs.runCommand "ci-resolver-tests"
        {
          nativeBuildInputs = [
            pkgs.git
            pkgs.python3
          ];
        }
        ''
          cp -r ${../scripts} scripts
          cp -r ${../tests} tests
          chmod -R u+w scripts tests
          PYTHONPATH="$PWD/scripts" python3 -m unittest discover -s tests -p 'test_ci_resolver.py'
          touch $out
        '';
    # Builds (shellchecks) the dispatcher and runs its bats suite
    # against the built binaries, with docker/curl/setsid stubbed.
    agent-dispatch =
      pkgs.runCommand "agent-dispatch-tests"
        {
          nativeBuildInputs = with pkgs; [
            bats
            coreutils
            git
            gnutar
            jq
            openbao
            parallel
            python3
          ];
          # The OpenBao Agent test runs a loopback dev server.
          __darwinAllowLocalNetworking = true;
        }
        ''
          cp -r ${../tests} tests
          cp -r ${../templates} templates
          chmod -R u+w tests templates
          patchShebangs tests
          AGENT_DISPATCH_BIN=${self.packages.${system}.agent-dispatch}/bin \
            ENTRYPOINT=${../scripts/entrypoint.sh} \
            BAO_BIN=${pkgs.openbao}/bin/bao \
            ZAMMAD_MCP_WRAPPER_SOURCE=${../scripts/zammad-mcp.sh} \
            bats -j "$NIX_BUILD_CORES" tests/agent-dispatch.bats tests/agent-bao-agent.bats
          touch $out
        '';
    agent-cli-spool =
      pkgs.runCommand "agent-cli-spool-tests"
        {
          nativeBuildInputs = with pkgs; [
            bats
            coreutils
            gnused
          ];
        }
        ''
          AGENT_CLI_SOURCE=${../scripts/agent-cli.sh} \
            bats ${../tests/agent-cli-spool.bats}
          touch $out
        '';
  }
  // import ./checks-extra.nix {
    inherit lib linuxSystems pkgs self system zcodeWeb;
  }
)
