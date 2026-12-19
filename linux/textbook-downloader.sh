#!/bin/sh
# 国家中小学智慧教育平台 · 电子教材下载器（纯 POSIX shell 实现）
# 依赖：POSIX sh、curl、awk、sed、grep 等基础命令行工具；不依赖 Node.js / Python。

set -u

VERSION="1.0.1"
TAB=$(printf '\t')
UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

QUIET=0
FORCE=0
INFO_MODE=0
HELP=0
SHOW_VERSION=0
DIR=""
OUTPUT=""
MIRROR=""
INPUT_COUNT=0
INTERACTIVE=0
TMP_DIR=""
CURRENT_PART=""
LAST_ERROR=""
DOWNLOADED_SIZE=0
STAT_DOWNLOADED=0
STAT_SKIPPED=0
STAT_INFO=0
STAT_FAILED=0

cleanup() {
  if [ -n "${CURRENT_PART:-}" ]; then
    rm -f -- "$CURRENT_PART" 2>/dev/null || true
  fi
  if [ -n "${TMP_DIR:-}" ]; then
    rm -rf -- "$TMP_DIR" 2>/dev/null || true
  fi
}

error() {
  printf '错误：%s\n' "$1" >&2
}

say() {
  if [ "${QUIET:-0}" -eq 0 ]; then
    printf '%s\n' "$1"
  fi
}

show_help() {
  cat <<EOF
教材下载器 v${VERSION}
从国家中小学智慧教育平台（basic.smartedu.cn）下载「电子教材」的官方 PDF 原文。
纯 shell 实现：POSIX sh + curl + awk，无需 Node.js / Python。

用法：
  textbook-downloader.sh [选项] <链接或 contentId>...
  textbook-downloader.sh                不带参数时进入交互模式

选项：
  -d, --dir <目录>      保存到指定目录（默认：当前用户的「下载」文件夹，即 ~/Downloads）
  -o, --output <文件名> 指定单本教材的保存文件名（可省略 .pdf 后缀；相对默认或指定目录）
  -f, --force           已存在时重新下载并覆盖
  -i, --info            只显示教材信息，不下载
      --mirror <1-3>    优先使用的 CDN 节点（失败时仍会自动切换）
  -q, --quiet           安静模式（不显示下载过程）
  -h, --help            显示本帮助
  -v, --version         显示版本号

示例：
  textbook-downloader.sh "https://basic.smartedu.cn/tchMaterial/detail?...contentId=..."
  textbook-downloader.sh 81264e9e-22bc-4289-8389-13b40433b5ba
  textbook-downloader.sh <链接> -d ~/电子课本
  textbook-downloader.sh <链接> -o "八年级上册数学.pdf" --force
EOF
}

add_input() {
  printf '%s\n' "$1" >> "$INPUT_FILE"
  INPUT_COUNT=$((INPUT_COUNT + 1))
}

parse_args() {
  while [ "$#" -gt 0 ]; do
    arg=$1
    shift
    case "$arg" in
      --)
        while [ "$#" -gt 0 ]; do
          add_input "$1"
          shift
        done
        ;;
      -h|--help) HELP=1 ;;
      -v|--version) SHOW_VERSION=1 ;;
      -f|--force) FORCE=1 ;;
      -i|--info) INFO_MODE=1 ;;
      -q|--quiet) QUIET=1 ;;
      -d|--dir|--out-dir)
        if [ "$#" -eq 0 ] || [ -z "$1" ]; then
          error "选项 $arg 缺少参数。"
          return 2
        fi
        DIR=$1
        shift
        ;;
      -o|--output)
        if [ "$#" -eq 0 ] || [ -z "$1" ]; then
          error "选项 $arg 缺少参数。"
          return 2
        fi
        OUTPUT=$1
        shift
        ;;
      --mirror)
        if [ "$#" -eq 0 ] || [ -z "$1" ]; then
          error "选项 $arg 缺少参数。"
          return 2
        fi
        case "$1" in
          1|2|3) MIRROR=$1 ;;
          *) error "--mirror 只能是 1、2 或 3。"; return 2 ;;
        esac
        shift
        ;;
      --dir=*)
        DIR=${arg#--dir=}
        if [ -z "$DIR" ]; then
          error "选项 --dir 缺少参数。"
          return 2
        fi
        ;;
      --out-dir=*)
        DIR=${arg#--out-dir=}
        if [ -z "$DIR" ]; then
          error "选项 --out-dir 缺少参数。"
          return 2
        fi
        ;;
      --output=*)
        OUTPUT=${arg#--output=}
        if [ -z "$OUTPUT" ]; then
          error "选项 --output 缺少参数。"
          return 2
        fi
        ;;
      --mirror=*)
        val=${arg#--mirror=}
        case "$val" in
          1|2|3) MIRROR=$val ;;
          *) error "--mirror 只能是 1、2 或 3。"; return 2 ;;
        esac
        ;;
      -)
        add_input "$arg"
        ;;
      -*)
        error "未知选项：$arg
