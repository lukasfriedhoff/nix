{
  defaults = import ./defaults.nix;
  personalHosts = import ./hosts/personal.nix ++ import ./hosts/shared.nix;
  workHosts = import ./hosts/work.nix ++ import ./hosts/shared.nix;
}
