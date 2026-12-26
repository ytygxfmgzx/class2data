#!/usr/bin/env bash
set -euo pipefail

# 课小记 Android 正式打包脚本
#
# 构建号 (versionCode) 固定为 9 位整数：
#   第 1~6 位：年月日 (YYMMDD)
#   第 7~8 位：当天第几次打包 (01~99)
#   第 9 位：CPU 架构码（1=armeabi-v7a, 2=arm64-v8a, 4=x86_64, 0=通用胖包/AAB）
#
# 版本号 (versionName) 由用户指定：
#   - 传入 --version X.Y.Z 时，会同步更新 app/pubspec.yaml 中的 version
#   - 不传时，直接读取 app/pubspec.yaml 中当前的 versionName

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_DIR="$REPO_ROOT/app"
PUBSPEC_FILE="$APP_DIR/pubspec.yaml"
COUNTER_FILE="$APP_DIR/android/.build-counter"
LOCAL_PROPS_FILE="$APP_DIR/android/local.properties"

MODE="split"          # split | universal | aab
VERSION_OVERRIDE=""
SEQ_OVERRIDE=""
DATE_OVERRIDE=""
DRY_RUN=0
EXTRA_FLUTTER_ARGS=()

usage() {
  cat <<'EOF'
用法:
  ./scripts/build_android.sh [选项] [-- 额外透传给 flutter build 的参数]

产物形态（默认 --split）:
  --split                 打分架构 APK（--split-per-abi，第 9 位为 1/2/4）
  --apk, --universal      打通用胖包 APK（不拆分 ABI，第 9 位为 0；若透传单一 --target-platform 则自动取对应架构码）
  --aab, --appbundle      打 Google Play AAB（第 9 位为 0）

版本号与构建号选项:
  -v, --version <X.Y.Z>   指定版本号，并自动同步更新 app/pubspec.yaml 的 version 字段
  --seq <1..99>           手动指定当天打包序号（默认读取本地计数并自动 +1）
  --date <YYMMDD>         手动指定日期前 6 位（默认取本机当天日期）
  --dry-run               仅预览版本号、构建号与实际命令，不修改文件也不执行打包
  -h, --help              显示此帮助信息

示例:
  ./scripts/build_android.sh
  ./scripts/build_android.sh --version 0.5.7
  ./scripts/build_android.sh --apk --version 0.5.7
  ./scripts/build_android.sh --aab --version 0.5.7
  ./scripts/build_android.sh --version 0.5.7 -- --dart-define=FEEDBACK_TOKEN=your_token
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --split)
      MODE="split"
      shift
      ;;
    --apk|--universal)
      MODE="universal"
      shift
      ;;
    --aab|--appbundle)
      MODE="aab"
      shift
      ;;
    -v|--version)
      if [[ $# -lt 2 ]]; then
        echo "错误: $1 需要传入版本号参数，例如 0.5.7" >&2
        exit 1
      fi
      VERSION_OVERRIDE="$2"
      shift 2
      ;;
    --version=*)
      VERSION_OVERRIDE="${1#*=}"
      shift
      ;;
    --seq)
      if [[ $# -lt 2 ]]; then
        echo "错误: --seq 需要传入 1..99 的整数" >&2
        exit 1
      fi
      SEQ_OVERRIDE="$2"
      shift 2
      ;;
    --seq=*)
      SEQ_OVERRIDE="${1#*=}"
      shift
      ;;
    --date)
      if [[ $# -lt 2 ]]; then
        echo "错误: --date 需要传入 6 位日期 YYMMDD" >&2
        exit 1
      fi
      DATE_OVERRIDE="$2"
      shift 2
      ;;
    --date=*)
      DATE_OVERRIDE="${1#*=}"
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      EXTRA_FLUTTER_ARGS+=("$@")
      break
      ;;
    *)
      EXTRA_FLUTTER_ARGS+=("$1")
      shift
      ;;
  esac
done

if [[ ! -f "$PUBSPEC_FILE" ]]; then
  echo "错误: 未找到 $PUBSPEC_FILE" >&2
  exit 1
