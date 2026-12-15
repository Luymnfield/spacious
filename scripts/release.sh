#!/bin/zsh
# 发布新版本: 测试、构建通用版 DMG、更新安装说明、打 tag、发布 GitHub Release,
# 然后更新官网 /apps/trim 页的下载数据 (版本、大小、SHA-256、链接)。
#
#   ./scripts/release.sh 1.1.8                 # 发布
#   ./scripts/release.sh 1.1.8 --notes "…"     # 自定义发布说明
#   ./scripts/release.sh 1.1.8 --no-site       # 不更新官网
#
# 官网的数据在 Luymnfield/toolula-import-hub-0675dfeb 的
# src/content/desktop-apps-releases.json, 由那里的 scripts/desktop-apps-release.ts
# 从各 App 最新的 GitHub Release 生成; 官网的 desktop-apps-release.yml 每天也会同步一次。
# 和 Toolula PDF 的 scripts/release-mac.sh 同一个做法。上传到 Hostinger 后生效。
set -e
cd "$(dirname "$0")/.."

REPO="Luymnfield/toolula-trim"
SITE_REPO="${TOOLULA_SITE_REPO:-Luymnfield/toolula-import-hub-0675dfeb}"
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

VERSION="" NOTES="" SITE=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --notes) NOTES="$2"; shift 2 ;;
    --no-site) SITE=0; shift ;;
    -*) echo "未知参数: $1"; exit 1 ;;
    *) VERSION="$1"; shift ;;
  esac
done
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "用法: ./scripts/release.sh <版本号, 例如 1.1.8> [--notes …] [--no-site]"; exit 1; }
gh release view "v$VERSION" -R "$REPO" >/dev/null 2>&1 && { echo "v$VERSION 已经发布过了"; exit 1; }
[[ -z "$(git status --porcelain -- Sources Tests Localization Package.swift)" ]] || { echo "代码有未提交的改动, 先提交"; exit 1; }

# 更新官网 /apps/trim 的下载数据: 只稀疏克隆官网的 scripts/ 和 src/content/ (几百 KB)。
site_refresh() {
  local tmp
  tmp=$(mktemp -d) || return 1
  (
    gh repo clone "$SITE_REPO" "$tmp/site" -- -q --depth 1 --branch main --filter=blob:none --sparse &&
      cd "$tmp/site" &&
      git sparse-checkout set scripts src/content &&
      GH_TOKEN=$(gh auth token) bun scripts/desktop-apps-release.ts > /dev/null &&
      if git diff --quiet -- src/content/desktop-apps-releases.json; then
        echo "✓ 官网下载数据已经是最新"
      else
        git add src/content/desktop-apps-releases.json &&
          git commit -qm "apps: Spacious $VERSION release data" &&
          git push -q origin HEAD:main &&
          echo "✓ 官网下载数据已提交到 $SITE_REPO main (下次上传 Hostinger 后生效)"
      fi
  )
  local rc=$?
  rm -rf "$tmp"
  return $rc
}

echo "$VERSION" > VERSION

# 安装说明里的版本号, 然后用 Chrome 重新打印成 PDF
GUIDE_HTML=docs/guide/install-guide.html
GUIDE_PDF=docs/Spacious-Install-Guide.pdf
perl -pi -e "s/(Version |Spacious |Spacious-)[0-9]+\.[0-9]+\.[0-9]+/\${1}$VERSION/g" "$GUIDE_HTML"
if [[ -x "$CHROME" ]]; then
  "$CHROME" --headless --disable-gpu --no-pdf-header-footer --print-to-pdf="$PWD/$GUIDE_PDF" "file://$PWD/$GUIDE_HTML" 2>/dev/null
  echo "✓ 安装说明: $GUIDE_PDF"
else
  echo "! 没找到 Chrome, 安装说明 PDF 没有重新打印"
fi

./scripts/test.sh
./build_app.sh
./scripts/make_dmg.sh
DMG="build/Spacious-$VERSION.dmg"
[[ -f "$DMG" ]] || { echo "没有生成 $DMG"; exit 1; }

git add VERSION "$GUIDE_HTML" "$GUIDE_PDF"
git diff --cached --quiet || git commit -qm "Version $VERSION"
git push -q origin HEAD
git tag -f "v$VERSION" >/dev/null
git push -q origin "v$VERSION"

[[ -n "$NOTES" ]] || NOTES="Spacious $VERSION for Mac (macOS 14+, Apple silicon and Intel).

Download Spacious-$VERSION.dmg, open it and drag Spacious into Applications. The app is not yet signed with an Apple Developer ID: the first time, go to System Settings › Privacy & Security and click “Open Anyway”. Installation guide: Spacious-Install-Guide.pdf."
gh release create "v$VERSION" "$DMG" "$GUIDE_PDF" -R "$REPO" --title "Spacious $VERSION" --notes "$NOTES"
echo "✓ 已发布: https://github.com/$REPO/releases/tag/v$VERSION"

if [[ $SITE == 1 ]]; then
  site_refresh || echo "! 官网下载数据没有更新; 在官网仓库里运行: bun scripts/desktop-apps-release.ts"
fi
