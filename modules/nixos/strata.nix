# Strata + Qwen4-35B-A3B (Qwen4 q4_lite HIP engine) on a single consumer GPU.
#
# The engine keeps the hot experts in VRAM and the rest in pinned host memory,
# and reads the 20B per-layer n-gram table (PLE) straight from the GGUF on the
# SSD. `q4_0` KV keeps a 512K context at ~2.9 GiB, and the model's sparse
# attention (fixed 2048-token budget) keeps decode roughly flat with depth.
#
# The model is an Unsloth i-quant GGUF: Strata's own `.strata` packs need AVX-512
# (Zen 4+) on the CPU expert path, which Zen 3 does not have, while the i-quant
# CPU kernels run on AVX2. `strata launch` does not know this model size, so
# the run config is written here and served by serve/server.py.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.my.nixos.strata;

  # Unsloth Qwen4-35B-A3B GGUF, hashes from the Hugging Face LFS metadata.
  models = {
    "qwen4-iq4xs" = {
      apiName = "Qwen4-35B-A3B-IQ4XS";
      shard1 = {
        file = "Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf";
        url = "https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/main/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf";
        sha256 = "9ac1d6d207656af457571f7acd06896f0af1a71c40cd14ea1c99d2c1d2bd1832";
      };
      shard2 = {
        file = "Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf";
        url = "https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/main/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf";
        sha256 = "419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4";
      };
      mmproj = {
        file = "mmproj-BF16.gguf";
        url = "https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/main/mmproj-BF16.gguf";
        sha256 = "db3ccef727493272bd338ca87a3e186caaf5fe442118de1c561f7e07ac15a70e";
      };
    };
  };

  model = models.${cfg.model};
  modelDir = "${cfg.dataDir}/${cfg.model}";

  # Idempotent: shows the weights, builds the trunk40 view and the pack, and
  # writes the 40x256 expert profile once. Re-runs are no-ops.
  prepare = pkgs.writeShellApplication {
    name = "strata-qwen4-prepare";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
    ];
    text = ''
      set -euo pipefail
      dir=${lib.escapeShellArg modelDir}
      mkdir -p "$dir/prepared"

      fetch() {
        url=$1 out=$2 sha=$3
        if [ -f "$out" ] && printf '%s  %s\n' "$sha" "$out" | sha256sum -c --status; then
          return
        fi
        echo "strata: fetching $url"
        curl -fL --retry 3 -C - -o "$out" "$url"
        if ! printf '%s  %s\n' "$sha" "$out" | sha256sum -c --status; then
          echo "strata: sha256 mismatch for $out" >&2
          rm -f "$out"
          exit 1
        fi
      }

      fetch ${model.shard1.url} "$dir/${model.shard1.file}" ${model.shard1.sha256}
      fetch ${model.shard2.url} "$dir/${model.shard2.file}" ${model.shard2.sha256}
      fetch ${model.mmproj.url} "$dir/${model.mmproj.file}" ${model.mmproj.sha256}

      py=${pkgs.strata}/bin/strata-python
      tools=${pkgs.strata}/control/tools

      if [ ! -f "$dir/prepared/trunk40.gguf" ]; then
        echo "strata: preparing trunk40 view"
        "$py" "$tools/qwen4_split_gguf.py" \
          --gguf "$dir/${model.shard1.file}" \
          --out "$dir/prepared/trunk40.gguf.tmp"
        mv "$dir/prepared/trunk40.gguf.tmp" "$dir/prepared/trunk40.gguf"
      fi

      if [ ! -f "$dir/prepared/pack/index.txt" ]; then
        echo "strata: packing"
        rm -rf "$dir/prepared/pack.tmp"
        "$py" "$tools/iq_pack.py" \
          --gguf "$dir/prepared/trunk40.gguf" \
          --out "$dir/prepared/pack.tmp" --compat-bf16
        rm -rf "$dir/prepared/pack"
        mv "$dir/prepared/pack.tmp" "$dir/prepared/pack"
      fi

      if [ ! -f "$dir/prepared/expert-profile-40x256.bin" ]; then
        "$py" ${pkgs.strata}/share/strata/qwen4-profile.py \
          "$dir/prepared/expert-profile-40x256.bin"
      fi
    '';
  };

  configFile = pkgs.writeText "strata-${cfg.model}.json" (
    builtins.toJSON {
      exe = "${pkgs.strata}/engine/qwen4/strata";
      args = [
        "--pack"
        "${modelDir}/prepared/pack"
        "--native"
        "${modelDir}/prepared/trunk40.gguf"
        "--native-dense-gguf"
        "${modelDir}/prepared/trunk40.gguf"
        "--ple-gguf"
        "${modelDir}/${model.shard2.file}"
        "--expert-profile"
        "${modelDir}/prepared/expert-profile-40x256.bin"
        "--expert-cache"
        "auto"
        "--prefill"
        "2048"
        "--max-context"
        (toString cfg.context)
      ]
      # Qwen4-35B-A3B is trained on 262144 positions; beyond that the engine
      # warns and asks for YaRN (what setup writes above 262144).
      ++ lib.optionals (cfg.context > 262144) [
        "--rope-scaling"
        "yarn"
        "--rope-scale"
        (toString (cfg.context / 262144))
      ]
      ++ [
        "--vision"
        "--kv"
        cfg.kv
        "--spec"
        "2"
        "--vram-reserve-mib"
        (toString cfg.vramReserveMib)
      ];
      cwd = cfg.dataDir;
      tokenizer = "${modelDir}/prepared/pack/tokenizer";
      # Pictures run through strata-vision with the Unsloth mmproj-BF16.gguf
      # (the file Strata pins for the Qwen4 GGUF build). The CPU reader is
      # used because the 16 GiB card cannot spare VRAM for the GPU reader.
      vision = {
        exe = "${pkgs.strata}/engine/qwen4/strata-vision";
        mmproj = "${modelDir}/${model.mmproj.file}";
        model = "${modelDir}/${model.shard1.file}";
        gpu = false;
        max_tokens = 300;
        threads = 16;
      };
      model_name = model.apiName;
      display_name = model.apiName;
      arch = "qwen4exp";
      log = "${cfg.dataDir}/${cfg.model}.server.log";
      lib_dirs = [ ];
      port = cfg.port;
      backend = "hip";
      custom = true;
    }
  );

  serverExec = "${pkgs.strata}/bin/strata-python ${pkgs.strata}/control/serve/server.py --engine strata --config ${configFile} --port ${toString cfg.port} --host ${cfg.host}";

  startScript = pkgs.writeShellScript "strata-start" ''
    set -eu
    export STRATA_API_KEY="$(cat "$CREDENTIALS_DIRECTORY/api-key")"
    exec ${serverExec}
  '';

