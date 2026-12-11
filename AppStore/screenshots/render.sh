#!/bin/zsh
# Renders the App Store screenshots from src/*.html with headless Chrome.
# Output: iphone-6.9/ (1320×2868), iphone-6.3/ (1206×2622), ipad-13/ (2064×2752), mac/ (2880×1800). PNG, no alpha.
set -euo pipefail
cd "${0:A:h}"
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
PROFILE=$(mktemp -d)
trap 'rm -rf "$PROFILE"' EXIT

shoot() { # page shot outdir file css-width css-height scale [extra query]
  local page=$1 shot=$2 out=$3 file=$4 w=$5 h=$6 scale=$7 query=${8:-}
  mkdir -p "$out"
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor="$scale" \
    --window-size="$w,$h" --user-data-dir="$PROFILE" --screenshot="$out/$file" \
    "file://$PWD/src/$page?shot=$shot$query" >/dev/null 2>&1
}

for n in 1 2 3 4 5; do
  shoot iphone.html $n iphone-6.9 "0$n.png" 440 956 3
  shoot iphone.html $n iphone-6.3 "0$n.png" 402 874 3 "&w=402"
done
for n in 1 2 3 4 5; do shoot ipad.html $n ipad-13 "0$n.png" 1032 1376 2; done
if [[ -f src/mac.html ]]; then
  for n in 1 2 3 4 5; do shoot mac.html $n mac "0$n.png" 1440 900 2; done
fi
for f in iphone-6.9/*.png iphone-6.3/*.png ipad-13/*.png mac/*.png(N); do
  print "$f $(sips -g pixelWidth -g pixelHeight -g hasAlpha "$f" | awk 'NR>1{printf "%s ", $2}')"
done
