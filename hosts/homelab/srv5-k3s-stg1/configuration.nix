{ ... }:

{
  imports = [
    (import ../k3s-staging/node.nix {
      authorizedKeyFile = ./initrd-authorized.pub;
      bootstrap = true;
      nodeIP = "10.1.30.18";
      nodeName = "srv5-k3s-stg1";
    })
  ];
}
