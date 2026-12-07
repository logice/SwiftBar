#!/bin/zsh
# <xbar.title>IP 国旗</xbar.title>
# <xbar.desc>自动识别系统代理，多服务查询，离线保留上次国旗。</xbar.desc>

export LC_ALL=en_US.UTF-8
cache_dir="${SWIFTBAR_PLUGIN_DATA_PATH:-$HOME/Library/Caches/SwiftBar/ip-flag}"
/bin/mkdir -p "$cache_dir" 2>/dev/null
cache_file="$cache_dir/last-success.tsv"
work_dir=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/ip-flag.XXXXXX")
trap '/bin/rm -rf "$work_dir"' EXIT

# scutil includes active HTTP/HTTPS/SOCKS settings; TUN/VPN uses system routing.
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

country=""; public_ip=""; source_name=""; route_name=""; checked_at=""
query_route() {
  local route="$1" endpoint key candidate found_ip
  local -a curl_args
  curl_args=(--silent --show-error --fail --location --connect-timeout 2 --max-time 4)
  if [[ "$route" == proxy ]]; then
    curl_args+=(--proxy "$proxy_url" --noproxy '')
  else
    # Ignore inherited proxy environment; TUN/VPN routing still applies.
    curl_args+=(--proxy '' --noproxy '*')
  fi
  for endpoint in https://ipinfo.io/json https://ipwho.is/ https://ipapi.co/json/; do
    if /usr/bin/curl "${curl_args[@]}" "$endpoint" -o "$work_dir/result.json" 2>/dev/null; then
      key=country_code
      [[ "$endpoint" == https://ipinfo.io/json ]] && key=country
      candidate=$(/usr/bin/plutil -extract "$key" raw -o - "$work_dir/result.json" 2>/dev/null)
      if [[ "$candidate" == [A-Z][A-Z] && "$candidate" != XX && "$candidate" != ZZ ]]; then
        found_ip=$(/usr/bin/plutil -extract ip raw -o - "$work_dir/result.json" 2>/dev/null)
        [[ "$found_ip" != [0-9a-fA-F.:]## ]] && found_ip=""
        country="$candidate"; public_ip="${found_ip:--}"; source_name="$endpoint"
        return 0
      fi
    fi
  done
  return 1
}
setopt extendedglob
if [[ -n "$proxy_url" ]] && query_route proxy; then
  route_name="系统代理"
elif query_route direct; then
  if [[ -n "$proxy_url" ]]; then
    route_name="代理查询失败，使用直连／系统路由结果"
  else
    route_name="系统路由（直连或 TUN／VPN）"
  fi
fi

stale=0
if [[ -n "$country" ]]; then
  checked_at=$(/bin/date '+%Y-%m-%d %H:%M:%S %z')
  printf '%s\t%s\t%s\t%s\t%s\n' "$country" "$public_ip" "$checked_at" "$route_name" "$source_name" > "$work_dir/cache.tsv"
  /bin/mv -f "$work_dir/cache.tsv" "$cache_file" 2>/dev/null
elif [[ -r "$cache_file" ]]; then
  # Read data only; never execute cached content.
  IFS=$'\t' read -r country public_ip checked_at route_name source_name < "$cache_file"
  stale=1
fi

if [[ "$country" == [A-Z][A-Z] ]]; then
  flag=""
  for i in 1 2; do
    code=$(printf '%d' "'${country[$i]}")
    hex=$(printf '%08x' $((code + 127397)))
    flag+="$(printf '%b' "\\U${hex}")"
  done
  print -r -- "$flag"
  print -- '---'
  (( stale )) && print -- '查询暂不可用，以下为上次成功结果'
  print -r -- "国家：$country"
  [[ -n "$public_ip" ]] && print -r -- "公网 IP：$public_ip"
  print -r -- "查询时间：$checked_at"
  print -r -- "查询路径：$route_name"
  print -r -- "查询服务：$source_name"
else
  print -- '🌐'
  print -- '---'
  print -- '暂未取得国家信息，联网后将自动重试'
fi
print -- '---'
print -- '立即刷新 | refresh=true'
