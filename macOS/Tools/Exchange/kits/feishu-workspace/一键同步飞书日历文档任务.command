#!/bin/bash
set -euo pipefail

# Oddot (奇异点) — Feishu Workspace (Calendar / Docs / Tasks) Export Helper
# Uses official lark-cli (or validates an existing official export) into ~/Documents/Oddot-Imports/feishu-workspace/latest.jsonl

CONNECTOR_ID="feishu-workspace"
DEST_DIR="$HOME/Documents/Oddot-Imports/$CONNECTOR_ID"
OUT_FILE="$DEST_DIR/latest.jsonl"
PORTAL_URL="https://open.feishu.cn/document"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  echo "Usage: $(basename "$0") [optional-existing-export.json|.jsonl]"
  echo "Exports official Feishu Calendar, Docs and Tasks into $OUT_FILE for Oddot."
  exit 0
fi

clear 2>/dev/null || true
cat <<'BANNER'
======================================================================
  奇异点 Oddot · 飞书工作台（日历/文档/任务）一键导出助手
  Oddot Feishu Workspace Exporter (Official lark-cli / Read-Only)
======================================================================
BANNER
echo ""
echo "说明 / Info:"
echo "  - 与内置飞书消息连接器互补，本工具仅做日历、云文档与任务的只读导出。"
echo "  - 严格使用官方 lark-cli 或官方导出 JSON/JSONL，绝不读取客户端私有库。"
echo "  - 若导出失败或结果为空，会自动保留已有 latest.jsonl 不做覆盖。"
echo "  - Output file: $OUT_FILE"
echo ""

pause_if_tty() {
  if [[ -t 0 ]]; then
    read -r -p "按回车键关闭窗口 / Press Enter to close..." _ || true
  fi
}

if [[ -L "$HOME/Documents" || -L "$HOME/Documents/Oddot-Imports" || -L "$DEST_DIR" ]]; then
  echo "安全拦截：导入目录或其上级路径为软链接（symlink），已中止以防越权写入。" >&2
  pause_if_tty
  exit 1
fi
mkdir -p "$HOME/Documents/Oddot-Imports" "$DEST_DIR"
chmod 700 "$HOME/Documents/Oddot-Imports" "$DEST_DIR"

find_python3() {
  local cand
  for cand in \
    "$HOME/Applications/Oddot.app/Contents/Resources/Connector/python/bin/python3.12" \
    "/Applications/Oddot.app/Contents/Resources/Connector/python/bin/python3.12" \
    "/opt/homebrew/bin/python3" \
    "/usr/local/bin/python3"; do
    if [[ -x "$cand" ]]; then
      printf '%s' "$cand"
      return 0
    fi
  done
  cand="$(command -v python3 2>/dev/null || true)"
  if [[ -n "$cand" && "$cand" != "/usr/bin/python3" && -x "$cand" ]]; then
    printf '%s' "$cand"
    return 0
  fi
  if [[ -x "/usr/bin/python3" ]] && { [[ "$(uname -s)" == Linux ]] || xcode-select -p >/dev/null 2>&1; }; then
    # Guarded fallback: avoids unguarded /usr/bin/python3 -I -B Xcode CLT stub crash on clean Macs
    printf '%s' "/usr/bin/python3"
    return 0
  fi
  return 1
}

stage_existing_file() {
  local src="$1"
  src="$(printf '%s' "$src" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e "s/^'//" -e "s/'$//" -e 's/^"//' -e 's/"$//')"
  src="${src//\\ / }"
  if [[ -z "$src" || ! -e "$src" ]]; then
    echo "错误：未找到文件：${src}"
    exit 1
  fi
  if [[ -L "$src" || ! -f "$src" ]]; then
    echo "安全拦截：拒绝软链接或非普通文件。"
    exit 1
  fi

  local base_name ext ext_lower
  base_name="$(basename "$src")"
  case "$base_name" in
    *.*)
      ext="${base_name##*.}"
      ext_lower="$(printf '%s' "$ext" | tr '[:upper:]' '[:lower:]')"
      ;;
    *)
      ext_lower="jsonl"
      ;;
  esac
  case "$ext_lower" in
    json|jsonl|ndjson) ;;
    *)
      echo "错误：不支持的文件格式 .${ext_lower}（仅支持 .json / .jsonl / .ndjson）。"
      exit 1
      ;;
  esac

  if [[ -L "$OUT_FILE" ]]; then
    echo "安全拦截：目标文件为软链接，拒绝覆盖：$OUT_FILE" >&2
    pause_if_tty
    exit 1
  fi
  local tmp_out="$OUT_FILE.tmp.$$"
  local py_bin
  py_bin="$(find_python3 || true)"
  if [[ -n "$py_bin" ]]; then
    if ! "$py_bin" - "$src" "$tmp_out" "$ext_lower" <<'PYEOF'
import json, pathlib, sys
from datetime import datetime, timezone

