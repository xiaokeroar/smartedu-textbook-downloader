#!/bin/sh
# 教材下载器纯 shell 版测试：不联网，使用 fake curl 模拟平台接口与 CDN。
set -u

BASE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/textbook-downloader-test.XXXXXX")

cleanup() {
  rm -rf -- "$WORK"
}
trap 'cleanup' EXIT

PASS=0
FAIL=0

t_pass() {
  PASS=$((PASS + 1))
  printf 'ok %d - %s\n' "$PASS" "$1"
}

t_fail() {
  FAIL=$((FAIL + 1))
  printf 'not ok - %s\n' "$1"
  shift
  for line in "$@"; do
    printf '# %s\n' "$line"
  done
}

t_eq() {
  if [ "$2" = "$3" ]; then
    t_pass "$1"
  else
    t_fail "$1" "expected: $3" "actual: $2"
  fi
}

t_contains() {
  case "$2" in
    *"$3"*) t_pass "$1" ;;
    *) t_fail "$1" "expected to contain: $3" "actual: $2" ;;
  esac
}

t_not_contains() {
  case "$2" in
    *"$3"*) t_fail "$1" "expected not to contain: $3" "actual: $2" ;;
    *) t_pass "$1" ;;
  esac
}

t_exists() {
  if [ -e "$2" ]; then t_pass "$1"; else t_fail "$1" "missing: $2"; fi
}

t_not_exists() {
  if [ -e "$2" ]; then t_fail "$1" "unexpected: $2"; else t_pass "$1"; fi
}

t_size() {
  if [ -f "$2" ]; then
    actual=$(wc -c < "$2" | tr -d ' ')
    t_eq "$1" "$actual" "$3"
  else
    t_fail "$1" "missing file: $2"
  fi
}

# 基础夹具
mkdir -p "$WORK/bin" "$WORK/home"
cat > "$WORK/meta.json" <<'JSON'
{
  "id": "81264e9e-22bc-4289-8389-13b40433b5ba",
  "global_title": { "zh-CN": "测试 教材" },
  "provider_list": [{ "name": "测试出版社" }],
  "tag_list": [{ "tag_name": "电子教材" }, { "tag_name": "数学" }, { "tag_name": "数学" }],
  "ti_items": [
    {
      "ti_file_flag": "thumbnail",
      "ti_format": "jpg",
      "ti_storages": ["https://r1-ndr-private.ykt.cbern.com.cn/x.jpg"]
    },
    {
      "ti_file_flag": "source",
      "ti_format": "pdf",
      "ti_is_source_file": true,
      "ti_size": 99,
      "ti_storages": [
        "https://r1-ndr-private.ykt.cbern.com.cn/book.pdf",
        "https://r2-ndr-private.ykt.cbern.com.cn/book.pdf",
        "https://r3-ndr-private.ykt.cbern.com.cn/book.pdf",
        "https://r1-ndr-private.ykt.cbern.com.cn/book.pdf"
      ],
      "custom_properties": { "requirements": [{ "name": "pagesize", "value": "182" }] }
    }
  ]
}
JSON
cat > "$WORK/meta-nosource.json" <<'JSON'
{
  "id": "81264e9e-22bc-4289-8389-13b40433b5ba",
  "global_title": { "zh-CN": "没有原文" },
  "provider_list": [{ "name": "无出版社" }],
  "ti_items": [
    { "ti_file_flag": "thumbnail", "ti_format": "jpg", "ti_storages": ["https://r1-ndr-private.ykt.cbern.com.cn/x.jpg"] }
  ]
}
JSON
cat > "$WORK/meta-title.json" <<'JSON'
{
  "id": "81264e9e-22bc-4289-8389-13b40433b5ba",
  "global_title": { "zh-CN": "A/B:C 教材." },
  "provider_list": [{ "name": "P" }],
  "ti_items": [
    { "ti_file_flag": "source", "ti_format": "pdf", "ti_size": 99, "ti_storages": ["https://r2-ndr-private.ykt.cbern.com.cn/book.pdf"] }
  ]
}
JSON
printf '%s\n' '{not valid json' > "$WORK/meta-bad.json"

