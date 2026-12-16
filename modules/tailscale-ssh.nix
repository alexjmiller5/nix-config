# A separate incoming SSH identity. The GUI owns system networking and DNS.
{ config, lib, pkgs, ... }:
let
  cfg = config.services.tailscale-ssh;
  socket = "/var/run/tailscaled-ssh.socket";
  state = "/var/db/tailscale-ssh";
  cli = pkgs.writeShellScriptBin "tailscale-ssh-node" ''
    exec ${pkgs.tailscale}/bin/tailscale --socket=${socket} "$@"
  '';
in
{
  options.services.tailscale-ssh = {
    enable = lib.mkEnableOption "an isolated userspace Tailscale SSH server";
    operator = lib.mkOption {
      type = lib.types.str;
      description = "Local account permitted to enroll and manage the SSH node.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ cli ];
    launchd.daemons.tailscale-ssh.serviceConfig = {
      ProgramArguments = [
        "/bin/sh"
        "-c"
        ''
          set -eu
          /bin/wait4path ${pkgs.tailscale}/bin/tailscaled
          /usr/bin/install -d -m 700 -o root -g wheel ${state}
          exec ${pkgs.tailscale}/bin/tailscaled --tun=userspace-networking --socket=${socket} --statedir=${state} --port=0
        ''
      ];
      RunAtLoad = true;
      KeepAlive = true;
      ThrottleInterval = 10;
    };
    system.activationScripts.postActivation.text = lib.mkAfter ''
      for attempt in {1..20}; do
        if [ -S ${socket} ] && ${cli}/bin/tailscale-ssh-node set --operator=${lib.escapeShellArg cfg.operator} --accept-dns=false --accept-routes=false --ssh; then
          break
        fi
        if [ "$attempt" = 20 ]; then echo "Tailscale SSH node did not initialize" >&2; exit 1; fi
        sleep 1
      done
    '';
  };
}