fi

# 读取 pubspec.yaml 当前 version 行
CURRENT_VERSION_LINE="$(grep -E '^version:[[:space:]]*' "$PUBSPEC_FILE" | head -n 1 || true)"
if [[ -z "$CURRENT_VERSION_LINE" ]]; then
  echo "错误: $PUBSPEC_FILE 中未找到 version 字段" >&2
  exit 1
fi

CURRENT_VERSION_RAW="$(echo "$CURRENT_VERSION_LINE" | sed -E 's/^version:[[:space:]]*([^[:space:]#]+).*/\1/')"
CURRENT_VERSION_NAME="${CURRENT_VERSION_RAW%%+*}"
CURRENT_PUBSPEC_BUILD=""
if [[ "$CURRENT_VERSION_RAW" == *"+"* ]]; then
  CURRENT_PUBSPEC_BUILD="${CURRENT_VERSION_RAW#*+}"
fi

# 校验并确定本次版本号 (versionName)
if [[ -n "$VERSION_OVERRIDE" ]]; then
  if ! [[ "$VERSION_OVERRIDE" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
    echo "错误: 版本号必须是纯点分数字（如 0.5.7），避免影响应用内更新检查；当前值: $VERSION_OVERRIDE" >&2
    exit 1
  fi
  VERSION_NAME="$VERSION_OVERRIDE"
else
  if ! [[ "$CURRENT_VERSION_NAME" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
    echo "错误: pubspec.yaml 中的版本号格式异常: $CURRENT_VERSION_NAME" >&2
    exit 1
  fi
  VERSION_NAME="$CURRENT_VERSION_NAME"
fi

# 确定日期 (YYMMDD)
if [[ -n "$DATE_OVERRIDE" ]]; then
  if ! [[ "$DATE_OVERRIDE" =~ ^[0-9]{6}$ ]]; then
    echo "错误: --date 必须是 6 位数字 (YYMMDD)，当前值: $DATE_OVERRIDE" >&2
    exit 1
  fi
  BUILD_DATE="$DATE_OVERRIDE"
else
  BUILD_DATE="$(date +%y%m%d)"
fi

# 读取本地计数文件
LAST_DATE=""
LAST_SEQ=0
if [[ -f "$COUNTER_FILE" ]]; then
  while IFS='=' read -r k v; do
    case "$k" in
      date) LAST_DATE="${v//[[:space:]]/}" ;;
      seq)
        v_clean="${v//[[:space:]]/}"
        if [[ "$v_clean" =~ ^[0-9]+$ ]]; then
          LAST_SEQ=$((10#$v_clean))
        fi
        ;;
    esac
  done < "$COUNTER_FILE"
fi

# 计算当天序号 (1..99)
if [[ -n "$SEQ_OVERRIDE" ]]; then
  if ! [[ "$SEQ_OVERRIDE" =~ ^[0-9]+$ ]]; then
    echo "错误: --seq 必须是 1..99 的整数，当前值: $SEQ_OVERRIDE" >&2
    exit 1
  fi
  BUILD_SEQ=$((10#$SEQ_OVERRIDE))
else
  if [[ "$LAST_DATE" == "$BUILD_DATE" ]]; then
    BUILD_SEQ=$((LAST_SEQ + 1))
  else
    BUILD_SEQ=1
  fi
fi

if (( BUILD_SEQ < 1 || BUILD_SEQ > 99 )); then
  echo "错误: 当天打包序号必须在 1..99 之间，当前计算值: $BUILD_SEQ" >&2
  exit 1
fi

BUILD_SEQ_PADDED="$(printf '%02d' "$BUILD_SEQ")"
BASE8="${BUILD_DATE}${BUILD_SEQ_PADDED}"

# 组装 flutter build 命令
FLUTTER_CMD=(flutter build)
case "$MODE" in
  split)
    FLUTTER_CMD+=(apk --release --split-per-abi)
    ;;
  universal)
    FLUTTER_CMD+=(apk --release)
    ;;
  aab)
    FLUTTER_CMD+=(appbundle --release)
    ;;
esac
FLUTTER_CMD+=(--build-name="$VERSION_NAME")
if [[ ${#EXTRA_FLUTTER_ARGS[@]} -gt 0 ]]; then
  FLUTTER_CMD+=("${EXTRA_FLUTTER_ARGS[@]}")
fi

# 打印构建计划
echo "========================================"
echo "课小记 Android 打包计划"
echo "  产物模式: $MODE"
echo "  版本号 (versionName): $VERSION_NAME"
if [[ -n "$VERSION_OVERRIDE" && "$VERSION_OVERRIDE" != "$CURRENT_VERSION_NAME" ]]; then
  echo "  pubspec.yaml: 将同步更新 ($CURRENT_VERSION_NAME -> $VERSION_NAME)"
else
  echo "  pubspec.yaml: 沿用当前版本号 ($CURRENT_VERSION_NAME)"
fi
echo "  构建号前 8 位 (YYMMDDNN): $BASE8 (日期=$BUILD_DATE, 当天第 $BUILD_SEQ_PADDED 次)"
case "$MODE" in
  split)
    echo "  预期构建号 (versionCode):"
    echo "    - armeabi-v7a (32位): ${BASE8}1"
    echo "    - arm64-v8a   (64位): ${BASE8}2"
    echo "    - x86_64      (模拟器): ${BASE8}4"
    ;;
  universal)
    echo "  预期构建号 (versionCode): ${BASE8}0 (若通过 --target-platform 指定单架构则自动取 1/2/4)"
    ;;
  aab)
    echo "  预期构建号 (versionCode): ${BASE8}0"
    ;;
esac
echo "  执行命令: ORG_GRADLE_PROJECT_autoBuildCodeBase=$BASE8 ${FLUTTER_CMD[*]}"
echo "========================================"

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "[dry-run] 预览结束，未修改文件，未更新计数，未执行打包。"
  exit 0
fi

# 如指定了新版本号，先同步更新 app/pubspec.yaml
if [[ -n "$VERSION_OVERRIDE" && "$VERSION_OVERRIDE" != "$CURRENT_VERSION_NAME" ]]; then
  if [[ -n "$CURRENT_PUBSPEC_BUILD" ]]; then
    NEW_PUBSPEC_VERSION="${VERSION_NAME}+${CURRENT_PUBSPEC_BUILD}"
  else
    NEW_PUBSPEC_VERSION="${VERSION_NAME}"
  fi
  UPDATED_CONTENT="$(awk -v new_ver="$NEW_PUBSPEC_VERSION" '
    !done && $0 ~ /^version:[[:space:]]*/ {
      sub(/^version:[[:space:]]*[^[:space:]#]+/, "version: " new_ver)
      done = 1
    }
    { print }
  ' "$PUBSPEC_FILE")"
  printf '%s\n' "$UPDATED_CONTENT" > "$PUBSPEC_FILE"
  echo "已更新 $PUBSPEC_FILE -> version: $NEW_PUBSPEC_VERSION"
fi

# 执行打包（通过 Gradle 官方环境变量传递 autoBuildCodeBase）
(
  cd "$APP_DIR"
  ORG_GRADLE_PROJECT_autoBuildCodeBase="$BASE8" "${FLUTTER_CMD[@]}"
)

# 仅在打包成功后写入本地计数文件
SHOULD_SAVE_COUNTER=1
if [[ -n "$SEQ_OVERRIDE" && "$LAST_DATE" == "$BUILD_DATE" && "$BUILD_SEQ" -le "$LAST_SEQ" ]]; then
  SHOULD_SAVE_COUNTER=0
fi

if [[ "$SHOULD_SAVE_COUNTER" -eq 1 ]]; then
  mkdir -p "$(dirname "$COUNTER_FILE")"
  cat > "$COUNTER_FILE" <<EOF
date=$BUILD_DATE
seq=$BUILD_SEQ
EOF
  echo "已更新本地计数文件: $COUNTER_FILE (date=$BUILD_DATE, seq=$BUILD_SEQ)"
else
  echo "已保留本地计数文件当前进度: $COUNTER_FILE (date=$LAST_DATE, seq=$LAST_SEQ)"
fi

# 查找本机 aapt2，用于校验最终产物的真实 versionName / versionCode
find_aapt2() {
  if command -v aapt2 >/dev/null 2>&1; then
    command -v aapt2
    return 0
  fi
  local sdk_dir=""
  if [[ -f "$LOCAL_PROPS_FILE" ]]; then
    sdk_dir="$(grep '^sdk.dir=' "$LOCAL_PROPS_FILE" | head -n 1 | cut -d= -f2- || true)"
  fi
  if [[ -z "$sdk_dir" && -n "${ANDROID_HOME:-}" ]]; then
    sdk_dir="$ANDROID_HOME"
  fi
  if [[ -z "$sdk_dir" && -n "${ANDROID_SDK_ROOT:-}" ]]; then
    sdk_dir="$ANDROID_SDK_ROOT"
  fi
  if [[ -n "$sdk_dir" && -d "$sdk_dir/build-tools" ]]; then
    local latest
    latest="$(ls -1 "$sdk_dir/build-tools" | sort -V | tail -n 1 || true)"
    if [[ -n "$latest" && -x "$sdk_dir/build-tools/$latest/aapt2" ]]; then
      echo "$sdk_dir/build-tools/$latest/aapt2"
      return 0
    fi
  fi
  return 1
}

echo ""
echo "========================================"
echo "打包完成，产物核对:"
AAPT2_BIN="$(find_aapt2 || true)"

if [[ "$MODE" == "split" ]]; then
  APK_DIR="$APP_DIR/build/app/outputs/flutter-apk"
  for apk in "$APK_DIR"/app-*-release.apk; do
    [[ -f "$apk" ]] || continue
    if [[ -n "$AAPT2_BIN" ]]; then
      badging="$("$AAPT2_BIN" dump badging "$apk" 2>/dev/null | head -n 1 || true)"
      vcode="$(echo "$badging" | sed -nE "s/.*versionCode='([^']+)'.*/\1/p")"
      vname="$(echo "$badging" | sed -nE "s/.*versionName='([^']+)'.*/\1/p")"
      echo "  - $(basename "$apk") | versionName=$vname | versionCode=$vcode"
    else
      echo "  - $apk"
    fi
  done
elif [[ "$MODE" == "universal" ]]; then
  APK_FILE="$APP_DIR/build/app/outputs/flutter-apk/app-release.apk"
  if [[ -f "$APK_FILE" ]]; then
    if [[ -n "$AAPT2_BIN" ]]; then
      badging="$("$AAPT2_BIN" dump badging "$APK_FILE" 2>/dev/null | head -n 1 || true)"
      vcode="$(echo "$badging" | sed -nE "s/.*versionCode='([^']+)'.*/\1/p")"
      vname="$(echo "$badging" | sed -nE "s/.*versionName='([^']+)'.*/\1/p")"
      echo "  - $(basename "$APK_FILE") | versionName=$vname | versionCode=$vcode"
    else
      echo "  - $APK_FILE"
    fi
  fi
elif [[ "$MODE" == "aab" ]]; then
  AAB_FILE="$APP_DIR/build/app/outputs/bundle/release/app-release.aab"
  MANIFEST_FILE="$APP_DIR/build/app/intermediates/merged_manifest/release/processReleaseMainManifest/AndroidManifest.xml"
  if [[ -f "$AAB_FILE" ]]; then
    if [[ -f "$MANIFEST_FILE" ]]; then
      vcode="$(sed -nE 's/.*android:versionCode="([^"]+)".*/\1/p' "$MANIFEST_FILE" | head -n 1)"
      vname="$(sed -nE 's/.*android:versionName="([^"]+)".*/\1/p' "$MANIFEST_FILE" | head -n 1)"
      echo "  - $(basename "$AAB_FILE") | versionName=$vname | versionCode=$vcode"
    else
      echo "  - $AAB_FILE"
    fi
  fi
fi
echo "========================================"