printf '%%PDF-1.4\n' > "$WORK/fake.pdf"
head -c 90 /dev/zero | tr '\0' 'A' >> "$WORK/fake.pdf"
t_size "fake PDF fixture is 99 bytes" "$WORK/fake.pdf" "99"

cat > "$WORK/bin/curl" <<'EOF'
#!/bin/sh
out=""
hdr=""
url=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -o) out=$2; shift 2 ;;
    -D) hdr=$2; shift 2 ;;
    -w|-H|-e|-A|--connect-timeout|--max-time|--speed-time|--speed-limit) shift 2 ;;
    -*) shift ;;
    *) url=$1; shift ;;
  esac
done
if [ -n "${FAKE_LOG:-}" ]; then
  printf '%s\n' "$url" >> "$FAKE_LOG"
fi
case "$url" in
  *details/*.json)
    case "$url" in
      *00000000-0000-0000-0000-000000000000*)
        : > "$out"
        printf '404'
        exit 0
        ;;
    esac
    case "$url" in
      *s-file-1*)
        if [ "${FAKE_META_BAD_FIRST:-0}" = "1" ]; then
          printf '%s\n' '{not valid json' > "$out"
          printf '200'
          exit 0
        fi
        ;;
    esac
    cp "$FAKE_META" "$out"
    printf '200'
    ;;
  *.pdf*)
    fail=0
    for token in ${FAKE_DL_FAIL-r1}; do
      case "$url" in
        *"$token"*) fail=1 ;;
      esac
    done
    if [ "$fail" = "1" ]; then
      printf 'not a pdf' > "$out"
      if [ -n "$hdr" ]; then
        printf 'HTTP/1.1 500 Internal Server Error\r\nContent-Type: text/html\r\n\r\n' > "$hdr"
      fi
      printf '500'
      exit 0
    fi
    cp "$FAKE_PDF" "$out"
    if [ -n "$hdr" ]; then
      printf 'HTTP/1.1 200 OK\r\nContent-Type: application/pdf\r\nContent-Length: 99\r\n\r\n' > "$hdr"
    fi
    printf '200\t99\t0.1'
    ;;
  *)
    : > "$out"
    printf '404'
    ;;
esac
EOF
chmod +x "$WORK/bin/curl"

URL='https://basic.smartedu.cn/tchMaterial/detail?contentId=81264e9e-22bc-4289-8389-13b40433b5ba'
CID='81264e9e-22bc-4289-8389-13b40433b5ba'

# 载入脚本函数（不执行 main）
TEXTBOOK_DOWNLOADER_NO_MAIN=1
. "$BASE/textbook-downloader.sh"
unset TEXTBOOK_DOWNLOADER_NO_MAIN

# 单元测试：contentId 提取
t_eq "extract raw UUID" "$(extract_content_id "  $CID  ")" "$CID"
t_eq "extract uppercase UUID" "$(extract_content_id "81264E9E-22BC-4289-8389-13B40433B5BA")" "$CID"
t_eq "extract from URL" "$(extract_content_id "https://basic.smartedu.cn/tchMaterial/detail?foo=1&contentId=$CID&bar=2")" "$CID"
t_eq "extract UUID anywhere" "$(extract_content_id "前缀-$CID-后缀")" "$CID"
if extract_content_id 'not-a-uuid' >/dev/null 2>"$WORK/extract.err"; then
  t_fail "invalid contentId rejected" "expected failure"
else
  t_pass "invalid contentId rejected"
fi
t_contains "invalid contentId message" "$(cat "$WORK/extract.err")" "无法从输入中识别 contentId"
if extract_content_id '   ' >/dev/null 2>"$WORK/extract.err"; then
  t_fail "empty contentId rejected" "expected failure"
else
  t_pass "empty contentId rejected"
fi

# 单元测试：文件名清理
t_eq "sanitize illegal chars" "$(sanitize_filename 'A/B:C*D?')" 'A_B_C_D_'
t_eq "sanitize trailing dots" "$(sanitize_filename 'name...')" 'name'
t_eq "sanitize reserved name" "$(sanitize_filename 'CON')" '_CON'
long=$(head -c 120 /dev/zero | tr '\0' 'a')
long_name=$(sanitize_filename "$long")
t_eq "sanitize long name chars" "${#long_name}" '100'
cn_40=$(awk 'BEGIN { for (i = 0; i < 40; i++) printf "中" }')
cn_40_name=$(LC_ALL=C sanitize_filename "$cn_40")
t_eq "sanitize UTF-8 keeps 40 chars under C locale" "$(printf '%s' "$cn_40_name" | wc -c | tr -d ' ')" '120'
cn_100=$(awk 'BEGIN { for (i = 0; i < 100; i++) printf "中" }')
cn_100_name=$(LC_ALL=C sanitize_filename "$cn_100")
t_eq "sanitize UTF-8 byte cap keeps 240 bytes" "$(printf '%s' "$cn_100_name" | wc -c | tr -d ' ')" '240'
t_eq "sanitize empty fallback" "$(sanitize_filename '...')" '未命名教材'

# 单元测试：大小格式化
t_eq "format 0" "$(format_bytes 0)" '0 B'
t_eq "format 1024" "$(format_bytes 1024)" '1.00 KB'
t_eq "format 16124406" "$(format_bytes 16124406)" '15.38 MB'

# 单元测试：JSON 解析
parsed=$(parse_metadata "$WORK/meta.json")
t_contains "parse title" "$parsed" "$(printf 'TITLE\t测试 教材')"
t_contains "parse provider" "$parsed" "$(printf 'PROVIDER\t测试出版社')"
t_contains "parse pages" "$parsed" "$(printf 'PAGES\t182')"
t_contains "parse size" "$parsed" "$(printf 'SIZE\t99')"
t_contains "parse id" "$parsed" "$(printf 'ID\t%s' "$CID")"
t_contains "parse tag 1" "$parsed" "$(printf 'TAG\t电子教材')"
t_contains "parse tag 2" "$parsed" "$(printf 'TAG\t数学')"
t_eq "parse tag dedupe" "$(printf '%s\n' "$parsed" | grep -c '^TAG')" '2'
t_contains "parse has source" "$parsed" "$(printf 'HAS_SOURCE\t1')"
t_eq "parse storage dedupe" "$(printf '%s\n' "$parsed" | grep -c '^STORAGE')" '3'
t_contains "parse storage no private" "$parsed" 'https://r1-ndr.ykt.cbern.com.cn/book.pdf'
t_contains "parse storage r3" "$parsed" 'https://r3-ndr.ykt.cbern.com.cn/book.pdf'

MIRROR=2
parsed_m2=$(parse_metadata "$WORK/meta.json")
MIRROR=""
first_m2=$(printf '%s\n' "$parsed_m2" | grep '^STORAGE' | head -n 1)
t_contains "mirror 2 first" "$first_m2" 'https://r2-ndr.ykt.cbern.com.cn/book.pdf'

MIRROR=3
parsed_m3=$(parse_metadata "$WORK/meta.json")
MIRROR=""
first_m3=$(printf '%s\n' "$parsed_m3" | grep '^STORAGE' | head -n 1)
t_contains "mirror 3 first" "$first_m3" 'https://r3-ndr.ykt.cbern.com.cn/book.pdf'

nosrc=$(parse_metadata "$WORK/meta-nosource.json")
t_contains "parse no source flag" "$nosrc" "$(printf 'HAS_SOURCE\t0')"
if parse_metadata "$WORK/meta-bad.json" >/dev/null 2>"$WORK/parse.err"; then
  t_fail "parse invalid JSON rejected" "expected failure"
else
  t_pass "parse invalid JSON rejected"
fi
t_contains "parse invalid JSON message" "$(cat "$WORK/parse.err")" "返回的不是有效 JSON"

# CLI 夹具与运行器
FAKE_META="$WORK/meta.json"
FAKE_DL_FAIL="r1"
FAKE_META_BAD_FIRST=0
FAKE_LOG="$WORK/curl.log"
CLI_HOME="$HOME"
: > "$FAKE_LOG"

run_cli() {
  CLI_OUTPUT=$(env HOME="$CLI_HOME" PATH="$WORK/bin:$PATH" FAKE_META="$FAKE_META" \
    FAKE_PDF="$WORK/fake.pdf" FAKE_DL_FAIL="$FAKE_DL_FAIL" \
    FAKE_META_BAD_FIRST="$FAKE_META_BAD_FIRST" FAKE_LOG="$FAKE_LOG" \
    sh "$BASE/textbook-downloader.sh" "$@" 2>&1)
  CLI_STATUS=$?
}

run_cli_stdin() {
  input=$1
  shift
  CLI_OUTPUT=$(printf '%s\n' "$input" | env HOME="$CLI_HOME" PATH="$WORK/bin:$PATH" \
    FAKE_META="$FAKE_META" FAKE_PDF="$WORK/fake.pdf" FAKE_DL_FAIL="$FAKE_DL_FAIL" \
    FAKE_META_BAD_FIRST="$FAKE_META_BAD_FIRST" FAKE_LOG="$FAKE_LOG" \
    sh "$BASE/textbook-downloader.sh" "$@" 2>&1)
  CLI_STATUS=$?
}

run_cli_noinput() {
  CLI_OUTPUT=$(env HOME="$CLI_HOME" PATH="$WORK/bin:$PATH" FAKE_META="$FAKE_META" \
    FAKE_PDF="$WORK/fake.pdf" FAKE_DL_FAIL="$FAKE_DL_FAIL" \
    FAKE_META_BAD_FIRST="$FAKE_META_BAD_FIRST" FAKE_LOG="$FAKE_LOG" \
    sh "$BASE/textbook-downloader.sh" "$@" < /dev/null 2>&1)
  CLI_STATUS=$?
}

t_exists "shell script exists" "$BASE/textbook-downloader.sh"
if [ -x "$BASE/textbook-downloader.sh" ]; then t_pass "shell script is executable"; else t_fail "shell script is executable"; fi
if [ -x "$BASE/textbook-downloader" ]; then t_pass "command alias is executable"; else t_fail "command alias is executable"; fi
if cmp -s "$BASE/textbook-downloader.sh" "$BASE/textbook-downloader"; then t_pass "command alias matches shell script"; else t_fail "command alias matches shell script"; fi
if sh -n "$BASE/textbook-downloader.sh"; then t_pass "sh -n passes"; else t_fail "sh -n passes"; fi

# CLI：版本 / 帮助 / 参数错误
run_cli --version
t_eq "version exit" "$CLI_STATUS" "0"
t_eq "version text" "$CLI_OUTPUT" "教材下载器 v1.0.1"

run_cli --help
t_eq "help exit" "$CLI_STATUS" "0"
t_contains "help usage" "$CLI_OUTPUT" "用法："
t_contains "help shell note" "$CLI_OUTPUT" "无需 Node.js"

run_cli --bogus
t_eq "unknown option exit 2" "$CLI_STATUS" "2"
t_contains "unknown option message" "$CLI_OUTPUT" "未知选项：--bogus"

run_cli not-a-uuid
t_eq "invalid input exit 1" "$CLI_STATUS" "1"
t_contains "invalid input message" "$CLI_OUTPUT" "无法从输入中识别 contentId"

run_cli "$CID" "$CID" -o x
t_eq "multiple inputs with output exit 2" "$CLI_STATUS" "2"
t_contains "multiple inputs with output message" "$CLI_OUTPUT" "一次只能指定一本教材"

# CLI：--info
rm -rf "$WORK/info-out"
run_cli "$URL" --info -d "$WORK/info-out"
t_eq "info exit" "$CLI_STATUS" "0"
t_contains "info title" "$CLI_OUTPUT" "《测试 教材》"
t_contains "info spec" "$CLI_OUTPUT" "规格：182 页，99 B"
t_contains "info tags" "$CLI_OUTPUT" "标签：电子教材 / 数学"
t_not_exists "info creates no dir" "$WORK/info-out"

# CLI：不支持原文的教材
FAKE_META="$WORK/meta-nosource.json"
run_cli "$URL" --info
t_eq "no-source info exit" "$CLI_STATUS" "0"
t_contains "no-source info title" "$CLI_OUTPUT" "《没有原文》"
run_cli "$URL" -d "$WORK/t-nosrc"
t_eq "no-source download exit" "$CLI_STATUS" "1"
t_contains "no-source download message" "$CLI_OUTPUT" "没有提供可下载的 PDF 原文"
t_not_exists "no-source creates no file" "$WORK/t-nosrc/没有原文.pdf"
FAKE_META="$WORK/meta.json"

# CLI：404 元数据
run_cli 'https://basic.smartedu.cn/tchMaterial/detail?contentId=00000000-0000-0000-0000-000000000000' -d "$WORK/t-404"
t_eq "metadata 404 exit" "$CLI_STATUS" "1"
t_contains "metadata 404 message" "$CLI_OUTPUT" "未找到该教材"

# CLI：下载 + 节点失败自动切换
rm -rf "$WORK/t-dl"
: > "$FAKE_LOG"
run_cli "$URL" -d "$WORK/t-dl"
t_eq "download exit" "$CLI_STATUS" "0"
target="$WORK/t-dl/测试 教材.pdf"
t_exists "download file exists" "$target"
t_size "download file size" "$target" "99"
t_eq "download PDF header" "$(head -c 5 -- "$target")" "%PDF-"
t_contains "download fallback message" "$CLI_OUTPUT" "HTTP 500"
t_contains "download switch message" "$CLI_OUTPUT" "自动切换下一个节点"
t_contains "download completion" "$CLI_OUTPUT" "下载完成：99 B"
t_eq "download attempts r1 then r2" "$(grep -c '\.pdf' "$FAKE_LOG")" "2"

# CLI：重复下载跳过
before_requests=$(grep -c '\.pdf' "$FAKE_LOG")
run_cli "$URL" -d "$WORK/t-dl"
t_eq "skip exit" "$CLI_STATUS" "0"
t_contains "skip message" "$CLI_OUTPUT" "已存在且大小一致，跳过"
after_requests=$(grep -c '\.pdf' "$FAKE_LOG")
t_eq "skip makes no download requests" "$after_requests" "$before_requests"
t_size "skip keeps file" "$target" "99"

# CLI：同名不同大小另存 (2)
rm -rf "$WORK/t-alt"
mkdir -p "$WORK/t-alt"
printf 'old' > "$WORK/t-alt/测试 教材.pdf"
run_cli "$URL" -d "$WORK/t-alt"
t_eq "alternate exit" "$CLI_STATUS" "0"
t_size "alternate keeps old file" "$WORK/t-alt/测试 教材.pdf" "3"
t_exists "alternate creates (2)" "$WORK/t-alt/测试 教材 (2).pdf"
t_size "alternate (2) size" "$WORK/t-alt/测试 教材 (2).pdf" "99"

# CLI：--force 覆盖
rm -rf "$WORK/t-force"
mkdir -p "$WORK/t-force"
printf 'old' > "$WORK/t-force/测试 教材.pdf"
run_cli "$URL" -d "$WORK/t-force" --force
t_eq "force exit" "$CLI_STATUS" "0"
t_size "force overwrites" "$WORK/t-force/测试 教材.pdf" "99"
t_not_exists "force leaves no (2)" "$WORK/t-force/测试 教材 (2).pdf"

# CLI：--output 指定文件名；显式文件名已存在时跳过
rm -rf "$WORK/t-out"
run_cli "$URL" -d "$WORK/t-out" -o custom
t_eq "explicit output exit" "$CLI_STATUS" "0"
t_exists "explicit output appends .pdf" "$WORK/t-out/custom.pdf"
t_size "explicit output size" "$WORK/t-out/custom.pdf" "99"
printf 'bad' > "$WORK/t-out/custom.pdf"
run_cli "$URL" -d "$WORK/t-out" -o custom.pdf
t_eq "explicit output skip exit" "$CLI_STATUS" "0"
t_contains "explicit output skip message" "$CLI_OUTPUT" "已存在，跳过"
t_size "explicit output skip keeps file" "$WORK/t-out/custom.pdf" "3"

# CLI：--quiet
rm -rf "$WORK/t-quiet"
run_cli "$URL" -d "$WORK/t-quiet" --quiet
t_eq "quiet exit" "$CLI_STATUS" "0"
t_contains "quiet keeps summary" "$CLI_OUTPUT" "《测试 教材》"
t_not_contains "quiet hides node progress" "$CLI_OUTPUT" "下载节点"
t_exists "quiet downloads file" "$WORK/t-quiet/测试 教材.pdf"

# CLI：交互模式（stdin）
rm -rf "$WORK/t-stdin"
run_cli_stdin "$URL" -d "$WORK/t-stdin"
t_eq "interactive exit" "$CLI_STATUS" "0"
t_contains "interactive prompt" "$CLI_OUTPUT" "链接 >"
t_exists "interactive downloads file" "$WORK/t-stdin/测试 教材.pdf"

run_cli_noinput
t_eq "empty interactive exit" "$CLI_STATUS" "0"
t_contains "empty interactive message" "$CLI_OUTPUT" "未输入链接，已退出。"

# CLI：默认保存到 HOME/Downloads
rm -rf "$WORK/home/Downloads"
CLI_HOME="$WORK/home"
run_cli "$URL"
t_eq "default dir exit" "$CLI_STATUS" "0"
t_exists "default dir file" "$WORK/home/Downloads/测试 教材.pdf"
CLI_HOME="$HOME"

# CLI：--mirror 优先顺序
rm -rf "$WORK/t-mirror"
: > "$FAKE_LOG"
FAKE_DL_FAIL=""
run_cli "$URL" -d "$WORK/t-mirror" --mirror 2
t_eq "mirror 2 exit" "$CLI_STATUS" "0"
first_pdf=$(grep '\.pdf' "$FAKE_LOG" | head -n 1)
t_contains "mirror 2 requests r2 first" "$first_pdf" 'r2-ndr.ykt.cbern.com.cn'
t_exists "mirror 2 downloads file" "$WORK/t-mirror/测试 教材.pdf"
FAKE_DL_FAIL="r1"

# CLI：文件名清理
rm -rf "$WORK/t-title"
FAKE_META="$WORK/meta-title.json"
run_cli "$URL" -d "$WORK/t-title"
t_eq "sanitized title exit" "$CLI_STATUS" "0"
t_exists "sanitized title file" "$WORK/t-title/A_B_C 教材.pdf"
t_size "sanitized title size" "$WORK/t-title/A_B_C 教材.pdf" "99"
FAKE_META="$WORK/meta.json"

# CLI：第一个元数据镜像返回坏 JSON 时自动切换
rm -rf "$WORK/t-badfirst"
: > "$FAKE_LOG"
FAKE_META_BAD_FIRST=1
run_cli "$URL" -d "$WORK/t-badfirst"
t_eq "bad first metadata exit" "$CLI_STATUS" "0"
t_exists "bad first metadata falls back" "$WORK/t-badfirst/测试 教材.pdf"
t_contains "bad first metadata tries s-file-2" "$(cat "$FAKE_LOG")" 's-file-2.ykt.cbern.com.cn'
FAKE_META_BAD_FIRST=0

# CLI：所有下载节点失败
rm -rf "$WORK/t-allfail"
: > "$FAKE_LOG"
FAKE_DL_FAIL="r1 r2 r3"
run_cli "$URL" -d "$WORK/t-allfail"
t_eq "all nodes fail exit" "$CLI_STATUS" "1"
t_contains "all nodes fail message" "$CLI_OUTPUT" "所有下载节点都失败了"
t_not_exists "all nodes fail no file" "$WORK/t-allfail/测试 教材.pdf"
t_not_exists "all nodes fail no part" "$WORK/t-allfail/测试 教材.pdf.part"
FAKE_DL_FAIL="r1"

# CLI：多输入汇总
rm -rf "$WORK/t-multi"
run_cli "$URL" "$URL" -d "$WORK/t-multi"
t_eq "multi exit" "$CLI_STATUS" "0"
t_contains "multi summary" "$CLI_OUTPUT" "处理完毕：下载 1 本，跳过 1 本"
t_exists "multi file" "$WORK/t-multi/测试 教材.pdf"

# CLI：通过无扩展名别名和直接执行
alias_out=$(env PATH="$WORK/bin:$PATH" FAKE_META="$WORK/meta.json" FAKE_PDF="$WORK/fake.pdf" \
  "$BASE/textbook-downloader" --version 2>&1)
t_eq "alias version" "$alias_out" "教材下载器 v1.0.1"
direct_out=$(env PATH="$WORK/bin:$PATH" FAKE_META="$WORK/meta.json" FAKE_PDF="$WORK/fake.pdf" \
  "$BASE/textbook-downloader.sh" --version 2>&1)
t_eq "direct exec version" "$direct_out" "教材下载器 v1.0.1"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
exit 0
