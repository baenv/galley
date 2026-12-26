#!/bin/zsh
# Compares the numbers of equations with those real LaTeX prints, and compiles every command Galley sets. Needs tectonic.
# Compares where the rows of samples/rows.md stand, too.
# Leaves out/equations-ours.png and out/equations-latex.png to look at.
set -e
cd ${0:A:h}/..
command -v tectonic >/dev/null || { echo "needs tectonic"; exit 1 }
one() {
  local n=$1
  .build/press samples/$n.md out/$n >out/$n.log
  rg -q 'troubles: \[\]' out/$n.log || { echo "$n: $(<out/$n.log)"; return 1 }
  cp out/$n.pdf out/$n-ours.pdf
  (cd out && tectonic $n.tex -o . >$n.tec 2>&1) || { echo "$n: the .tex does not compile"; rg '^error' out/$n.tec; return 1 }
  mv out/$n.pdf out/$n-latex.pdf
  for k in ours latex; do
    pdftotext -layout out/$n-$k.pdf - | rg -o '\([0-9A-Z]+\)|\bREF [0-9]+' >out/$n-$k.txt || true
    pdftoppm -r 110 -png -singlefile out/$n-$k.pdf out/$n-$k
  done
  diff out/$n-ours.txt out/$n-latex.txt || { echo "$n: the numbers differ (ours <, LaTeX >)"; return 1 }
  echo "ok $n: $(wc -l <out/$n-ours.txt | tr -d ' ') numbers as in LaTeX"
}
# Where each number and each line of text stands: page, left edge and height, in points.
places() {
  pdftotext -bbox $1 - | awk -F'"' '/<page/ { p++ } /<word/ { split($0, t, /[<>]/); if (t[3] ~ /^(\([0-9]+\)|Text)$/) printf "%d %.2f %.2f %s\n", p, $2, $8, t[3] }' | sort -k1,1n -k3,3n -k2,2n
}
rows() {
  one rows || return 1
  paste -d' ' <(places out/rows-ours.pdf) <(places out/rows-latex.pdf) | awk '
    NF != 8 || $1 != $5 || $4 != $8 { print "rows: another order:", $0; bad = 1; next }
    { n++; if (!seen++) { x = $2 - $6; y = $3 - $7 }
      a = $2 - $6 - x; b = $3 - $7 - y; if (a < 0) a = -a; if (b < 0) b = -b
      if (a > worst) worst = a; if (b > worst) worst = b
      if (a > 1 || b > 1) { printf "rows: page %s, %s stands %.1f pt across and %.1f pt down from its place\n", $1, $4, $2 - $6 - x, $3 - $7 - y; bad = 1 } }
    END { if (!bad && n > 20) printf "ok rows: %d places, at most %.2f pt from LaTeX\n", n, worst; else exit 1 }'
}
one equations & a=$!
one commands & b=$!
one more & c=$!
rows & d=$!
one signs & e=$!
bad=0; for k in $a $b $c $d $e; do wait $k || bad=1; done
exit $bad
