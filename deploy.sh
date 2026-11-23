#!/bin/bash
# 用法：
#   主 mockup(整支後台)：./deploy.sh ~/Downloads/LWS_調整1123.html
#                          → 覆蓋 index.html
#   模組原型：            ./deploy.sh ~/某專案/spec/對話互動分析-prototype.html 對話互動分析-prototype.html
#                          → 覆蓋(或新增)該原型自己的主檔,網址 …/lws-mockup/對話互動分析-prototype.html
#
# 檔案規則(2026-11-23 定案)：主檔位置永遠只放最新版;被覆蓋的舊版先搬到 archive/<主檔名>_YYYY-MM-DD_HHMM.html。
set -e
cd "$(dirname "$0")"

SRC="$1"
TARGET="${2:-index.html}"

if [ -z "$SRC" ]; then
  echo "請指定 HTML 檔案路徑，例如："
  echo "  主 mockup：./deploy.sh ~/Downloads/LWS_調整1123.html"
  echo "  模組原型：./deploy.sh <原型檔路徑> <原型主檔名>.html"
  exit 1
fi
if [ ! -f "$SRC" ]; then
  echo "✗ 找不到檔案：$SRC"
  exit 1
fi

# 防呆：原型檔沒指定自己的主檔名時，不准蓋到 index.html(整支後台 mockup)
if [ -z "$2" ] && [[ "$(basename "$SRC")" == *prototype* ]]; then
  echo "✗ 這看起來是原型檔，沒指定主檔名的話會整支蓋掉後台 mockup(index.html)。"
  echo "  請改用：./deploy.sh \"$SRC\" <原型主檔名>.html"
  exit 1
fi
if [[ "$TARGET" == */* ]] || [[ "$TARGET" != *.html ]]; then
  echo "✗ 主檔名只能是這個資料夾裡的 .html 檔名(不含路徑)：$TARGET"
  exit 1
fi

STAMP="$(date '+%Y-%m-%d_%H%M')"
# 同一分鐘部署兩次時，封存檔名加上秒數避免撞名
if [ -e "archive/${TARGET%.html}_${STAMP}.html" ]; then STAMP="$(date '+%Y-%m-%d_%H%M%S')"; fi
BASE="${TARGET%.html}"
ARCHIVED=""
SRC_ABS="$(cd "$(dirname "$SRC")" && pwd)/$(basename "$SRC")"

# 舊版封存：主檔已存在且內容不同，就先搬進 archive/
if [ -f "$TARGET" ] && [ "$SRC_ABS" = "$(pwd)/$TARGET" ]; then
  # 直接部署主檔本身：封存的是上一次推上線的版本
  if git cat-file -e "HEAD:$TARGET" 2>/dev/null && ! git diff --quiet HEAD -- "$TARGET"; then
    mkdir -p archive
    ARCHIVED="archive/${BASE}_${STAMP}.html"
    git show "HEAD:$TARGET" > "$ARCHIVED"
  fi
elif [ -f "$TARGET" ]; then
  if ! cmp -s "$SRC" "$TARGET"; then
    mkdir -p archive
    ARCHIVED="archive/${BASE}_${STAMP}.html"
    mv "$TARGET" "$ARCHIVED"
    cp "$SRC" "$TARGET"
  fi
else
  cp "$SRC" "$TARGET"
fi

# 只提交這次部署相關的檔案，不會把資料夾裡其他未提交的改動一起推上去
FILES=("$TARGET")
if [ -n "$ARCHIVED" ]; then FILES+=("$ARCHIVED"); fi
git add -- "${FILES[@]}"
if git diff --cached --quiet -- "${FILES[@]}"; then
  echo "• 內容跟線上版一樣，不需要部署。"
  exit 0
fi
git commit -m "deploy: $TARGET $(date '+%Y-%m-%d %H:%M')" -- "${FILES[@]}"
git push

if [ -n "$ARCHIVED" ]; then echo "• 舊版已封存：$ARCHIVED"; fi
if [ "$TARGET" = "index.html" ]; then
  echo "✓ 部署完成，約 30 秒後生效：https://jessicahuang-star.github.io/lws-mockup/"
else
  echo "✓ 部署完成，約 30 秒後生效：https://jessicahuang-star.github.io/lws-mockup/$TARGET"
fi
