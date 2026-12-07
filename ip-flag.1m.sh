#!/bin/zsh
# <xbar.title>IP 双出口国旗</xbar.title>
# <xbar.desc>分别查询系统代理与系统路由出口，独立缓存。</xbar.desc>

export LC_ALL=en_US.UTF-8
setopt extendedglob
unsetopt bgnice
cache_dir="${SWIFTBAR_PLUGIN_DATA_PATH:-$HOME/Library/Caches/SwiftBar/ip-flag}"
/bin/mkdir -p "$cache_dir" 2>/dev/null
work_dir=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/ip-flag.XXXXXX") || exit 1
trap '/bin/rm -rf "$work_dir"' EXIT
proxy_settings=$(/usr/sbin/scutil --proxy 2>/dev/null)
setting() {
  print -r -- "$proxy_settings" | /usr/bin/awk -v key="$1" '$1 == key && $2 == ":" {print $3; exit}'
}
proxy_url=""
for kind in HTTPS HTTP SOCKS; do
  if [[ "$(setting "${kind}Enable")" == 1 ]]; then
    host=$(setting "${kind}Proxy")
    port=$(setting "${kind}Port")
    if [[ -n "$host" && "$port" == <-> ]] && (( port > 0 && port < 65536 )); then
      [[ "$host" == *:* && "$host" != \[*\] ]] && host="[$host]"
      scheme=http
      [[ "$kind" == SOCKS ]] && scheme=socks5h
      proxy_url="$scheme://$host:$port"
      break
    fi
  fi
done

query_route() {
  local route="$1" country public_ip checked_at identity='system' saved_identity
  local -a curl_args
  curl_args=(--silent --fail --connect-timeout 3 --max-time 8)
  if [[ "$route" == proxy ]]; then
    curl_args+=(--proxy "$proxy_url" --noproxy '')
    identity="$proxy_url"
  else
    # Bypass application proxies, but do not bypass TUN/VPN system routing.
    curl_args+=(--proxy '' --noproxy '*')
  fi
  if /usr/bin/curl "${curl_args[@]}" https://ipinfo.io/json -o "$work_dir/$route.json" 2>/dev/null; then
    country=$(/usr/bin/plutil -extract country raw -o - "$work_dir/$route.json" 2>/dev/null)
    public_ip=$(/usr/bin/plutil -extract ip raw -o - "$work_dir/$route.json" 2>/dev/null)
    if [[ "$country" == [A-Z][A-Z] && "$country" != XX && "$country" != ZZ && "$public_ip" == [0-9a-fA-F.:]## ]]; then
      checked_at=$(/bin/date '+%Y-%m-%d %H:%M:%S %z')
      printf '%s\t%s\t%s\t%s\n' "$country" "$public_ip" "$checked_at" "$identity" > "$work_dir/$route.cache"
      /bin/cp "$work_dir/$route.cache" "$work_dir/$route.save"
      /bin/mv -f "$work_dir/$route.save" "$cache_dir/$route.tsv" 2>/dev/null
      print fresh > "$work_dir/$route.state"
      return
    fi
  fi
  if [[ -r "$cache_dir/$route.tsv" ]]; then
    IFS=$'\t' read -r country public_ip checked_at saved_identity < "$cache_dir/$route.tsv"
    if [[ "$saved_identity" == "$identity" && "$country" == [A-Z][A-Z] && "$public_ip" == [0-9a-fA-F.:]## ]]; then
      /bin/cp "$cache_dir/$route.tsv" "$work_dir/$route.cache"
      print stale > "$work_dir/$route.state"
    fi
  fi
}

# Independent requests run concurrently, so one failing route does not delay the other twice.
if [[ -n "$proxy_url" ]]; then
  query_route proxy &
fi
query_route system &
wait

flag_for() {
  local country="$1" flag='' code hex i
  for i in 1 2; do
    code=$(printf '%d' "'${country[$i]}")
    hex=$(printf '%08x' $((code + 127397)))
    flag+="$(printf '%b' "\\U${hex}")"
  done
  print -r -- "$flag"
}

typeset -A countries ips dates states
for route in proxy system; do
  if [[ -r "$work_dir/$route.cache" ]]; then
    IFS=$'\t' read -r country public_ip checked_at identity < "$work_dir/$route.cache"
    countries[$route]="$country"; ips[$route]="$public_ip"; dates[$route]="$checked_at"
    states[$route]="$(<"$work_dir/$route.state")"
  fi
done
# Prefer a fresh proxy result, then fresh system result, then either cached result.
selected=''
for route in proxy system; do
  if [[ "${states[$route]}" == fresh ]]; then selected="$route"; break; fi
done
if [[ -z "$selected" ]]; then
  for route in proxy system; do
    if [[ -n "${countries[$route]}" ]]; then selected="$route"; break; fi
  done
fi
if [[ -n "$selected" ]]; then
  flag_for "${countries[$selected]}"
  print -r -- "${countries[$selected]}" > "$cache_dir/last-flag" 2>/dev/null
elif [[ -r "$cache_dir/last-flag" && "$(<"$cache_dir/last-flag")" == [A-Z][A-Z] ]]; then
  flag_for "$(<"$cache_dir/last-flag")"
else
  print '🌐'
fi
print -- '---'
if [[ -n "$selected" ]]; then
  [[ "$selected" == proxy ]] && label='代理出口' || label='系统路由出口'
  [[ "${states[$selected]}" == stale ]] && label+='（历史缓存）'
  print -r -- "菜单栏国旗：$label"
else
  print '菜单栏暂未取得当前结果；已有国旗仅供历史参考'
fi
# Read local interface addresses independently of the public IP query.
local_ip_lines=()
interfaces=$(/sbin/ifconfig -l 2>/dev/null)
for iface in ${=interfaces}; do
  # Physical Wi-Fi/Ethernet interfaces; skip loopback and VPN tunnel addresses.
  [[ "$iface" == en<-> ]] || continue
  lan_ip=$(/usr/sbin/ipconfig getifaddr "$iface" 2>/dev/null)
  [[ "$lan_ip" == <->.<->.<->.<-> ]] && local_ip_lines+=("内网 IP（$iface）：$lan_ip")
done
print -- '---'
for route in proxy system; do
  [[ "$route" == proxy ]] && label='代理出口' || label='系统路由出口（未指定代理）'
  if [[ "$route" == proxy && -z "$proxy_url" ]]; then
    print '代理出口：未检测到启用的系统 HTTP／SOCKS 代理'
  elif [[ -n "${countries[$route]}" ]]; then
    print -r -- "$label：$(flag_for "${countries[$route]}") ${countries[$route]}"
    print -r -- "公网 IP：${ips[$route]}"
    [[ "${states[$route]}" == stale ]] && print '状态：查询失败，显示上次成功结果'
    print -r -- "更新时间：${dates[$route]}"
  else
    print -r -- "$label：查询暂不可用，暂无缓存"
  fi
  if [[ "$route" == system ]]; then
    if (( ${#local_ip_lines} )); then
      print -rl -- "${local_ip_lines[@]}"
    else
      print '内网 IP：未检测到 Wi-Fi／以太网 IPv4 地址'
    fi
  fi
  print -- '---'
done
print '系统路由可能经过 TUN／VPN，不保证是真实直连出口'
print '查询服务：ipinfo.io'
print '立即刷新 | refresh=true'
