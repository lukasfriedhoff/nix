{ ... }:

{
  imports = [
    (import ../k3s-staging/node.nix {
      authorizedKeyFile = ./initrd-authorized.pub;
      bootstrap = false;
      nodeIP = "10.1.30.22";
      nodeName = "srv7-k3s-stg3";
    })
  ];
}
