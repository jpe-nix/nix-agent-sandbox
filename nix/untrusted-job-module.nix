{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.untrusted-job;
  repoPattern = "[A-Za-z0-9][A-Za-z0-9-]{0,38}/([A-Za-z0-9._-]{1,100}|\\*)";
in
{
  imports = [
    (lib.mkRenamedOptionModule [ "programs" "zcode-job" ] [ "programs" "untrusted-job" ])
  ];
  options.programs.untrusted-job = {
    disabled = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Disable the untrusted job runner client.";
    };
    sshHost = lib.mkOption {
      type = lib.types.nullOr (lib.types.strMatching "[A-Za-z0-9][A-Za-z0-9._-]*");
      default = null;
      description = "SSH config alias for the restricted dispatcher account.";
    };
    allowedRepos = lib.mkOption {
      type = lib.types.listOf (lib.types.strMatching repoPattern);
      default = [ ];
      description = "Approved non-sensitive subset of the dispatcher installation's repositories.";
    };
    liveUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Deprecated. This option has no effect and can be removed.";
    };
    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ./untrusted-job.nix { };
      description = "The untrusted job runner package.";
    };
  };
  config = lib.mkMerge [
    {
      warnings = lib.optional (cfg.liveUrl != null)
        "programs.untrusted-job.liveUrl has no effect and can be removed.";
    }
    (lib.mkIf (!cfg.disabled) {
      assertions = [
        {
          assertion = cfg.allowedRepos != [ ] && cfg.sshHost != null;
          message = "untrusted-job requires an approved repository list and SSH alias.";
        }
      ];
      home.packages = [ cfg.package ];
      xdg.configFile."untrusted-job/config.json".text = builtins.toJSON {
        inherit (cfg) sshHost allowedRepos;
      };
    })
  ];
}