in
{
  options.my.nixos.strata = {
    enable = lib.mkEnableOption "";
    model = lib.mkOption {
      type = lib.types.enum (lib.attrNames models);
      default = "qwen4-iq4xs";
    };
    port = lib.mkOption {
      type = lib.types.port;
      default = 9931;
    };
    host = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = ''
        Address the server listens on. Keep the loopback default unless the
        service should be reachable over the tailnet; bind 0.0.0.0 for that
        (the tailnet module trusts tailscale0, while the LAN stays blocked).
      '';
    };
    apiKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        File containing the API key for /v1/*. Loaded as a systemd credential
        and exported as STRATA_API_KEY at start, so the key stays out of the
        run config and the Nix store. Setting a key also turns off Strata's
        DNS rebinding Host check.
      '';
    };
    context = lib.mkOption {
      type = lib.types.int;
      default = 524288;
    };
    kv = lib.mkOption {
      type = lib.types.enum [
        "fp16"
        "int8"
        "q4_0"
      ];
      default = "q4_0";
    };
    vramReserveMib = lib.mkOption {
      type = lib.types.int;
      default = 2048;
      description = ''
        VRAM left free for the compositor. 2048 keeps GNOME alive and costs
        about 5% decode at 128K (3926 expert slots instead of 4896).
      '';
    };
    memoryMax = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "48G";
    };
    dataDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/strata";
      description = ''
        Where the model files and prepared views live. Persist it with
        impermanence; the module adds it to extraDirectories.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ pkgs.strata ];

    my.nixos.impermanence.extraDirectories = [ cfg.dataDir ];

    systemd.tmpfiles.rules = [ "d ${cfg.dataDir} 0755 root root -" ];

    systemd.services.strata-model-prepare = {
      description = "Prepare Strata model files (${cfg.model})";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = lib.getExe prepare;
      };
    };

    systemd.services.strata = {
      description = "Strata inference server (${cfg.model})";
      wantedBy = [ "multi-user.target" ];
      after = [ "strata-model-prepare.service" ];
      requires = [ "strata-model-prepare.service" ];
      serviceConfig = {
        ExecStart = if cfg.apiKeyFile != null then startScript else serverExec;
        Restart = "on-failure";
        RestartSec = 5;
        LimitMEMLOCK = "infinity";
        MemorySwapMax = 0;
      }
      // lib.optionalAttrs (cfg.apiKeyFile != null) {
        LoadCredential = [ "api-key:${cfg.apiKeyFile}" ];
      }
      // lib.optionalAttrs (cfg.memoryMax != null) {
        MemoryMax = cfg.memoryMax;
      };
    };
  };
}