src = pathlib.Path(sys.argv[1])
dst = pathlib.Path(sys.argv[2])
ext = sys.argv[3]
raw = src.read_bytes()
text = None
for enc in ("utf-8-sig", "utf-8", "gb18030", "gbk"):
    try:
        text = raw.decode(enc)
        break
    except UnicodeDecodeError:
        continue
if text is None:
    raise SystemExit("文件编码不支持（仅支持 UTF-8 / GB18030）")

records = []
if ext in ("jsonl", "ndjson"):
    for ln in text.splitlines():
        s = ln.strip()
        if not s:
            continue
        obj = json.loads(s)
        if isinstance(obj, dict) and obj.get("_type") != "header":
            records.append(obj)
else:
    parsed = json.loads(text)
    if isinstance(parsed, list):
        records = [x for x in parsed if isinstance(x, dict)]
    elif isinstance(parsed, dict):
        tenant = str(parsed.get("tenant_key") or parsed.get("tenant_id") or "default")
        found = False
        for kind, keys in (("calendar", ("calendar", "events")), ("doc", ("docs", "files", "drive")), ("task", ("tasks", "todos"))):
            for k in keys:
                if isinstance(parsed.get(k), list):
                    found = True
                    for item in parsed[k]:
                        if isinstance(item, dict):
                            row = dict(item)
                            row.setdefault("kind", kind)
                            row.setdefault("tenant_key", tenant)
                            records.append(row)
        if not found:
            records = [parsed]

if not records:
    raise SystemExit("EMPTY_RECORDS")

header = {"_type": "header", "source": "feishu-workspace", "exported_at": datetime.now(timezone.utc).isoformat(timespec="seconds")}
with dst.open("w", encoding="utf-8") as fh:
    fh.write(json.dumps(header, ensure_ascii=False) + "\n")
    for r in records:
        fh.write(json.dumps(r, ensure_ascii=False) + "\n")
print(f"已标准化输出 {len(records)} 条飞书工作台记录。")
PYEOF
    then
      rm -f "$tmp_out"
      echo "导出中止：未解析到有效记录，原有 latest.jsonl（如有）已原样保留。"
      exit 1
    fi
  else
    if [[ ! -s "$src" ]]; then
      echo "错误：所选文件为空，未覆盖原有 latest.jsonl。"
      exit 1
    fi
    echo "提示：未检测到本机 Python3，按原文件复制到目标目录（奇异点导入时会自动校验）。"
    if [[ "$ext_lower" == "json" ]]; then
      OUT_FILE="$DEST_DIR/latest.json"
      tmp_out="$OUT_FILE.tmp.$$"
    fi
    cp -p "$src" "$tmp_out"
  fi

  chmod 600 "$tmp_out"
  mv -f "$tmp_out" "$OUT_FILE"
}

if [[ -n "${1:-}" ]]; then
  stage_existing_file "$1"
else
  if command -v lark-cli >/dev/null 2>&1; then
    echo "检测到已安装官方 lark-cli：$(command -v lark-cli)"
    echo "  [1] 使用 lark-cli 只读导出日历、云文档与任务到 latest.jsonl"
    echo "  [2] 导入已有的 JSON/JSONL 文件"
    echo "  [3] 复制示例文件 sample-feishu-workspace.jsonl 体验导入"
    echo ""
    if ! read -r -p "请选择 [1/2/3]: " CHOICE; then echo "已退出（无交互输入）。"; exit 0; fi
    case "${CHOICE:-1}" in
      1)
        PY_BIN="$(find_python3 || true)"
        if [[ -z "$PY_BIN" ]]; then
          echo "错误：合并 lark-cli 多模块导出需要本机 Python3。请安装 Python3 或改用奇异点 OpenAPI 模式。"
          pause_if_tty
          exit 1
        fi
        TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/oddot_feishu_XXXXXX")"
        chmod 700 "$TMP_DIR"
        trap 'rm -rf "$TMP_DIR"' EXIT
        echo "正在通过官方 lark-cli 只读导出（如未登录请先运行 lark-cli auth login）..."

        CAL_OK=0
        DOC_OK=0
        TASK_OK=0
        if lark-cli calendar events list --format json >"$TMP_DIR/calendar.json" 2>/dev/null; then
          CAL_OK=1
        else
          rm -f "$TMP_DIR/calendar.json"
        fi
        if lark-cli drive files list --format json >"$TMP_DIR/docs.json" 2>/dev/null; then
          DOC_OK=1
        else
          rm -f "$TMP_DIR/docs.json"
        fi
        if lark-cli task list --format json >"$TMP_DIR/tasks.json" 2>/dev/null; then
          TASK_OK=1
        else
          rm -f "$TMP_DIR/tasks.json"
        fi

        if [[ "$CAL_OK" -eq 0 && "$DOC_OK" -eq 0 && "$TASK_OK" -eq 0 ]]; then
          echo "错误：lark-cli 日历/文档/任务导出均失败，请先确认已登录（lark-cli auth login）。"
          echo "安全保护：已保留原有 ${OUT_FILE}（如有），未写入空文件。"
          pause_if_tty
          exit 1
        fi

        TMP_OUT="$OUT_FILE.tmp.$$"
        if ! "$PY_BIN" - "$TMP_DIR" "$TMP_OUT" <<'PYEOF'
