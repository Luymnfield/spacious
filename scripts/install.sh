#!/bin/zsh
# 把 build/Spacious.app 安装到 /Applications 并重新注册 (启动台、聚焦搜索里就能找到)
set -e
cd "$(dirname "$0")/.."
osascript -e 'quit app "Spacious"' 2>/dev/null || true
# 旧名字 Toolula Trim 的那份: 退出并移到废纸篓 (设置和数据会保留, 新名字用的是同一个 ID)
osascript -e 'quit app "Toolula Trim"' 2>/dev/null || true
if [ -d "/Applications/Toolula Trim.app" ]; then
  osascript -e 'tell application "Finder" to delete POSIX file "/Applications/Toolula Trim.app"' >/dev/null 2>&1 || true
fi
for i in {1..20}; do pgrep -x ToolulaCleaner >/dev/null || break; sleep 0.5; done
rm -rf "/Applications/Spacious.app"
ditto "build/Spacious.app" "/Applications/Spacious.app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/Spacious.app"
echo "installed /Applications/Spacious.app"
