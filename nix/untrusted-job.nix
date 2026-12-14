{
  stdenv,
  writeShellApplication,
  symlinkJoin,
  jq,
  openssh,
  coreutils,
  # macOS grants Local Network access per binary: the system ssh holds it, while
  # a Nix store ssh gets EHOSTUNREACH on LAN addresses.
  isDarwin ? stdenv.hostPlatform.isDarwin,
  sshBin ? if isDarwin then "/usr/bin/ssh" else "${openssh}/bin/ssh",
}:
let
  # curl comes from the host; it stays off runtimeInputs so the bats suite can
  # stand it in from PATH.
  app = writeShellApplication {
    name = "untrusted-job";
    runtimeInputs = [
      jq
      coreutils
    ];
    text = ''
      export UNTRUSTED_JOB_SSH=${sshBin}
    ''
    + builtins.readFile ../scripts/untrusted-job.sh;
  };
in
# zcode-job is the runner's former command name, kept as an alias.
symlinkJoin {
  name = "untrusted-job";
  paths = [ app ];
  postBuild = ''
    ln -s untrusted-job "$out/bin/zcode-job"
  '';
  meta.mainProgram = "untrusted-job";
}