import json, pathlib, sys
from datetime import datetime, timezone

tmp_dir = pathlib.Path(sys.argv[1])
out_path = pathlib.Path(sys.argv[2])

def load_items(p):
    if not p.exists():
        return []
    raw = p.read_bytes()
    text = None
    for enc in ("utf-8-sig", "utf-8", "gb18030", "gbk"):
        try:
            text = raw.decode(enc)
            break
        except UnicodeDecodeError:
            continue
    if text is None:
        return []
    try:
        data = json.loads(text)
    except Exception:
        return []
    if isinstance(data, list):
        return [x for x in data if isinstance(x, dict)]
    if isinstance(data, dict):
        inner = data.get("data") if isinstance(data.get("data"), dict) else data
        for k in ("items", "files", "events", "tasks", "list", "data"):
            if isinstance(inner.get(k), list):
                return [x for x in inner[k] if isinstance(x, dict)]
    return []

rows = []
for kind, fname in (("calendar", "calendar.json"), ("doc", "docs.json"), ("task", "tasks.json")):
    for item in load_items(tmp_dir / fname):
        obj = dict(item)
        obj.setdefault("kind", kind)
        rows.append(obj)

if not rows:
    raise SystemExit("EMPTY_EXPORT")

header = {"_type": "header", "source": "lark-cli", "exported_at": datetime.now(timezone.utc).isoformat(timespec="seconds")}
with out_path.open("w", encoding="utf-8") as fh:
    fh.write(json.dumps(header, ensure_ascii=False) + "\n")
    for r in rows:
        fh.write(json.dumps(r, ensure_ascii=False) + "\n")
print(f"lark-cli 只读导出完成：共 {len(rows)} 条记录。")
PYEOF
        then
          rm -f "$TMP_OUT"
          echo "提示：本次 lark-cli 未导出任何有效记录，已保留原有 ${OUT_FILE}（如有），未做覆盖。"
          pause_if_tty
          exit 1
        fi
        if [[ -L "$OUT_FILE" ]]; then
          rm -f "$TMP_OUT"
          echo "安全拦截：目标文件为软链接，拒绝覆盖：$OUT_FILE" >&2
          pause_if_tty
          exit 1
        fi
        chmod 600 "$TMP_OUT"
        mv -f "$TMP_OUT" "$OUT_FILE"
        ;;
      2)
        read -r -p "请拖入飞书 JSON/JSONL 文件并按回车 / Drag file here: " MANUAL_SRC || true
        stage_existing_file "$MANUAL_SRC"
        ;;
      3)
        stage_existing_file "$SCRIPT_DIR/sample-feishu-workspace.jsonl"
        ;;
      *)
        echo "已取消 / Cancelled."
        exit 0
        ;;
    esac
  else
    echo "本机尚未检测到官方 lark-cli。"
    echo "  [1] 打开飞书开放平台文档（查看 OpenAPI 授权或官方 CLI 指南）"
    echo "  [2] 导入已导出的飞书 JSON/JSONL 文件"
    echo "  [3] 复制内置示例 sample-feishu-workspace.jsonl 体验离线同步"
    echo ""
    if ! read -r -p "请选择 [1/2/3]: " CHOICE; then echo "已退出（无交互输入）。"; exit 0; fi
    case "${CHOICE:-3}" in
      1)
        open "$PORTAL_URL" 2>/dev/null || true
        pause_if_tty
        exit 0
        ;;
      2)
        read -r -p "请拖入飞书 JSON/JSONL 文件并按回车 / Drag file here: " MANUAL_SRC || true
        stage_existing_file "$MANUAL_SRC"
        ;;
      3)
        stage_existing_file "$SCRIPT_DIR/sample-feishu-workspace.jsonl"
        ;;
      *)
        echo "已取消 / Cancelled."
        exit 0
        ;;
    esac
  fi
fi

if [[ -t 0 && -t 1 ]] && command -v pbcopy >/dev/null 2>&1; then
  printf '%s' "$OUT_FILE" | pbcopy || true
fi

echo ""
echo "======================================================================"
echo "  飞书工作台导出已就绪 / Export Ready!"
echo "  路径 / Path: $OUT_FILE"
echo "  （路径已自动复制到剪贴板 / Path copied to clipboard）"
echo "======================================================================"
echo ""
echo "下一步在奇异点 Oddot 中："
echo "  打开奇异点「飞书日历文档与任务」（已自动检测导入目录，或点「自动检测导入目录」）→ 勾选确认 → 点「连接并同步」。"
echo ""
pause_if_tty
