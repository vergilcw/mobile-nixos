{ stdenv
, libxkbcommon
, meson
, ninja
, pkg-config
, bison
}:

libxkbcommon.overrideAttrs({ ... }: {
  nativeBuildInputs = [
    meson
    ninja
    pkg-config
    bison
  ];
  buildInputs = [
  ];
  mesonFlags = [
    "-Denable-wayland=false"
    "-Denable-x11=false"
    "-Denable-docs=false"
    "-Denable-xkbregistry=false"

    # This is because we're forcing uses of this build
    # to define config and locale root; for stage-1 use.
    # In stage-2, use the regular xkbcommon lib.
    "-Dxkb-config-root=/NEEDS/OVERRIDE/etc/X11/xkb"
    "-Dx-locale-root=/NEEDS/OVERRIDE/share/X11/locale"
    # Explicitly set those values, since xkeyboard-config is not provided.
    "-Dxkb-config-unversioned-extensions-path=/DISABLED/xkb-config-unversioned-extensions-path"
    "-Dxkb-config-versioned-extensions-path=/DISABLED/xkb-config-versioned-extensions-path"
  ];

  outputs = [ "out" "dev" ];

  # Skip the test suite. Its tool tests (e.g. `xkbcli how-to-type`) have failed
  # on some builders, which then blocks building stage-1. This cut-down build
  # only serves stage-1, and doesn't ship a usable xkb configuration anyway.
  doCheck = false;

  # Ensures we don't get any stray dependencies.
  allowedReferences = [
    "out"
    "dev"
    stdenv.cc.libc_lib
  ];
})
