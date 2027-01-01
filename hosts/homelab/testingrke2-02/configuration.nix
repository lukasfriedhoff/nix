{ ... }:

{
  imports = [
    (import ../testingrke2/node.nix {
      authorizedKeyFile = ./initrd-authorized.pub;
      bootstrap = false;
      nodeIndex = 2;
      nodeIP = "192.168.124.12";
      nodeName = "testingrke2-02";
      priority = 120;
    })
  ];
}
