{ ... }:

{
  imports = [
    (import ../testingrke2/node.nix {
      authorizedKeyFile = ./initrd-authorized.pub;
      bootstrap = false;
      nodeIndex = 3;
      nodeIP = "192.168.124.13";
      nodeName = "testingrke2-03";
      priority = 110;
    })
  ];
}
