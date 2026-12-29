{
  mobile-nixos
, fetchFromGitHub
, ...
}:

mobile-nixos.kernel-builder {
  version = "6.18.71";
  configfile = ./config.aarch64;

  # Mirror of the stable tree, by its maintainer.
  src = fetchFromGitHub {
    owner = "gregkh";
    repo = "linux";
    rev = "v6.18.71";
    hash = "sha256-tLi6bm/vJFuQKn72U7C4KzRtvAZmNz/YWCaTUaG5P3Y=";
  };

  # Written by samueldr for 5.10, and ported to 6.18:
  # https://github.com/samueldr/linux
  patches = [
    ./0001-gru-Force-hs200-for-eMMC.patch
    ./0002-usb-dwc3-Enable-userspace-role-switch-control.patch
    ./0003-phy-rockchip-inno-usb2-Update-phy_sus-for-the-rk3399.patch
    ./0004-WIP-usb-dwc3-Force-output-B_sessionvalid-asserted.patch
    ./0005-arm64-dts-rockchip-Set-type-c-port-to-OTG-and-enable.patch
  ];

  isModular = false;
  isCompressed = false;
}
