{
  description = "Reflection adapter-claude — Claude Code CLI backend";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
    agent-nix.url = "github:reflection-network/agent.nix";
  };

  outputs = { self, nixpkgs, flake-utils, agent-nix }:
    {
      lib.mkAgent = { agent }:
        let
          base = agent-nix.lib.mkAgent { inherit agent; };
        in
        flake-utils.lib.eachDefaultSystem (system:
          let
            pkgs = import nixpkgs {
              inherit system;
              config.allowUnfreePredicate = pkg:
                builtins.elem (nixpkgs.lib.getName pkg) [ "claude-code" ];
            };

            web = base.web.${system};

            telegramTransport = pkgs.writeShellScript "telegram-transport"
              (builtins.readFile ./telegram-transport.sh);

            entrypoint = pkgs.writeShellScript "entrypoint" ''
              export PATH="${pkgs.lib.makeBinPath (with pkgs; [ claude-code curl jq coreutils bash ])}:$PATH"
              export AGENT_SYSTEM_PROMPT=${pkgs.lib.escapeShellArg agent.system-prompt}
              mkdir -p "$HOME/.claude"
              ${web.startCmd}
              exec ${telegramTransport}
            '';

            etcFiles = pkgs.runCommand "etc-files" {} ''
              mkdir -p $out/etc
              echo "root:x:0:0:root:/root:/bin/sh" > $out/etc/passwd
              echo "agent:x:1000:1000:Agent:/home/agent:/bin/bash" >> $out/etc/passwd
              echo "root:x:0:" > $out/etc/group
              echo "agent:x:1000:" >> $out/etc/group
            '';

            imageName = builtins.replaceStrings [ " " ] [ "-" ]
              (pkgs.lib.toLower agent.name);
          in
          {
            devShells = base.devShells.${system} or {};

            packages.docker = pkgs.dockerTools.buildLayeredImage {
              name = imageName;
              tag = "latest";
              contents = (with pkgs; [
                bash coreutils claude-code curl jq cacert etcFiles
              ]) ++ web.packages;
              fakeRootCommands = ''
                mkdir -p home/agent/.claude tmp srv/www
                chmod 1777 tmp
                chown -R 1000:1000 home/agent
              '';
              config = {
                User = "1000:1000";
                Env = [
                  "HOME=/home/agent"
                  "SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt"
                ];
                WorkingDir = "/home/agent";
                Entrypoint = [ "${entrypoint}" ];
                ExposedPorts = { "${toString web.port}/tcp" = {}; };
              };
            };
          }
        );
    };
}
