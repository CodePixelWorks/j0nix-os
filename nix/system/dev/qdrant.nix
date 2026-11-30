{
  lib,
  pkgs,
  settings,
  ...
}:
let
  cfg = (settings.dev or { }).qdrant or { };
  enabled = cfg.enable or false;
  dataDir = cfg.dataDir or "/var/lib/qdrant";
  restPort = cfg.restPort or 6333;
  grpcPort = cfg.grpcPort or 6334;
  logLevel = cfg.logLevel or "INFO";
  # Hardened default: bind the published container ports to loopback only.
  # The only consumer is mem0 on this host (settings.dev.ai.hermesMem0.oss
  # qdrantUrl = http://127.0.0.1:<restPort>); a LAN/zones-facing vector
  # store would expose embeddings and stored memories without auth.
  loopbackOnly = cfg.loopbackOnly or true;
  openFirewall =
    if (cfg.openFirewall or null) != null then cfg.openFirewall else !loopbackOnly;
  bindSpec = p: containerPort:
    "${lib.optionalString loopbackOnly "127.0.0.1:"}${toString p}:${toString containerPort}";

  qdrantConfig = pkgs.writeText "qdrant-config.yaml" (
    lib.generators.toYAML { } {
      service = {
        http_port = restPort;
        grpc_port = grpcPort;
      };
      storage = {
        storage_path = "/qdrant/storage";
        snapshots_path = "/qdrant/snapshots";
      };
      log_level = logLevel;
    }
  );
in
lib.mkIf enabled {
  # Run Qdrant as Docker container (avoids Rust AVX512 build failure
  # in the nixpkgs qdrant package on this NixOS revision).
  virtualisation.docker.enable = true;

  virtualisation.oci-containers.containers.qdrant = {
    image = "qdrant/qdrant:latest";
    autoStart = true;
    ports = [
      (bindSpec restPort 6333)
      (bindSpec grpcPort 6334)
    ];
    volumes = [
      "${dataDir}/storage:/qdrant/storage"
      "${dataDir}/snapshots:/qdrant/snapshots"
      "${qdrantConfig}:/qdrant/config/config.yaml:ro"
    ];
  };

  # Firewall
  networking.firewall.allowedTCPPorts = lib.mkIf (cfg.openFirewall or true) [
    restPort
    grpcPort
  ];

  assertions = [
    {
      assertion = !(cfg.openFirewall or true) || cfg.restPort != cfg.grpcPort;
      message = "settings.dev.qdrant.restPort and grpcPort must differ";
    }
  ];
}