运行 textbook-downloader.sh --help 查看用法。"
        return 2
        ;;
      *)
        add_input "$arg"
        ;;
    esac
  done
  return 0
}

extract_content_id() {
  input=$1
  zw=$(printf '\342\200\213\342\200\214\342\200\215\357\273\277')
  input=$(printf '%s' "$input" | tr -d "$zw")
  input=$(printf '%s' "$input" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  if [ -z "$input" ]; then
    error "输入为空：请提供教材链接或 contentId。"
    return 1
  fi

  id=""
  if printf '%s' "$input" | grep -Eiq '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'; then
    id=$input
  else
    id=$(printf '%s' "$input" | sed -n 's/.*[Cc][Oo][Nn][Tt][Ee][Nn][Tt][Ii][Dd]=\([^&]*\).*/\1/p' | head -n 1)
    if [ -n "$id" ] && ! printf '%s' "$id" | grep -Eiq '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'; then
      id=""
    fi
    if [ -z "$id" ]; then
      id=$(printf '%s' "$input" | LC_ALL=C awk '{
        if (match($0, /[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/)) {
          print substr($0, RSTART, RLENGTH)
        }
      }')
    fi
  fi

  if [ -z "$id" ]; then
    error "无法从输入中识别 contentId：$input
请粘贴形如 https://basic.smartedu.cn/tchMaterial/detail?...contentId=... 的教材链接。"
    return 1
  fi
  id=$(printf '%s' "$id" | tr 'A-F' 'a-f')
  printf '%s\n' "$id"
}

format_bytes() {
  LC_ALL=C awk -v n="$1" 'BEGIN {
    if (n !~ /^[0-9]+([.][0-9]+)?$/ || n + 0 <= 0) { print "0 B"; exit }
    units[0] = "B"; units[1] = "KB"; units[2] = "MB"; units[3] = "GB"
    i = 0
    v = n + 0
    while (v >= 1024 && i < 3) { v /= 1024; i++ }
    if (i == 0) printf "%.0f %s\n", v, units[i]
    else printf "%.2f %s\n", v, units[i]
  }' </dev/null
}

sanitize_filename() {
  # 在 C locale 下按字节处理 UTF-8，避免系统 locale 为 C 时截断半个汉字。
  name=$(printf '%s' "$1" | LC_ALL=C awk '
  BEGIN {
    for (i = 1; i < 256; i++) ord[sprintf("%c", i)] = i
  }
  function u8len(b) {
    if (b < 128) return 1
    if (b >= 194 && b <= 223) return 2
    if (b >= 224 && b <= 239) return 3
    if (b >= 240 && b <= 244) return 4
    return 1
  }
  {
    s = $0
    gsub(/[<>:"\/\\|?*]/, "_", s)
    gsub(/[[:cntrl:]]/, "_", s)
    gsub(/[[:space:]]+/, " ", s)
    sub(/^[ ]+/, "", s)
    sub(/[ ]+$/, "", s)
    n = length(s)
    out = ""
    chars = 0
    bytes = 0
    i = 1
    while (i <= n) {
      b = ord[substr(s, i, 1)]
      l = u8len(b)
      if (l > 1) {
        if (i + l - 1 > n) {
          l = 1
        } else {
          ok = 1
          for (j = 1; j < l; j++) {
            bj = ord[substr(s, i + j, 1)]
            if (bj < 128 || bj > 191) {
              ok = 0
              break
            }
          }
          if (!ok) l = 1
        }
      }
      if (chars + 1 > 100 || bytes + l > 240) break
      out = out substr(s, i, l)
      chars++
      bytes += l
      i += l
    }
    sub(/[. ]+$/, "", out)
    low = tolower(out)
    if (low ~ /^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\..*)?$/) out = "_" out
    print out
  }')
  if [ -z "$name" ]; then
    name="未命名教材"
  fi
  printf '%s' "$name"
}

url_host() {
  printf '%s' "$1" | sed -e 's#^[a-zA-Z][a-zA-Z0-9+.-]*://##' -e 's#[/?#].*$##'
}

file_size() {
  if [ -f "$1" ]; then
    wc -c < "$1" | tr -d ' '
  else
    printf '0'
  fi
}

# 解析平台返回的 JSON，按 TAB 分隔输出字段：
# TITLE / PROVIDER / PAGES / SIZE / ID / TAG / HAS_SOURCE / STORAGE
parse_metadata() {
  LC_ALL=C awk -v mirror="${MIRROR:-}" '
  function hexval(h,   i, c, d, v) {
    if (length(h) != 4) return -1
    v = 0
    for (i = 1; i <= 4; i++) {
      c = tolower(substr(h, i, 1))
      d = index("0123456789abcdef", c) - 1
      if (d < 0) return -1
      v = v * 16 + d
    }
    return v
  }
  function utf8(cp) {
    if (cp < 0) cp = 65533
    if (cp < 128) return sprintf("%c", cp)
    if (cp < 2048) return sprintf("%c%c", 192 + int(cp / 64), 128 + (cp % 64))
    if (cp < 65536) return sprintf("%c%c%c", 224 + int(cp / 4096), 128 + (int(cp / 64) % 64), 128 + (cp % 64))
    return sprintf("%c%c%c%c", 240 + int(cp / 262144), 128 + (int(cp / 4096) % 64), 128 + (int(cp / 64) % 64), 128 + (cp % 64))
  }
  function skipws(   c) {
    while (pos <= len) {
      c = substr(s, pos, 1)
      if (c == " " || c == "\t" || c == "\n" || c == "\r") {
        pos++
        continue
      }
      break
    }
  }
  function parse_string(   c, out, esc, u, cp, cp2) {
    out = ""
    if (substr(s, pos, 1) != "\"") {
      bad = 1
      return ""
    }
    pos++
    while (pos <= len) {
      c = substr(s, pos, 1)
      if (c == "\"") {
        pos++
        return out
      }
      if (c == "\\") {
        pos++
        esc = substr(s, pos, 1)
        if (esc == "\"") { out = out "\""; pos++ }
        else if (esc == "\\") { out = out "\\"; pos++ }
        else if (esc == "/") { out = out "/"; pos++ }
        else if (esc == "b") { out = out sprintf("%c", 8); pos++ }
        else if (esc == "f") { out = out sprintf("%c", 12); pos++ }
        else if (esc == "n") { out = out "\n"; pos++ }
        else if (esc == "r") { out = out "\r"; pos++ }
        else if (esc == "t") { out = out "\t"; pos++ }
        else if (esc == "u") {
          u = substr(s, pos + 1, 4)
          cp = hexval(u)
          pos += 5
          if (cp >= 55296 && cp <= 56319 && substr(s, pos, 2) == "\\u") {
            cp2 = hexval(substr(s, pos + 2, 4))
            if (cp2 >= 56320 && cp2 <= 57343) {
              cp = 65536 + (cp - 55296) * 1024 + (cp2 - 56320)
              pos += 6
            }
          }
          out = out utf8(cp)
        }
        else {
          out = out esc
          pos++
        }
        continue
      }
      if (c == "\n") { bad = 1; return out }
      out = out c
      pos++
    }
    bad = 1
    return out
  }
  function parse_literal(path,   start, c) {
    start = pos
    while (pos <= len) {
      c = substr(s, pos, 1)
      if (c == "," || c == "}" || c == "]" || c == " " || c == "\t" || c == "\n" || c == "\r") break
      pos++
    }
    if (pos == start) { bad = 1; return }
    V[path] = substr(s, start, pos - start)
  }
  function parse_value(path,   c) {
    skipws()
    c = substr(s, pos, 1)
    if (c == "{") { parse_object(path); return }
    if (c == "[") { parse_array(path); return }
    if (c == "\"") { V[path] = parse_string(); return }
    if (c == "") { bad = 1; return }
    parse_literal(path)
  }
  function parse_object(path,   key, child, c) {
    pos++
    skipws()
    if (substr(s, pos, 1) == "}") { pos++; return }
    while (pos <= len) {
      skipws()
      if (substr(s, pos, 1) != "\"") { bad = 1; return }
      key = parse_string()
      if (bad) return
      child = (path == "" ? key : path "." key)
      skipws()
      if (substr(s, pos, 1) != ":") { bad = 1; return }
      pos++
      if (path == "" && key == "ti_items") {
        skipws()
        if (substr(s, pos, 1) == "[") has_ti_items = 1
      }
      parse_value(child)
      if (bad) return
      skipws()
      c = substr(s, pos, 1)
      if (c == ",") { pos++; continue }
      if (c == "}") { pos++; return }
      bad = 1
      return
    }
    bad = 1
  }
  function parse_array(path,   i, child, c) {
    pos++
    skipws()
    if (substr(s, pos, 1) == "]") { pos++; return }
    i = 0
    while (pos <= len) {
      child = (path == "" ? i : path "." i)
      parse_value(child)
      if (bad) return
      i++
      skipws()
      c = substr(s, pos, 1)
      if (c == ",") { pos++; continue }
      if (c == "]") { pos++; return }
      bad = 1
      return
    }
    bad = 1
  }
  function item_exists(i) {
    if (V["ti_items." i ".ti_file_flag"] != "") return 1
    if (V["ti_items." i ".ti_format"] != "") return 1
    if (V["ti_items." i ".ti_size"] != "") return 1
    if (V["ti_items." i ".ti_is_source_file"] != "") return 1
    if (V["ti_items." i ".ti_storages.0"] != "") return 1
    return 0
  }
  function item_is_pdf(i,   j, u) {
    if (tolower(V["ti_items." i ".ti_format"]) == "pdf") return 1
    for (j = 0; j < 50; j++) {
      u = V["ti_items." i ".ti_storages." j]
      if (u == "") continue
      if (tolower(u) ~ /\.pdf($|[?#])/) return 1
    }
    return 0
  }
  function requirement_value(i, name,   j, n) {
    for (j = 0; j < 50; j++) {
      n = V["ti_items." i ".custom_properties.requirements." j ".name"]
      if (n == name) return V["ti_items." i ".custom_properties.requirements." j ".value"]
    }
    return ""
  }
  {
    s = s $0 "\n"
  }
  END {
    len = length(s)
    pos = 1
    parse_value("")
    skipws()
    if (pos <= len) bad = 1
    if (bad) { print "返回的不是有效 JSON" > "/dev/stderr"; exit 3 }
    if (!has_ti_items) { print "返回数据中没有教材文件列表" > "/dev/stderr"; exit 3 }

    title = V["global_title.zh-CN"]
    if (title == "") title = V["global_title.zh-Hans"]
    if (title == "") title = V["global_title.zh"]
    if (title == "") title = V["global_title.en-US"]
    if (title == "") title = V["title"]
    if (title == "") title = V["id"]
    if (title == "") title = V["global_resource_id"]
    if (title == "") title = "未命名教材"
    gsub(/^[ \t]+/, "", title)
    gsub(/[ \t]+$/, "", title)

    provider = ""
    for (i = 0; i < 100; i++) {
      v = V["provider_list." i ".name"]
      if (v == "") v = V["provider_list." i]
      if (v != "") provider = provider (provider == "" ? "" : "、") v
    }

    src = -1
    for (i = 0; i < 1000; i++) {
      if (!item_exists(i)) continue
      if (V["ti_items." i ".ti_file_flag"] == "source" && item_is_pdf(i)) { src = i; break }
    }
    if (src < 0) {
      for (i = 0; i < 1000; i++) {
        if (!item_exists(i)) continue
        if (V["ti_items." i ".ti_is_source_file"] == "true" && item_is_pdf(i)) { src = i; break }
      }
    }
    if (src < 0) {
      for (i = 0; i < 1000; i++) {
        if (!item_exists(i)) continue
        if (V["ti_items." i ".ti_file_flag"] != "thumbnail" && item_is_pdf(i)) { src = i; break }
      }
    }

    pages = ""
    size = ""
    if (src >= 0) {
      pages = requirement_value(src, "pagesize")
      size = V["ti_items." src ".ti_size"]
    }
    if (pages == "") {
      for (i = 0; i < 1000; i++) {
        if (!item_exists(i)) continue
        pages = requirement_value(i, "pagesize")
        if (pages != "") break
      }
    }
    if (size == "") size = V["size"]
    if (size !~ /^[0-9]+$/) size = "0"
    if (pages !~ /^[0-9]+$/) pages = ""

    id = V["id"]
    if (id == "") id = V["global_resource_id"]

    printf "TITLE\t%s\n", title
    printf "PROVIDER\t%s\n", provider
    printf "PAGES\t%s\n", pages
    printf "SIZE\t%s\n", size
    printf "ID\t%s\n", id

    for (i = 0; i < 200; i++) {
      t = V["tag_list." i ".tag_name"]
      if (t == "" || (t in tag_seen)) continue
      tag_seen[t] = 1
      printf "TAG\t%s\n", t
    }

    if (src < 0) {
      printf "HAS_SOURCE\t0\n"
      exit 0
    }
    printf "HAS_SOURCE\t1\n"

    n = 0
    for (j = 0; j < 100; j++) {
      u = V["ti_items." src ".ti_storages." j]
      if (u == "") continue
      if (u !~ /^https?:\/\//) continue
      gsub(/-private\./, ".", u)
      if (u in seen_url) continue
      seen_url[u] = 1
      n++
      urls[n] = u
    }

    if (mirror == "1") { ord[1] = 1; ord[2] = 2; ord[3] = 3; ord[4] = 99 }
    else if (mirror == "2") { ord[1] = 2; ord[2] = 1; ord[3] = 3; ord[4] = 99 }
    else if (mirror == "3") { ord[1] = 3; ord[2] = 1; ord[3] = 2; ord[4] = 99 }
    else { ord[1] = 1; ord[2] = 2; ord[3] = 3; ord[4] = 99 }

    for (p = 1; p <= 4; p++) {
      for (j = 1; j <= n; j++) {
        host = urls[j]
        sub(/^https?:\/\//, "", host)
        sub(/[\/?#].*$/, "", host)
        node = 99
        if (host ~ /^r1-/) node = 1
        else if (host ~ /^r2-/) node = 2
        else if (host ~ /^r3-/) node = 3
        if (node == ord[p]) printf "STORAGE\t%s\n", urls[j]
      }
    }
  }
  ' "$1"
}

fetch_and_parse() {
  cid=$1
  failures=""
  only_not_found=1
  for host in s-file-1.ykt.cbern.com.cn s-file-2.ykt.cbern.com.cn s-file-3.ykt.cbern.com.cn; do
    url="https://$host/zxx/ndrv2/resources/tch_material/details/$cid.json"
    json="$TMP_DIR/meta.json"
    errfile="$TMP_DIR/meta.err"
    status=""
    if status=$(curl -sS -L --connect-timeout 20 --max-time 20 \
      -A "$UA" -e "https://basic.smartedu.cn/" -H "Accept: application/json" \
      -o "$json" -w '%{http_code}' "$url" 2>"$errfile"); then
      if [ "$status" = "200" ]; then
        if parse_metadata "$json" > "$FIELDS_FILE" 2>"$errfile"; then
          return 0
        fi
        msg=$(tr '\n' ' ' < "$errfile" | sed 's/[[:space:]]*$//')
        failures="$failures$host: ${msg:-返回的不是有效 JSON}；"
        only_not_found=0
        continue
      fi
      failures="$failures$host: HTTP $status；"
      if [ "$status" != "404" ]; then
        only_not_found=0
      fi
    else
      msg=$(tr '\n' ' ' < "$errfile" | sed 's/[[:space:]]*$//')
      failures="$failures$host: ${msg:-请求失败}；"
      only_not_found=0
    fi
  done

  if [ "$only_not_found" -eq 1 ]; then
    error "未找到该教材（contentId：$cid）。请确认它是国家中小学智慧教育平台的「电子教材」链接。"
  else
    error "获取教材信息失败：$failures"
  fi
  return 1
}

download_file() {
  url=$1
  target=$2
  expected=$3
  part="$target.part"
  headers="$TMP_DIR/headers"
  errfile="$TMP_DIR/dl.err"
  DOWNLOADED_SIZE=0
  LAST_ERROR=""
  rm -f -- "$part"
  CURRENT_PART=$part

  info=""
  if info=$(curl -sS -L --connect-timeout 30 --speed-time 60 --speed-limit 1 \
    -A "$UA" -e "https://basic.smartedu.cn/" \
    -D "$headers" -o "$part" -w '%{http_code}\t%{size_download}\t%{time_total}' "$url" 2>"$errfile" </dev/null); then
    status=$(printf '%s' "$info" | awk -F '\t' '{ print $1 }')
    if [ "$status" != "200" ]; then
      LAST_ERROR="HTTP $status"
      rm -f -- "$part"
      CURRENT_PART=""
      return 1
    fi
  else
    msg=$(tr '\n' ' ' < "$errfile" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    LAST_ERROR="无法连接：${msg:-curl 请求失败}"
    rm -f -- "$part"
    CURRENT_PART=""
    return 1
  fi

  ctype=$(tr -d '\r' < "$headers" | awk '
    /^HTTP\// { ct = "" }
    {
      line = tolower($0)
      if (line ~ /^content-type:/) {
        sub(/^content-type:[[:space:]]*/, "", line)
        ct = line
      }
    }
    END { print ct }')
  case "$ctype" in
    *text/html*|*application/xml*)
      LAST_ERROR="服务器返回了网页而不是 PDF（Content-Type: $ctype）"
      rm -f -- "$part"
      CURRENT_PART=""
      return 1
      ;;
  esac

  magic=$(head -c 5 -- "$part" 2>/dev/null || true)
  if [ "$magic" != "%PDF-" ]; then
    LAST_ERROR="返回的数据不是 PDF 文件（文件头校验失败）"
    rm -f -- "$part"
    CURRENT_PART=""
    return 1
  fi

  actual=$(file_size "$part")
  expected_eff=$expected
  case "$expected_eff" in
    ''|*[!0-9]*) expected_eff=0 ;;
  esac
  if [ "$expected_eff" -eq 0 ]; then
    clen=$(tr -d '\r' < "$headers" | awk '
      /^HTTP\// { cl = "" }
      {
        line = tolower($0)
        if (line ~ /^content-length:/) {
          sub(/^content-length:[[:space:]]*/, "", line)
          cl = line
        }
      }
      END { print cl }')
    case "$clen" in
      ''|*[!0-9]*) clen=0 ;;
    esac
    expected_eff=$clen
  fi
  if [ "$expected_eff" -gt 0 ] && [ "$actual" -ne "$expected_eff" ]; then
    LAST_ERROR="下载大小不符：期望 $expected_eff 字节，实际 $actual 字节"
    rm -f -- "$part"
    CURRENT_PART=""
    return 1
  fi

  DOWNLOADED_SIZE=$actual
  return 0
}

download_with_fallback() {
  target=$1
  expected=$2
  urls_file=$3
  count=$(wc -l < "$urls_file" | tr -d ' ')
  if [ "$count" -eq 0 ]; then
    error "教材条目里没有可用的下载地址。"
    return 1
  fi

  part="$target.part"
  rm -f -- "$part"
  index=0
  last="无"
  while IFS= read -r url; do
    if [ -z "$url" ]; then
      continue
    fi
    index=$((index + 1))
    host=$(url_host "$url")
    say "  下载节点 $index/$count：$host"
    if download_file "$url" "$target" "$expected"; then
      if mv -f -- "$part" "$target"; then
        CURRENT_PART=""
        say "  下载完成：$(format_bytes "$DOWNLOADED_SIZE")，保存到：$target"
        return 0
      fi
      error "无法保存文件：$target"
      rm -f -- "$part"
      CURRENT_PART=""
      return 1
    fi
    last=$LAST_ERROR
    if [ "$index" -lt "$count" ]; then
      say "  节点不可用：$last，自动切换下一个节点…"
    else
      say "  节点不可用：$last"
    fi
  done < "$urls_file"

  error "所有下载节点都失败了（共尝试 $count 个），最后错误：$last"
  return 1
}

process_one() {
  raw=$1
  if ! cid=$(extract_content_id "$raw"); then
    return 1
  fi

  say ""
  say "正在查询教材信息（$cid）…"
  : > "$FIELDS_FILE"
  if ! fetch_and_parse "$cid"; then
    return 1
  fi

  TITLE=""
  PROVIDER=""
  PAGES=""
  SIZE="0"
  CONTENT_ID=""
  HAS_SOURCE=0
  TAGS=""
  : > "$STORAGES_FILE"
  while IFS="$TAB" read -r key val; do
    case "$key" in
      TITLE) TITLE=$val ;;
      PROVIDER) PROVIDER=$val ;;
      PAGES) PAGES=$val ;;
      SIZE) SIZE=$val ;;
      ID) CONTENT_ID=$val ;;
      TAG)
        if [ -z "$TAGS" ]; then
          TAGS=$val
        else
          TAGS="$TAGS / $val"
        fi
        ;;
      HAS_SOURCE) HAS_SOURCE=$val ;;
      STORAGE) printf '%s\n' "$val" >> "$STORAGES_FILE" ;;
    esac
  done < "$FIELDS_FILE"

  printf '\n《%s》\n' "$TITLE"
  if [ -n "$PROVIDER" ]; then
    printf '  出版：%s\n' "$PROVIDER"
  fi
  spec=""
  if [ -n "$PAGES" ] && [ "$PAGES" != "0" ]; then
    spec="${PAGES} 页"
  fi
  if [ -n "$SIZE" ] && [ "$SIZE" != "0" ]; then
    size_text=$(format_bytes "$SIZE")
    if [ -n "$spec" ]; then
      spec="${spec}，${size_text}"
    else
      spec=$size_text
    fi
  fi
  if [ -n "$spec" ]; then
    printf '  规格：%s\n' "$spec"
  fi
  if [ -n "$TAGS" ]; then
    printf '  标签：%s\n' "$TAGS"
  fi
  printf '  contentId：%s\n' "${CONTENT_ID:-$cid}"

  if [ "$INFO_MODE" -eq 1 ]; then
    STAT_INFO=$((STAT_INFO + 1))
    return 0
  fi

  if [ "$HAS_SOURCE" != "1" ]; then
    error "该资源没有提供可下载的 PDF 原文（可能只有在线阅读版本）。"
    return 1
  fi

  base_name=$(sanitize_filename "$TITLE")
  if [ -n "$OUTPUT" ]; then
    target=$EXPLICIT_TARGET
  else
    target="$OUT_DIR/$base_name.pdf"
  fi

  if [ -e "$target" ] && [ ! -f "$target" ]; then
    error "目标路径已存在但不是文件：$target"
    return 1
  fi

  if [ -e "$target" ] && [ "$FORCE" -eq 0 ]; then
    if [ -n "$OUTPUT" ]; then
      printf '  已存在，跳过：%s\n' "$target"
      printf '  提示：加 --force 可重新下载并覆盖。\n'
      STAT_SKIPPED=$((STAT_SKIPPED + 1))
      return 0
    fi
    if [ "$SIZE" = "0" ] || [ "$(file_size "$target")" = "$SIZE" ]; then
      printf '  已存在且大小一致，跳过：%s\n' "$target"
      printf '  提示：加 --force 可重新下载并覆盖。\n'
      STAT_SKIPPED=$((STAT_SKIPPED + 1))
      return 0
    fi

    n=2
    alternate=""
    while [ "$n" -le 999 ]; do
      candidate="$OUT_DIR/$base_name ($n).pdf"
      if [ ! -e "$candidate" ]; then
        alternate=$candidate
        break
      fi
      if [ -f "$candidate" ] && { [ "$SIZE" = "0" ] || [ "$(file_size "$candidate")" = "$SIZE" ]; }; then
        printf '  已存在且大小一致，跳过：%s\n' "$candidate"
        printf '  提示：加 --force 可重新下载并覆盖。\n'
        STAT_SKIPPED=$((STAT_SKIPPED + 1))
        return 0
      fi
      n=$((n + 1))
    done
    if [ -z "$alternate" ]; then
      error "无法为《$TITLE》生成不重复的文件名。"
      return 1
    fi
    target=$alternate
  fi

  if ! mkdir -p -- "$(dirname -- "$target")"; then
    error "无法创建保存目录：$(dirname -- "$target")"
    return 1
  fi
  say "  保存到：$target"
  if ! download_with_fallback "$target" "$SIZE" "$STORAGES_FILE"; then
    return 1
  fi
  STAT_DOWNLOADED=$((STAT_DOWNLOADED + 1))
  return 0
}

main() {
  TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/textbook-downloader.XXXXXX") || {
    error "无法创建临时目录。"
    return 1
  }
  trap 'cleanup' EXIT
  INPUT_FILE="$TMP_DIR/inputs"
  FIELDS_FILE="$TMP_DIR/fields"
  STORAGES_FILE="$TMP_DIR/storages"
  : > "$INPUT_FILE" || { error "无法创建临时文件。"; return 1; }

  if ! parse_args "$@"; then
    return 2
  fi

  if [ "$HELP" -eq 1 ]; then
    show_help
    return 0
  fi
  if [ "$SHOW_VERSION" -eq 1 ]; then
    printf '教材下载器 v%s\n' "$VERSION"
    return 0
  fi

  answer=""
  if [ "$INPUT_COUNT" -eq 0 ]; then
    INTERACTIVE=1
    printf '\n教材下载器 v%s · 国家中小学智慧教育平台电子教材\n' "$VERSION"
    printf '请粘贴教材页面的链接或 contentId，然后按回车。\n\n'
    printf '链接 > '
    IFS= read -r answer || true
    answer=$(printf '%s' "$answer" | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    if [ -n "$answer" ]; then
      add_input "$answer"
    fi
    if [ "$INPUT_COUNT" -eq 0 ]; then
      printf '\n未输入链接，已退出。\n'
      return 0
    fi
  fi

  if [ -n "$OUTPUT" ] && [ "$INPUT_COUNT" -gt 1 ]; then
    error "--output 一次只能指定一本教材；下载多本时请改用 --dir。"
    return 2
  fi

  if ! command -v curl >/dev/null 2>&1; then
    error "需要 curl，请先安装 curl。"
    return 1
  fi
  if ! command -v awk >/dev/null 2>&1; then
    error "需要 awk，请先安装 awk（gawk 或 mawk）。"
    return 1
  fi

  if [ -z "$DIR" ]; then
    if [ -z "${HOME:-}" ]; then
      error "无法确定 HOME 目录，请使用 --dir 指定保存目录。"
      return 2
    fi
    OUT_DIR="$HOME/Downloads"
  else
    case "$DIR" in
      /*) OUT_DIR=$DIR ;;
      *) OUT_DIR="$(pwd)/$DIR" ;;
    esac
  fi

  EXPLICIT_TARGET=""
  if [ -n "$OUTPUT" ]; then
    case "$OUTPUT" in
      /*) EXPLICIT_TARGET=$OUTPUT ;;
      *) EXPLICIT_TARGET="$OUT_DIR/$OUTPUT" ;;
    esac
    if ! printf '%s' "$EXPLICIT_TARGET" | grep -iq '\.pdf$'; then
      EXPLICIT_TARGET="$EXPLICIT_TARGET.pdf"
    fi
  fi

  index=0
  while IFS= read -r input; do
    index=$((index + 1))
    if [ "$INPUT_COUNT" -gt 1 ]; then
      printf '\n[%d/%d]\n' "$index" "$INPUT_COUNT"
    fi
    if ! process_one "$input"; then
      STAT_FAILED=$((STAT_FAILED + 1))
    fi
  done < "$INPUT_FILE"

  if [ "$INPUT_COUNT" -gt 1 ]; then
    parts=""
    if [ "$STAT_DOWNLOADED" -gt 0 ]; then
      parts="下载 $STAT_DOWNLOADED 本"
    fi
    if [ "$STAT_SKIPPED" -gt 0 ]; then
      parts="${parts:+$parts，}跳过 $STAT_SKIPPED 本"
    fi
    if [ "$STAT_INFO" -gt 0 ]; then
      parts="${parts:+$parts，}查看 $STAT_INFO 本"
    fi
    if [ "$STAT_FAILED" -gt 0 ]; then
      parts="${parts:+$parts，}失败 $STAT_FAILED 本"
    fi
    printf '\n处理完毕：%s。\n' "$parts"
  fi

  if [ "$STAT_FAILED" -gt 0 ]; then
    return 1
  fi
  return 0
}

if [ "${TEXTBOOK_DOWNLOADER_NO_MAIN:-0}" != "1" ]; then
  main "$@"
  status=$?
  if [ "${INTERACTIVE:-0}" -eq 1 ] && [ -t 0 ] && [ -t 1 ]; then
    printf '\n按回车键退出...'
    IFS= read -r _ || true
  fi
  exit "$status"
fi
