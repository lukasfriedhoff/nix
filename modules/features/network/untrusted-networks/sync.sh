# Rebuilds the "untrusted-net" firewall chain from the connections that are
# active right now. Run by the unit at boot and on every NetworkManager
# up/down/DHCP event, so the chain always reflects the present state and a
# missed event corrects itself at the next one.
#
# UNTRUSTED_CONNECTIONS and UNTRUSTED_DOMAINS are newline-separated lists.

chain=untrusted-net

# mangle/PREROUTING sees every packet before the filter table does, so the
# drop holds for the host's own ports and for forwarded ones (published
# container ports never pass INPUT) and does not depend on where the NixOS
# firewall or Docker put their rules.
for ipt in iptables ip6tables; do
  "$ipt" -w -t mangle -N "$chain" 2>/dev/null || true
  "$ipt" -w -t mangle -F "$chain"
  "$ipt" -w -t mangle -C PREROUTING -j "$chain" 2>/dev/null ||
    "$ipt" -w -t mangle -I PREROUTING 1 -j "$chain"
done

in_list() {
  # in_list <value> <newline-separated list>
  [ -n "$2" ] && printf '%s\n' "$2" | grep -Fxq -- "$1"
}

is_untrusted() {
  # is_untrusted <connection name> <device>
  if in_list "$1" "${UNTRUSTED_CONNECTIONS:-}"; then
    return 0
  fi
  local domains domain
  domains="$(nmcli -t -f IP4.DOMAIN,IP6.DOMAIN device show "$2" 2>/dev/null | cut -d: -f2- || true)"
  while IFS= read -r domain; do
    if in_list "$domain" "${UNTRUSTED_DOMAINS:-}"; then
      return 0
    fi
  done <<<"$domains"
  return 1
}

active="$(nmcli -t -f NAME,DEVICE connection show --active)"
while IFS= read -r line; do
  dev="${line##*:}"
  name="${line%:*}"
  [ -n "$dev" ] || continue
  if ! is_untrusted "$name" "$dev"; then
    continue
  fi
  echo "untrusted network on $dev ($name): dropping new incoming connections"
  # DHCPv6 replies come from a link-local address to a request that went to
  # multicast, so conntrack sees them as new. Without this the lease is lost.
  ip6tables -w -t mangle -A "$chain" -i "$dev" -p udp -s fe80::/10 --dport 546 -j RETURN
  for ipt in iptables ip6tables; do
    # Only connections opened from outside: replies to our own traffic stay
    # established, and neighbour discovery (untracked) keeps IPv6 working.
    "$ipt" -w -t mangle -A "$chain" -i "$dev" -p tcp -m conntrack --ctstate NEW -j DROP
    "$ipt" -w -t mangle -A "$chain" -i "$dev" -p udp -m conntrack --ctstate NEW -j DROP
  done
  iptables -w -t mangle -A "$chain" -i "$dev" -p icmp --icmp-type echo-request -j DROP
  ip6tables -w -t mangle -A "$chain" -i "$dev" -p icmpv6 --icmpv6-type echo-request -j DROP
done <<<"$active"
