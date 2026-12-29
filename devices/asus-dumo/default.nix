{ config, lib, pkgs, ... }:

let
  # Whether stage-1 makes the USB-C port act as a USB gadget (device mode).
  useGadget = config.mobile.usb.mode != null && config.mobile.boot.stage-1.usb.enable;
in
{
  mobile.device.name = "asus-dumo";
  mobile.device.identity = {
    name = "Chromebook Tablet CT100PA";
    manufacturer = "Asus";
  };
  mobile.device.supportLevel = "best-effort";

  mobile.hardware = {
    soc = "rockchip-op1";
    ram = 1024 * 4;
    screen = {
      width = 1536; height = 2048;
    };
  };

  mobile.boot.stage-1 = {
    kernel.package = pkgs.callPackage ./kernel {};
  };

  mobile.kernel.structuredConfig = [
    (helpers: with helpers; {
      # Required by systemd automounts. The kernel config normalization turns it
      # off unless a device asks for it.
      AUTOFS_FS = yes;
      # GPU
      DRM_PANFROST = yes;
      # USB speakers, and docks with audio
      SND_USB_AUDIO = yes;
    })
  ];

  mobile.system.depthcharge.kpart = {
    # The USB-C port's USB2 PHY (u2phy0 otg-port) decides by itself whether
    # to stay powered, from its own VBUS and ID detection. Neither signal is
    # wired on gru-scarlet: the Chrome EC handles the Type-C port. So about two
    # seconds after probe the PHY suspends itself, and USB devices on the port
    # stop working (a keyboard enumerates at boot, then sends nothing; devices
    # plugged in later are never seen).
    # Point the PHY at the EC's extcon, so it follows the EC's host/device
    # state (EXTCON_USB_HOST) like the dwc3 controller already does.
    #
    # That alone still powers the PHY down on every unplug and back up ~2s
    # after the next plug, and the controller then often misses the new device
    # entirely (it only appears after a controller reset). So when no gadget
    # is wanted, put the controller in plain host mode, as upstream gru does:
    # the PHY driver then skips its OTG state machine and keeps the port
    # powered for good.
    dtbs = pkgs.runCommand "asus-dumo-dtbs" {
      nativeBuildInputs = [ pkgs.buildPackages.dtc ];
    } ''
      # Only the device trees for this board: all of the Rockchip ones together
      # take 15 MiB, and the firmware on gru boards can't load images over 32 MiB.
      mkdir -p $out
      cp ${config.mobile.boot.stage-1.kernel.package}/dtbs/rockchip/rk3399-gru-scarlet*.dtb $out/
      chmod -R u+w $out
      for dtb in $out/rk3399-gru-scarlet*.dtb; do
        phandle=$(fdtget -t x "$dtb" /spi@ff200000/ec@0/extcon0 phandle)
        fdtput -t x "$dtb" /syscon@ff770000/usb2phy@e450 extcon "$phandle"
        echo "$(basename "$dtb"): usb2phy@e450 extcon = <0x$phandle>"
        ${lib.optionalString (!useGadget) ''
          fdtput -t s "$dtb" /usb@fe800000/usb@fe800000 dr_mode host
          echo "$(basename "$dtb"): usb@fe800000 dr_mode = host"
        ''}
      done
    '';
  };

  # Serial console on ttyS2, using a suzyqable or equivalent.
  mobile.boot.serialConsole = "ttyS2,115200n8";

  mobile.system.type = "depthcharge";

  mobile.device.firmware = pkgs.callPackage ./firmware {};
  mobile.boot.stage-1.firmware = [
    config.mobile.device.firmware
  ];

  # The controller is hidden from the OS unless started using the "android"
  # launch option in the weird UEFI GUI chooser.
  mobile.usb.mode = "gadgetfs";

  # Commonly re-used values, Nexus 4 (debug)
  # (These identifiers have well-known default udev rules.)
  mobile.usb.idVendor = "18d1";
  mobile.usb.idProduct = "d002";

  # Mainline gadgetfs functions
  mobile.usb.gadgetfs.functions = {
    rndis = "rndis.usb0";
    mass_storage = "mass_storage.0";
    adb = "ffs.adb";
  };

  mobile.boot.stage-1.bootConfig = {
    # Used by target-disk-mode to share the internal drive
    storage.internal = "/dev/disk/by-path/platform-fe330000.mmc";
  };

  mobile.boot.stage-1.tasks = [
    ./fixup_sdhci_arasan_task.rb
  ]
  # Forcing the port into device mode only makes sense when stage-1 sets up
  # a USB gadget; it also depends on Tasks::SetupGadgetMode existing.
  ++ lib.optional useGadget ./usb_role_switch_task.rb
  ;
}
