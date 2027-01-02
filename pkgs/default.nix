{ inputs, pkgs, ... }:

let
  inherit (pkgs) requireFile;

  # Source .deb for Zhaoxin graphics driver (kernel + userspace).
  # Provide the vendor .deb through requireFile's configured search path.
  # sha256: 8fba2330241412c8195a953932608a53bf4937dcc4d62a55f55314e222addaa6
  zhaoxinKX6000Deb = requireFile {
    name = "zhaoxin-linux-graphics-driver-dri-glvnd_21.00.91_amd64.deb";
    url = "https://www.zhaoxin.com/";
    sha256 = "8fba2330241412c8195a953932608a53bf4937dcc4d62a55f55314e222addaa6";
  };

in
{
  nixpkgs.overlays = [
    (final: prev: {
      # GNOME/gnome-shell-extensions !355 (dd47ff5), with paths adapted to
      # the extensions.gnome.org zip layout. Drop once upstream ships it.
      gnomeExtensions = prev.gnomeExtensions // {
        native-window-placement = prev.gnomeExtensions.native-window-placement.overrideAttrs (old: {
          patches = (old.patches or [ ]) ++ [
            ./native-window-placement-355.patch
          ];
        });

        # Not packaged in nixpkgs yet; drop once upstream packaging lands.
        rounded-window-corners-native = final.callPackage ./rounded-window-corners-native.nix { };
      };

      system-status = final.callPackage ./system-status.nix { };
      libadwaita-kde-kvantum = final.callPackage ./libadwaita-kde-kvantum.nix { };
      strata = final.callPackage ./strata.nix { };
      adw-xfwm4 = final.callPackage ./adw-xfwm4.nix { };
      stevia-rime = final.callPackage ./stevia { stevia = prev.stevia; };

      domino = final.callPackage ./domino.nix {
        inherit (inputs.erosanix.lib.${final.stdenv.hostPlatform.system})
          mkWindowsAppNoCC
          copyDesktopIcons
          makeDesktopIcon
          ;
      };

      wine-d2d1-dcomp = final.callPackage ./wine-d2d1-dcomp.nix { };
      # Pin the source/version package: consumers may override final.waypipe
      # with a VA-API wrapper, which has no version/src attributes.
      waypipe-c = final.callPackage ./waypipe-c.nix {
        waypipe = prev.waypipe;
      };

      llama-cpp-turboquant = final.callPackage ./llama-cpp-turboquant.nix {
        inherit (prev) llama-cpp;
      };
      llama-cpp-turboquant-rocm = final.callPackage ./llama-cpp-turboquant.nix {
        llama-cpp = prev.llama-cpp.override { rocmSupport = true; };
      };
      llama-cpp-turboquant-cuda = final.callPackage ./llama-cpp-turboquant.nix {
        llama-cpp = prev.llama-cpp.override { cudaSupport = true; };
      };
      llama-cpp-turboquant-vulkan = final.callPackage ./llama-cpp-turboquant.nix {
        llama-cpp = prev.llama-cpp.override { vulkanSupport = true; };
      };

      zhaoxin-userspace-driver = final.callPackage ./zhaoxin/userspace.nix {
        debSrc = zhaoxinKX6000Deb;
      };

      zhaoxin-gl-vendor = final.callPackage ./zhaoxin/gl/vendor.nix {
        debSrc = zhaoxinKX6000Deb;
      };
      zhaoxin-mesa21-gbm = final.callPackage ./zhaoxin/gl/mesa21-gbm.nix { };
      zhaoxin-gl-runtime = final.callPackage ./zhaoxin/gl/runtime.nix {
        vendorGl = final.zhaoxin-gl-vendor;
        mesa21-gbm = final.zhaoxin-mesa21-gbm;
      };
      zhaoxin-va-wayland-shim = final.callPackage ./zhaoxin/gl/va-wayland-shim.nix { };

      linuxPackages = prev.linuxPackages.extend (
        lpFinal: lpPrev: {
          zhaoxin = lpFinal.callPackage ./zhaoxin/kernel-module {
            debSrc = zhaoxinKX6000Deb;
          };
        }
      );
    })
  ];

}
